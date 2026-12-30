// SPDX-License-Identifier: MIT
pragma solidity 0.8.1;

import {AppStorage, ERC1155Listing, LibAppStorage} from "../libraries/LibAppStorage.sol";
import {LibERC1155Marketplace} from "../libraries/LibERC1155Marketplace.sol";
import {LibItems} from "../libraries/LibItems.sol";
import {ShopFacet} from "../facets/ShopFacet.sol";
import {IEventHandlerFacet} from "../WearableDiamond/interfaces/IEventHandlerFacet.sol";
import {LibDiamond} from "../../shared/libraries/LibDiamond.sol";

/// @notice One-time diamondCut initializer for Base:
/// 1) Verifies purchaseItemsWithGhst & purchaseTransferItemsWithGhst were removed while Portal selectors stay intact.
/// 2) Cancels the 11 open Baazaar listings (6239..6250 excl. 6242) created from the Dec 24 Maall price-unit exploit.
/// 3) Burns the 1,280 newly minted exploit items and restores each ItemType.totalQuantity.
/// 4) Returns the 24 Diamond-inventory exploit items to the Aavegotchi Diamond.
contract InitRemoveShopFacetAndRecover {
    uint256 internal constant BASE_CHAIN_ID = 8453;
    address internal constant DIAMOND = 0xA99c4B08201F2913Db8D28e71d020c4298F29dBF;
    address internal constant WEARABLE_DIAMOND = 0x052e6c114a166B0e91C2340370d72D4C33752B4b;
    address internal constant SHOP_FACET = 0x73F9bF1982d2e63b0DEBCDBC43b22B8d45A569cD;
    address internal constant OWNER = 0x01F010a5e001fe9d6940758EA5e8c777885E351e;
    address internal constant SUSPECT = 0x466A25f7E72F61089A0311650F9d835D7B825B0A;

    function init() external {
        require(block.chainid == BASE_CHAIN_ID, "Init: Expected Base");
        require(address(this) == DIAMOND, "Init: Diamond delegatecall only");
        LibDiamond.enforceIsContractOwner();
        require(LibDiamond.contractOwner() == OWNER, "Init: Unexpected owner");

        AppStorage storage s = LibAppStorage.diamondStorage();
        require(s.diamondPaused, "Init: Diamond not paused");
        require(s.wearableDiamond == WEARABLE_DIAMOND, "Init: Unexpected wearable diamond");

        LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
        require(
            ds.selectorToFacetAndPosition[ShopFacet.purchaseItemsWithGhst.selector].facetAddress == address(0),
            "Init: purchaseItemsWithGhst still installed"
        );
        require(
            ds.selectorToFacetAndPosition[ShopFacet.purchaseTransferItemsWithGhst.selector].facetAddress == address(0),
            "Init: purchaseTransferItemsWithGhst still installed"
        );
        require(
            ds.selectorToFacetAndPosition[ShopFacet.buyPortals.selector].facetAddress == SHOP_FACET,
            "Init: buyPortals missing"
        );
        require(
            ds.selectorToFacetAndPosition[ShopFacet.mintPortals.selector].facetAddress == SHOP_FACET,
            "Init: mintPortals missing"
        );
        require(ds.facetFunctionSelectors[SHOP_FACET].functionSelectors.length == 2, "Init: Unexpected ShopFacet size");

        _cancelExploitListings(s);
        _burnMintedExploitItems(s);
        _returnInventoryExploitItems(s);

        require(s.ownerItems[SUSPECT].length == 0, "Init: Suspect still holds items");
    }

    function _cancelExploitListings(AppStorage storage s) internal {
        uint256[11] memory listingIds = [uint256(6239), 6240, 6241, 6243, 6244, 6245, 6246, 6247, 6248, 6249, 6250];
        for (uint256 i; i < listingIds.length; i++) {
            uint256 listingId = listingIds[i];
            ERC1155Listing storage listing = s.erc1155Listings[listingId];
            require(listing.timeCreated != 0 && listing.seller == SUSPECT, "Init: Unexpected listing");
            require(!listing.cancelled && !listing.sold, "Init: Listing not active");
            LibERC1155Marketplace.cancelERC1155Listing(listingId, SUSPECT);
        }
    }

    function _burnMintedExploitItems(AppStorage storage s) internal {
        // TX 0xba673bf8... minted 1,281 items; 1x ID 96 sold before pause, leaving 1,280 minted items.
        uint256[] memory ids = new uint256[](9);
        uint256[] memory qtys = new uint256[](9);
        ids[0] = 82;
        qtys[0] = 1;
        ids[1] = 90;
        qtys[1] = 9;
        ids[2] = 110;
        qtys[2] = 1;
        ids[3] = 116;
        qtys[3] = 4;
        ids[4] = 123;
        qtys[4] = 3;
        ids[5] = 126;
        qtys[5] = 440;
        ids[6] = 127;
        qtys[6] = 221;
        ids[7] = 128;
        qtys[7] = 388;
        ids[8] = 129;
        qtys[8] = 213;

        for (uint256 i; i < ids.length; i++) {
            LibItems.removeFromOwner(SUSPECT, ids[i], qtys[i]);
            s.itemTypes[ids[i]].totalQuantity -= qtys[i];
        }
        IEventHandlerFacet(s.wearableDiamond).emitTransferBatchEvent(OWNER, SUSPECT, address(0), ids, qtys);
    }

    function _returnInventoryExploitItems(AppStorage storage s) internal {
        // TX 0xa7c7d058... took 29 Diamond-inventory items; 5x ID 157 sold before pause, leaving 24 items.
        uint256[] memory ids = new uint256[](3);
        uint256[] memory qtys = new uint256[](3);
        ids[0] = 90;
        qtys[0] = 1;
        ids[1] = 95;
        qtys[1] = 1;
        ids[2] = 117;
        qtys[2] = 22;

        for (uint256 i; i < ids.length; i++) {
            LibItems.removeFromOwner(SUSPECT, ids[i], qtys[i]);
            LibItems.addToOwner(address(this), ids[i], qtys[i]);
        }
        IEventHandlerFacet(s.wearableDiamond).emitTransferBatchEvent(OWNER, SUSPECT, address(this), ids, qtys);
    }
}
