// SPDX-License-Identifier: MIT
pragma solidity 0.8.1;

import {Constants} from "./constants.sol";
import {InitRemoveShopFacetAndRecover} from "../../contracts/Aavegotchi/init/InitRemoveShopFacetAndRecover.sol";
import {IDiamondCut} from "../../contracts/shared/interfaces/IDiamondCut.sol";
import {IDiamondLoupe} from "../../contracts/shared/interfaces/IDiamondLoupe.sol";
import {IERC1155} from "../../contracts/shared/interfaces/IERC1155.sol";
import {ShopFacet} from "../../contracts/Aavegotchi/facets/ShopFacet.sol";
import {DAOFacet} from "../../contracts/Aavegotchi/facets/DAOFacet.sol";
import {ItemsFacet} from "../../contracts/Aavegotchi/facets/ItemsFacet.sol";
import {ERC1155MarketplaceFacet} from "../../contracts/Aavegotchi/facets/ERC1155MarketplaceFacet.sol";
import {MarketplaceGetterFacet, ERC1155Listing} from "../../contracts/Aavegotchi/facets/MarketplaceGetterFacet.sol";
import {WearablesFacet} from "../../contracts/Aavegotchi/WearableDiamond/facets/WearablesFacet.sol";
import {LibEventHandler} from "../../contracts/Aavegotchi/WearableDiamond/libraries/LibEventHandler.sol";

// BASE_RPC_URL must support historical reads. All changes run only on a local Base fork.
contract RemoveShopFacetAndRecoverTest is Constants {
    address constant SHOP_FACET = 0x73F9bF1982d2e63b0DEBCDBC43b22B8d45A569cD;
    address constant OWNER = 0x01F010a5e001fe9d6940758EA5e8c777885E351e;
    address constant SUSPECT = 0x466A25f7E72F61089A0311650F9d835D7B825B0A;
    address constant NORMAL_USER = 0x000000000000000000000000000000000000dEaD;
    uint256 constant FORK_BLOCK = 76_957_046;

    IDiamondLoupe constant LOUPE = IDiamondLoupe(BASE_AAVEGOTCHI_DIAMOND);
    ItemsFacet constant ITEMS = ItemsFacet(BASE_AAVEGOTCHI_DIAMOND);
    MarketplaceGetterFacet constant MARKET_GETTER = MarketplaceGetterFacet(BASE_AAVEGOTCHI_DIAMOND);

    function setUp() public {
        vm.createSelectFork(baseMainnetRpcUrl(), FORK_BLOCK);
        assertEq(block.chainid, 8453);
    }

    function testPatchRecoverAndUnpause() public {
        assertBothPaused();
        IDiamondLoupe.Facet[] memory beforeCut = LOUPE.facets();
        assertEq(LOUPE.facetFunctionSelectors(SHOP_FACET).length, 4);
        assertEq(ITEMS.itemBalances(SUSPECT).length, 11);

        _expectRecoveryBatchEvents();
        InitRemoveShopFacetAndRecover initContract = new InitRemoveShopFacetAndRecover();
        vm.prank(OWNER);
        IDiamondCut(BASE_AAVEGOTCHI_DIAMOND).diamondCut(
            _twoPurchaseCut(),
            address(initContract),
            abi.encodeWithSelector(InitRemoveShopFacetAndRecover.init.selector)
        );

        assertBothPaused();
        _assertFacetsIntact(beforeCut);
        _assertListingsCancelled();
        _assertBalancesAndSupply();

        vm.prank(OWNER);
        DAOFacet(BASE_AAVEGOTCHI_DIAMOND).toggleDiamondPaused(false);
        vm.prank(OWNER);
        WearablesFacet(BASE_WEARABLE_DIAMOND).toggleDiamondPaused(false);

        _assertPostUnpause();
    }

    function testRejectDirectInitCall() public {
        InitRemoveShopFacetAndRecover initContract = new InitRemoveShopFacetAndRecover();
        vm.prank(OWNER);
        vm.expectRevert("Init: Diamond delegatecall only");
        initContract.init();
    }

    function testRejectWrongChain() public {
        InitRemoveShopFacetAndRecover initContract = new InitRemoveShopFacetAndRecover();
        vm.chainId(1);
        vm.prank(OWNER);
        vm.expectRevert("Init: Expected Base");
        IDiamondCut(BASE_AAVEGOTCHI_DIAMOND).diamondCut(
            _twoPurchaseCut(),
            address(initContract),
            abi.encodeWithSelector(InitRemoveShopFacetAndRecover.init.selector)
        );
    }

    function testRejectInitWithoutSelectorRemoval() public {
        InitRemoveShopFacetAndRecover initContract = new InitRemoveShopFacetAndRecover();
        IDiamondCut.FacetCut[] memory emptyCut = new IDiamondCut.FacetCut[](0);
        vm.prank(OWNER);
        vm.expectRevert("Init: purchaseItemsWithGhst still installed");
        IDiamondCut(BASE_AAVEGOTCHI_DIAMOND).diamondCut(
            emptyCut, address(initContract), abi.encodeWithSelector(InitRemoveShopFacetAndRecover.init.selector)
        );
    }

    function testRejectSecondInitRun() public {
        InitRemoveShopFacetAndRecover initContract = new InitRemoveShopFacetAndRecover();
        vm.prank(OWNER);
        IDiamondCut(BASE_AAVEGOTCHI_DIAMOND).diamondCut(
            _twoPurchaseCut(),
            address(initContract),
            abi.encodeWithSelector(InitRemoveShopFacetAndRecover.init.selector)
        );

        IDiamondCut.FacetCut[] memory emptyCut = new IDiamondCut.FacetCut[](0);
        vm.prank(OWNER);
        vm.expectRevert("Init: Listing not active");
        IDiamondCut(BASE_AAVEGOTCHI_DIAMOND).diamondCut(
            emptyCut, address(initContract), abi.encodeWithSelector(InitRemoveShopFacetAndRecover.init.selector)
        );
    }

    function testRejectNonOwnerDiamondCut() public {
        InitRemoveShopFacetAndRecover initContract = new InitRemoveShopFacetAndRecover();
        vm.prank(NORMAL_USER);
        vm.expectRevert("LibDiamond: Must be contract owner");
        IDiamondCut(BASE_AAVEGOTCHI_DIAMOND).diamondCut(
            _twoPurchaseCut(),
            address(initContract),
            abi.encodeWithSelector(InitRemoveShopFacetAndRecover.init.selector)
        );
    }

    function _expectRecoveryBatchEvents() internal {
        uint256[] memory burnIds = new uint256[](9);
        uint256[] memory burnQtys = new uint256[](9);
        burnIds[0] = 82;
        burnQtys[0] = 1;
        burnIds[1] = 90;
        burnQtys[1] = 9;
        burnIds[2] = 110;
        burnQtys[2] = 1;
        burnIds[3] = 116;
        burnQtys[3] = 4;
        burnIds[4] = 123;
        burnQtys[4] = 3;
        burnIds[5] = 126;
        burnQtys[5] = 440;
        burnIds[6] = 127;
        burnQtys[6] = 221;
        burnIds[7] = 128;
        burnQtys[7] = 388;
        burnIds[8] = 129;
        burnQtys[8] = 213;

        uint256[] memory returnIds = new uint256[](3);
        uint256[] memory returnQtys = new uint256[](3);
        returnIds[0] = 90;
        returnQtys[0] = 1;
        returnIds[1] = 95;
        returnQtys[1] = 1;
        returnIds[2] = 117;
        returnQtys[2] = 22;

        vm.expectEmit(true, true, true, true, BASE_WEARABLE_DIAMOND);
        emit LibEventHandler.TransferBatch(OWNER, SUSPECT, address(0), burnIds, burnQtys);
        vm.expectEmit(true, true, true, true, BASE_WEARABLE_DIAMOND);
        emit LibEventHandler.TransferBatch(OWNER, SUSPECT, BASE_AAVEGOTCHI_DIAMOND, returnIds, returnQtys);
    }

    function _assertFacetsIntact(IDiamondLoupe.Facet[] memory beforeCut) internal {
        assertEq(LOUPE.facetAddress(ShopFacet.purchaseItemsWithGhst.selector), address(0));
        assertEq(LOUPE.facetAddress(ShopFacet.purchaseTransferItemsWithGhst.selector), address(0));
        assertEq(LOUPE.facetAddress(ShopFacet.buyPortals.selector), SHOP_FACET);
        assertEq(LOUPE.facetAddress(ShopFacet.mintPortals.selector), SHOP_FACET);
        assertEq(LOUPE.facetFunctionSelectors(SHOP_FACET).length, 2);

        assertEq(LOUPE.facetAddresses().length, beforeCut.length);
        for (uint256 i; i < beforeCut.length; i++) {
            address facet = beforeCut[i].facetAddress;
            if (facet == SHOP_FACET) continue;
            bytes4[] memory selectors = beforeCut[i].functionSelectors;
            assertEq(abi.encode(LOUPE.facetFunctionSelectors(facet)), abi.encode(selectors));
            for (uint256 j; j < selectors.length; j++) {
                assertEq(LOUPE.facetAddress(selectors[j]), facet);
            }
        }
    }

    function _assertListingsCancelled() internal {
        uint256[11] memory listingIds = [uint256(6239), 6240, 6241, 6243, 6244, 6245, 6246, 6247, 6248, 6249, 6250];
        for (uint256 i; i < listingIds.length; i++) {
            ERC1155Listing memory listing = MARKET_GETTER.getERC1155Listing(listingIds[i]);
            assertTrue(listing.cancelled, "listing not cancelled");
            assertFalse(listing.sold, "listing unexpectedly sold");
            ERC1155Listing memory byToken =
                MARKET_GETTER.getERC1155ListingFromToken(listing.erc1155TokenAddress, listing.erc1155TypeId, SUSPECT);
            assertEq(byToken.listingId, 0, "listing mapping not cleared");
        }
    }

    function _assertBalancesAndSupply() internal {
        assertEq(ITEMS.itemBalances(SUSPECT).length, 0);

        uint256[9] memory burnIds = [uint256(82), 90, 110, 116, 123, 126, 127, 128, 129];
        uint256[9] memory expectedPostTotalQty = [uint256(124), 991, 249, 246, 497, 60, 29, 112, 37];
        for (uint256 i; i < burnIds.length; i++) {
            assertEq(ITEMS.balanceOf(SUSPECT, burnIds[i]), 0);
            assertEq(IERC1155(BASE_WEARABLE_DIAMOND).balanceOf(SUSPECT, burnIds[i]), 0);
            assertEq(ITEMS.getItemType(burnIds[i]).totalQuantity, expectedPostTotalQty[i], "totalQuantity mismatch");
        }

        // Pre-pause sold items (ID 96 and ID 157) stay untouched.
        assertEq(ITEMS.getItemType(96).totalQuantity, 500);
        assertEq(ITEMS.getItemType(157).totalQuantity, 500);

        uint256[3] memory returnIds = [uint256(90), 95, 117];
        uint256[3] memory returnQtys = [uint256(1), 1, 22];
        for (uint256 i; i < returnIds.length; i++) {
            assertEq(ITEMS.balanceOf(SUSPECT, returnIds[i]), 0);
            assertEq(ITEMS.balanceOf(BASE_AAVEGOTCHI_DIAMOND, returnIds[i]), returnQtys[i]);
            assertEq(IERC1155(BASE_WEARABLE_DIAMOND).balanceOf(BASE_AAVEGOTCHI_DIAMOND, returnIds[i]), returnQtys[i]);
        }
        assertEq(ITEMS.getItemType(95).totalQuantity, 500);
        assertEq(ITEMS.getItemType(117).totalQuantity, 1001);
    }

    function _assertPostUnpause() internal {
        vm.prank(NORMAL_USER);
        vm.expectRevert("ItemsTransfer: Can't transfer to 0 address");
        IERC1155(BASE_AAVEGOTCHI_DIAMOND).safeTransferFrom(NORMAL_USER, address(0), 82, 0, "");
        vm.prank(NORMAL_USER);
        vm.expectRevert("ItemsTransfer: Can't transfer to 0 address");
        IERC1155(BASE_WEARABLE_DIAMOND).safeTransferFrom(NORMAL_USER, address(0), 82, 0, "");

        uint256[] memory empty = new uint256[](0);
        vm.prank(NORMAL_USER);
        vm.expectRevert("Diamond: Function does not exist");
        ShopFacet(BASE_AAVEGOTCHI_DIAMOND).purchaseItemsWithGhst(NORMAL_USER, empty, empty);
        vm.prank(NORMAL_USER);
        vm.expectRevert("Diamond: Function does not exist");
        ShopFacet(BASE_AAVEGOTCHI_DIAMOND).purchaseTransferItemsWithGhst(NORMAL_USER, empty, empty);

        // Normal users cannot call buyPortals or mintPortals after unpause.
        vm.prank(NORMAL_USER);
        vm.expectRevert("ShopFacet: Can only purchase from Haunt 1");
        ShopFacet(BASE_AAVEGOTCHI_DIAMOND).buyPortals(NORMAL_USER, 100 ether);
        vm.prank(NORMAL_USER);
        vm.expectRevert("LibAppStorage: only an ItemManager can call this function");
        ShopFacet(BASE_AAVEGOTCHI_DIAMOND).mintPortals(NORMAL_USER, 1);

        uint256[11] memory listingIds = [uint256(6239), 6240, 6241, 6243, 6244, 6245, 6246, 6247, 6248, 6249, 6250];
        for (uint256 i; i < listingIds.length; i++) {
            ERC1155Listing memory listing = MARKET_GETTER.getERC1155Listing(listingIds[i]);
            vm.prank(NORMAL_USER);
            vm.expectRevert("ERC1155Marketplace: listing is cancelled");
            ERC1155MarketplaceFacet(BASE_AAVEGOTCHI_DIAMOND).executeERC1155Listing(listingIds[i], 1, listing.priceInWei);
        }
    }

    function _twoPurchaseCut() internal pure returns (IDiamondCut.FacetCut[] memory cut) {
        bytes4[] memory selectors = new bytes4[](2);
        selectors[0] = ShopFacet.purchaseItemsWithGhst.selector;
        selectors[1] = ShopFacet.purchaseTransferItemsWithGhst.selector;
        cut = new IDiamondCut.FacetCut[](1);
        cut[0] = IDiamondCut.FacetCut(address(0), IDiamondCut.FacetCutAction.Remove, selectors);
    }

    function assertBothPaused() internal {
        vm.prank(NORMAL_USER);
        vm.expectRevert("AppStorage: Diamond paused");
        IERC1155(BASE_AAVEGOTCHI_DIAMOND).safeTransferFrom(NORMAL_USER, address(0), 82, 0, "");
        vm.prank(NORMAL_USER);
        vm.expectRevert("WearablesFacet: Contract paused");
        IERC1155(BASE_WEARABLE_DIAMOND).safeTransferFrom(NORMAL_USER, address(0), 82, 0, "");
    }
}
