// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";

import {PrototypeBase} from "./PrototypeBase.sol";
import {PQSmartAccount} from "../src/PQSmartAccount.sol";

/// The tests run on the canonical EntryPoint v0.8 (runtime code vendored from Sepolia), not on a local build that
/// could differ in compiler settings or version.
///   forge test --mc EntryPointV08Test -vv
contract EntryPointV08Test is PrototypeBase {
    /// keccak256 of the code at ENTRYPOINT_V08 on Sepolia (cast code | cast keccak). Mainnet's differs only in two
    /// EIP-712 immutables: the cached chain id and the domain separator built from it.
    bytes32 internal constant SEPOLIA_CODE_HASH = 0xe07af503ad1c64355b712a3fba2341cb6cf83a62fa80b23469c2a283c12dd7d5;
    /// Same on Sepolia and mainnet
    bytes32 internal constant SENDER_CREATOR_CODE_HASH =
        0xc69a1b3a000d570bc86eb096ee63a9014a17951ad616d720882ec61432b00fcf;

    function test_fixtureIsCanonicalV08() public view {
        assertEq(keccak256(_fixture(ENTRYPOINT_V08_FIXTURE)), SEPOLIA_CODE_HASH, "fixture");
        assertEq(keccak256(_fixture(SENDER_CREATOR_V08_FIXTURE)), SENDER_CREATOR_CODE_HASH, "sender creator fixture");
    }

    function test_testsRunOnTheVendoredV08() public view {
        assertEq(address(ep), ENTRYPOINT_V08, "canonical address");
        assertEq(address(ep).codehash, SEPOLIA_CODE_HASH, "v0.8 code");
        assertEq(SENDER_CREATOR_V08.codehash, SENDER_CREATOR_CODE_HASH, "sender creator code");
    }

    /// v0.9 ignores initCode when the sender already has code; v0.8 rejects the userOp.
    function test_initCodeForDeployedSenderIsRejected() public {
        bytes memory key = _ecdsaKey(ECDSA_KEY);
        PQSmartAccount acct = factory.createAccount(ecdsaV, key, 0);
        vm.deal(address(acct), 1 ether);
        PackedUserOperation memory op = _op(address(acct), _transfer());
        op.initCode = abi.encodePacked(address(factory), abi.encodeCall(factory.createAccount, (ecdsaV, key, 0)));
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA10 sender already constructed"));
        _handle(op);
    }
}
