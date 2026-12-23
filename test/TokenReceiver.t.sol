// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC1155} from "@openzeppelin/contracts/token/ERC1155/ERC1155.sol";

import {PrototypeBase} from "./PrototypeBase.sol";
import {PQSmartAccount} from "../src/PQSmartAccount.sol";

contract TestNFT is ERC721("Test NFT", "TNFT") {
    function mint(address to, uint256 id) external {
        _safeMint(to, id);
    }
}

contract TestMulti is ERC1155("") {
    function mint(address to, uint256 id, uint256 amount) external {
        _mint(to, id, amount, "");
    }

    function mintBatch(address to, uint256[] memory ids, uint256[] memory amounts) external {
        _mintBatch(to, ids, amounts, "");
    }
}

///   forge test --mc TokenReceiverTest -vv
contract TokenReceiverTest is PrototypeBase {
    PQSmartAccount internal acct;
    TestNFT internal nft;
    TestMulti internal multi;

    function setUp() public override {
        super.setUp();
        acct = factory.createAccount(ecdsaV, _ecdsaKey(ECDSA_KEY), 0);
        nft = new TestNFT();
        multi = new TestMulti();
    }

    function test_receivesSafeMintedERC721() public {
        nft.mint(address(acct), 1);
        assertEq(nft.ownerOf(1), address(acct));
    }

    function test_receivesERC721SafeTransferWithData() public {
        address alice = makeAddr("alice");
        nft.mint(alice, 2);
        vm.prank(alice);
        nft.safeTransferFrom(alice, address(acct), 2, hex"1234");
        assertEq(nft.ownerOf(2), address(acct));
    }

    function test_receivesERC1155Single() public {
        multi.mint(address(acct), 7, 5);
        assertEq(multi.balanceOf(address(acct), 7), 5);
    }

    function test_receivesERC1155Batch() public {
        uint256[] memory ids = new uint256[](2);
        ids[0] = 1;
        ids[1] = 2;
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = 3;
        amounts[1] = 4;
        multi.mintBatch(address(acct), ids, amounts);
        assertEq(multi.balanceOf(address(acct), 1), 3);
        assertEq(multi.balanceOf(address(acct), 2), 4);
    }

    function test_supportsInterfaceReportsWhatTheAccountImplements() public view {
        assertTrue(_supports(0x01ffc9a7), "IERC165");
        assertTrue(_supports(0x150b7a02), "IERC721Receiver");
        assertTrue(_supports(0x4e2312e0), "IERC1155Receiver");
        assertTrue(_supports(0x1626ba7e), "IERC1271");
    }

    function test_supportsInterfaceRejectsUnknownIds() public view {
        assertFalse(_supports(0xffffffff));
        assertFalse(_supports(0x80ac58cd)); // IERC721 itself: the account is not a token
        assertFalse(_supports(0x00000000));
    }

    /// Low-level so the tests compile before the account has `supportsInterface`; a missing function counts as false.
    function _supports(bytes4 id) internal view returns (bool) {
        (bool ok, bytes memory ret) = address(acct).staticcall(abi.encodeWithSignature("supportsInterface(bytes4)", id));
        return ok && ret.length == 32 && abi.decode(ret, (bool));
    }
}
