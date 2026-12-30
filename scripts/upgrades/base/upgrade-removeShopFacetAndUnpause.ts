import type { providers } from "ethers";
import { LedgerSigner } from "@anders-t/ethers-ledger";
import { artifacts, ethers, network } from "hardhat";

const BASE_CHAIN_ID = 8453;
const FACET_CUT_ACTION_REMOVE = 2;
const MAIN_DIAMOND = "0xA99c4B08201F2913Db8D28e71d020c4298F29dBF";
const WEARABLE_DIAMOND = "0x052e6c114a166B0e91C2340370d72D4C33752B4b";
const SHOP_FACET = "0x73F9bF1982d2e63b0DEBCDBC43b22B8d45A569cD";
const OWNER = "0x01F010a5e001fe9d6940758EA5e8c777885E351e";
const SUSPECT = "0x466A25f7E72F61089A0311650F9d835D7B825B0A";
const PROBE_CALLER = "0x000000000000000000000000000000000000dEaD";

const BUY_PORTALS_SELECTOR = "0xe0a76947";
const MINT_PORTALS_SELECTOR = "0x43866f18";
const PURCHASE_ITEMS_SELECTOR = "0xebdc3b58";
const PURCHASE_TRANSFER_ITEMS_SELECTOR = "0x432788ec";

const LISTING_IDS = [6239, 6240, 6241, 6243, 6244, 6245, 6246, 6247, 6248, 6249, 6250];
const EXPECTED_SUSPECT_TOTAL = 1304;
const RETURN_EXACT: Array<[number, number]> = [
  [90, 1],
  [95, 1],
  [117, 22],
];
const EXPECTED_POST_TOTAL_QTY: Array<[number, number]> = [
  [82, 124],
  [90, 991],
  [95, 500],
  [96, 500],
  [110, 249],
  [116, 246],
  [117, 1001],
  [123, 497],
  [126, 60],
  [127, 29],
  [128, 112],
  [129, 37],
  [157, 500],
];
const LOCAL_FORK_NETWORKS = ["hardhat", "localhost"];

const ERC1155_IFACE = new ethers.utils.Interface([
  "function safeTransferFrom(address from, address to, uint256 id, uint256 value, bytes data)",
]);

class ScriptError extends Error {}

function decodeRevertString(hex?: string): string {
  if (typeof hex === "string" && hex.startsWith("0x08c379a0") && hex.length >= 138) {
    try {
      return ethers.utils.defaultAbiCoder.decode(["string"], "0x" + hex.slice(10))[0];
    } catch {
      return "";
    }
  }
  return "";
}

function getProbeProvider(): providers.JsonRpcProvider {
  if (LOCAL_FORK_NETWORKS.includes(network.name)) {
    return ethers.provider;
  }
  if (network.name !== "base") {
    throw new ScriptError(
      `Unsupported network "${network.name}". Use --network base or a local Base fork on --network localhost.`
    );
  }
  if (!process.env.BASE_RPC_URL) {
    throw new ScriptError("BASE_RPC_URL is required for --network base.");
  }
  // Plain non-retrying provider avoids retrying deterministic pause reverts or logging RPC URLs.
  return new ethers.providers.JsonRpcProvider(process.env.BASE_RPC_URL);
}

async function getOwnerSigner(baseProvider: providers.JsonRpcProvider) {
  if (LOCAL_FORK_NETWORKS.includes(network.name)) {
    const provider = ethers.provider as any;
    try {
      await provider.send("hardhat_impersonateAccount", [OWNER]);
      await provider.send("hardhat_setBalance", [OWNER, "0x1000000000000000000"]);
    } catch {
      await provider.send("anvil_impersonateAccount", [OWNER]);
      await provider.send("anvil_setBalance", [OWNER, "0x1000000000000000000"]);
    }
    return ethers.provider.getSigner(OWNER);
  }

  const derivationPath = process.env.LEDGER_DERIVATION_PATH || "m/44'/60'/1'/0/0";
  console.log("Getting ledger signer", derivationPath);
  const signer = new LedgerSigner(baseProvider, derivationPath);
  const addr = await signer.getAddress();
  if (addr.toLowerCase() !== OWNER.toLowerCase()) {
    throw new ScriptError(`Ledger signer ${addr} is not diamond owner ${OWNER}.`);
  }
  return signer;
}

async function isDiamondPaused(
  probeProvider: providers.JsonRpcProvider,
  target: string,
  expectedPauseReason: string
): Promise<boolean> {
  const data = ERC1155_IFACE.encodeFunctionData("safeTransferFrom", [
    PROBE_CALLER,
    ethers.constants.AddressZero,
    82,
    0,
    "0x",
  ]);
  let decoded = "";
  let errCode = "";
  let msg = "";
  try {
    const ret = await probeProvider.send("eth_call", [
      { from: PROBE_CALLER, to: target, data },
      "latest",
    ]);
    decoded = decodeRevertString(ret);
    if (!decoded) {
      throw new ScriptError(`Unexpected non-reverting pause probe on ${target}`);
    }
    msg = decoded;
  } catch (err: any) {
    if (err instanceof ScriptError) throw err;
    errCode = typeof err?.code === "string" || typeof err?.code === "number" ? String(err.code) : "";
    const errData =
      typeof err?.data === "string"
        ? err.data
        : typeof err?.error?.data === "string"
          ? err.error.data
          : typeof err?.error?.error?.data === "string"
            ? err.error.error.data
            : undefined;
    decoded = decodeRevertString(errData);
    msg = [decoded, err?.reason, err?.error?.message, err?.data?.message, err?.message]
      .filter(Boolean)
      .join(" | ");
  }

  if (msg.includes(expectedPauseReason)) return true;
  if (msg.includes("ItemsTransfer: Can't transfer to 0 address")) return false;
  throw new ScriptError(
    `Unexpected pause probe result on ${target}${decoded ? `: ${decoded}` : ""}${errCode ? ` (code=${errCode})` : ""}`
  );
}

async function verifyPostRecoveryState(
  loupe: any,
  items: any,
  market: any,
  mainStillPaused: boolean
) {
  const postPurchase = (await loupe.facetAddress(PURCHASE_ITEMS_SELECTOR)).toLowerCase();
  const postTransfer = (await loupe.facetAddress(PURCHASE_TRANSFER_ITEMS_SELECTOR)).toLowerCase();
  const postBuy = (await loupe.facetAddress(BUY_PORTALS_SELECTOR)).toLowerCase();
  const postMint = (await loupe.facetAddress(MINT_PORTALS_SELECTOR)).toLowerCase();
  const postShopSelectors = await loupe.facetFunctionSelectors(SHOP_FACET);
  if (
    postPurchase !== ethers.constants.AddressZero ||
    postTransfer !== ethers.constants.AddressZero ||
    postBuy !== SHOP_FACET.toLowerCase() ||
    postMint !== SHOP_FACET.toLowerCase() ||
    postShopSelectors.length !== 2
  ) {
    throw new ScriptError("Post-cut ShopFacet selector verification failed.");
  }

  for (const id of LISTING_IDS) {
    const l = await market.getERC1155Listing(id);
    if (!l.cancelled || l.sold) {
      throw new ScriptError(`Post-cut listing ${id} is not cancelled.`);
    }
  }

  // Exact supply and balance checks apply while Main Diamond is paused (before live transfers resume).
  if (mainStillPaused) {
    const postSuspectBalances = await items.itemBalances(SUSPECT);
    if (postSuspectBalances.length !== 0) {
      throw new ScriptError(`Post-cut suspect still holds ${postSuspectBalances.length} item types.`);
    }

    for (const [id, expectedQty] of RETURN_EXACT) {
      const bal = (await items.balanceOf(MAIN_DIAMOND, id)).toNumber();
      if (bal !== expectedQty) {
        throw new ScriptError(`Post-cut Diamond balance for item ${id} is ${bal}, expected exact ${expectedQty}.`);
      }
    }

    const itemTypes = await items.getItemTypes(EXPECTED_POST_TOTAL_QTY.map(([id]) => id));
    for (let i = 0; i < EXPECTED_POST_TOTAL_QTY.length; i++) {
      const [id, expectedTotal] = EXPECTED_POST_TOTAL_QTY[i];
      const actualTotal = itemTypes[i].totalQuantity.toNumber();
      if (actualTotal !== expectedTotal) {
        throw new ScriptError(
          `Post-cut totalQuantity for item ${id} is ${actualTotal}, expected exact ${expectedTotal}.`
        );
      }
    }
  }
}

export async function removeShopFacetRecoverAndUnpause() {
  const probeProvider = getProbeProvider();
  const chainIdHex: string = await probeProvider.send("eth_chainId", []);
  const liveChainId = parseInt(chainIdHex, 16);
  if (liveChainId !== BASE_CHAIN_ID) {
    throw new ScriptError(
      `Expected live Base chainId ${BASE_CHAIN_ID}, got ${liveChainId}. For a local dry-run, run anvil --fork-url $BASE_RPC_URL and pass --network localhost.`
    );
  }

  const signer = await getOwnerSigner(probeProvider);
  const readProvider: providers.Provider = probeProvider;
  const signerAddr = await signer.getAddress();
  console.log(`Network: ${network.name} (live chainId ${liveChainId})`);
  console.log(`Signer:  ${signerAddr}`);

  const ownershipAbi = ["function owner() view returns (address)"];
  const mainOwner = await new ethers.Contract(MAIN_DIAMOND, ownershipAbi, readProvider).owner();
  const wearableOwner = await new ethers.Contract(WEARABLE_DIAMOND, ownershipAbi, readProvider).owner();
  if (mainOwner.toLowerCase() !== OWNER.toLowerCase() || wearableOwner.toLowerCase() !== OWNER.toLowerCase()) {
    throw new ScriptError(`Unexpected owner(s): main=${mainOwner}, wearable=${wearableOwner}`);
  }

  // Use readProvider for view contracts so Ledger does not get queried on every read.
  const readContract = async (name: string, address: string) =>
    new ethers.Contract(address, (await artifacts.readArtifact(name)).abi, readProvider);
  const loupe = await readContract("IDiamondLoupe", MAIN_DIAMOND);
  const items = await readContract("ItemsFacet", MAIN_DIAMOND);
  const market = await readContract("MarketplaceGetterFacet", MAIN_DIAMOND);
  const daoFacet = new ethers.Contract(MAIN_DIAMOND, (await artifacts.readArtifact("DAOFacet")).abi, signer);
  const wearablesFacet = new ethers.Contract(
    WEARABLE_DIAMOND,
    (await artifacts.readArtifact("WearablesFacet")).abi,
    signer
  );

  const buyFacet = (await loupe.facetAddress(BUY_PORTALS_SELECTOR)).toLowerCase();
  const mintFacet = (await loupe.facetAddress(MINT_PORTALS_SELECTOR)).toLowerCase();
  const purchaseFacet = (await loupe.facetAddress(PURCHASE_ITEMS_SELECTOR)).toLowerCase();
  const transferFacet = (await loupe.facetAddress(PURCHASE_TRANSFER_ITEMS_SELECTOR)).toLowerCase();

  if (buyFacet !== SHOP_FACET.toLowerCase() || mintFacet !== SHOP_FACET.toLowerCase()) {
    throw new ScriptError(`Unexpected Portal routes: buyPortals=${buyFacet}, mintPortals=${mintFacet}`);
  }

  const bothRemoved =
    purchaseFacet === ethers.constants.AddressZero &&
    transferFacet === ethers.constants.AddressZero;
  const bothInstalled =
    purchaseFacet === SHOP_FACET.toLowerCase() &&
    transferFacet === SHOP_FACET.toLowerCase();

  if (!bothInstalled && !bothRemoved) {
    throw new ScriptError(`Partial ShopFacet state: purchase=${purchaseFacet}, transfer=${transferFacet}`);
  }

  if (bothInstalled) {
    const mainPaused = await isDiamondPaused(probeProvider, MAIN_DIAMOND, "AppStorage: Diamond paused");
    const wearablePaused = await isDiamondPaused(probeProvider, WEARABLE_DIAMOND, "WearablesFacet: Contract paused");
    if (!mainPaused || !wearablePaused) {
      throw new ScriptError(`Both Diamonds must be paused before the cut (main=${mainPaused}, wearable=${wearablePaused}).`);
    }

    const suspectBalances = await items.itemBalances(SUSPECT);
    const totalSuspect = suspectBalances.reduce((acc: number, row: any) => acc + row.balance.toNumber(), 0);
    if (totalSuspect !== EXPECTED_SUSPECT_TOTAL) {
      throw new ScriptError(`Expected suspect to hold ${EXPECTED_SUSPECT_TOTAL} items, got ${totalSuspect}`);
    }

    for (const id of LISTING_IDS) {
      const l = await market.getERC1155Listing(id);
      if (l.seller.toLowerCase() !== SUSPECT.toLowerCase() || l.cancelled || l.sold) {
        throw new ScriptError(`Unexpected pre-cut state for listing ${id}`);
      }
    }

    const factory = await ethers.getContractFactory("InitRemoveShopFacetAndRecover", signer);
    let initAddress = process.env.INIT_ADDRESS;
    if (initAddress) {
      const deployedCode = (await readProvider.getCode(initAddress)).toLowerCase();
      const { deployedBytecode } = await artifacts.readArtifact("InitRemoveShopFacetAndRecover");
      if (deployedCode !== deployedBytecode.toLowerCase()) {
        throw new ScriptError(`INIT_ADDRESS ${initAddress} bytecode does not match InitRemoveShopFacetAndRecover.`);
      }
      console.log(`Reusing verified InitRemoveShopFacetAndRecover at ${initAddress}`);
    } else {
      console.log("Tx 1/4: Deploying InitRemoveShopFacetAndRecover...");
      const initContract = await factory.deploy();
      await initContract.deployed();
      initAddress = initContract.address;
      console.log(`  Deployed: ${initAddress} (tx ${initContract.deployTransaction.hash})`);
    }

    const initCalldata = factory.interface.encodeFunctionData("init", []);
    const diamondCut = await ethers.getContractAt("IDiamondCut", MAIN_DIAMOND, signer);
    const cuts = [
      {
        facetAddress: ethers.constants.AddressZero,
        action: FACET_CUT_ACTION_REMOVE,
        functionSelectors: [PURCHASE_ITEMS_SELECTOR, PURCHASE_TRANSFER_ITEMS_SELECTOR],
      },
    ];

    console.log("Tx 2/4: Executing atomic diamondCut (remove 2 ShopFacet selectors + cancel 11 listings + recover 1,304 items)...");
    const cutTx = await diamondCut.diamondCut(cuts, initAddress, initCalldata);
    const cutReceipt = await cutTx.wait();
    if (cutReceipt.status !== 1) throw new ScriptError(`diamondCut failed: ${cutTx.hash}`);
    console.log(`  Confirmed: ${cutTx.hash} (block ${cutReceipt.blockNumber})`);
  } else {
    console.log("ShopFacet purchase selectors already removed; verifying recovery state before unpause...");
  }

  const mainPausedPreUnpause = await isDiamondPaused(probeProvider, MAIN_DIAMOND, "AppStorage: Diamond paused");
  await verifyPostRecoveryState(loupe, items, market, mainPausedPreUnpause);
  console.log(
    "Post-cut verification passed: 2 purchase selectors removed, 2 portal selectors intact, 11 listings cancelled" +
      (mainPausedPreUnpause ? ", exact supply (13 IDs), Diamond inventory (24), and suspect balance (0) confirmed." : ".")
  );

  if (mainPausedPreUnpause) {
    console.log("Tx 3/4: Unpausing Main Aavegotchi Diamond...");
    const tx = await daoFacet.toggleDiamondPaused(false);
    const receipt = await tx.wait();
    if (receipt.status !== 1) throw new ScriptError(`Main Diamond unpause failed: ${tx.hash}`);
    console.log(`  Confirmed: ${tx.hash} (block ${receipt.blockNumber})`);
  } else {
    console.log("Main Aavegotchi Diamond already unpaused.");
  }

  if (await isDiamondPaused(probeProvider, WEARABLE_DIAMOND, "WearablesFacet: Contract paused")) {
    console.log("Tx 4/4: Unpausing Wearable Diamond...");
    const tx = await wearablesFacet.toggleDiamondPaused(false);
    const receipt = await tx.wait();
    if (receipt.status !== 1) throw new ScriptError(`Wearable Diamond unpause failed: ${tx.hash}`);
    console.log(`  Confirmed: ${tx.hash} (block ${receipt.blockNumber})`);
  } else {
    console.log("Wearable Diamond already unpaused.");
  }

  const mainStillPaused = await isDiamondPaused(probeProvider, MAIN_DIAMOND, "AppStorage: Diamond paused");
  const wearableStillPaused = await isDiamondPaused(probeProvider, WEARABLE_DIAMOND, "WearablesFacet: Contract paused");
  if (mainStillPaused || wearableStillPaused) {
    throw new ScriptError(`Post-unpause check failed: mainPaused=${mainStillPaused}, wearablePaused=${wearableStillPaused}`);
  }

  console.log("DONE: ShopFacet patched, 11 listings cancelled, 1,304 items recovered/burned, and both Diamonds unpaused.");
}

if (require.main === module) {
  removeShopFacetRecoverAndUnpause()
    .then(() => process.exit(0))
    .catch((err: any) => {
      if (err instanceof ScriptError) {
        console.error(err.message);
      } else {
        const code = typeof err?.code === "string" || typeof err?.code === "number" ? String(err.code) : "UNKNOWN";
        console.error(`Execution failed (code=${code}). Check RPC connectivity or Ledger approval.`);
      }
      process.exit(1);
    });
}
