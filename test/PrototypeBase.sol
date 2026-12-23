// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {BaseAccount} from "account-abstraction/core/BaseAccount.sol";

import {PQSmartAccount} from "../src/PQSmartAccount.sol";
import {PQSmartAccountFactory} from "../src/PQSmartAccountFactory.sol";
import {ECDSAValidator} from "../src/validators/ECDSAValidator.sol";
import {HybridValidator} from "../src/validators/HybridValidator.sol";

/// Shared fixtures: the canonical EntryPoint v0.8 (Sepolia's runtime code, at its real address, on Sepolia's chain id),
/// implementation, factory, validators: the exact EntryPoint the contracts use in production. ECDSA signs with forge cheatcodes; hybrids here pair two ECDSA keys so every
/// signature is made in-process.
abstract contract PrototypeBase is Test {
    uint256 internal constant ECDSA_KEY = uint256(keccak256("pq-wallet-bench/ecdsa"));

    address internal constant ENTRYPOINT_V08 = 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108;
    address internal constant SENDER_CREATOR_V08 = 0x449ED7C3e6Fee6a97311d4b55475DF59C44AdD33; // the EntryPoint's helper
    string internal constant ENTRYPOINT_V08_FIXTURE = "test/fixtures/entrypoint-v0.8.hex";
    string internal constant SENDER_CREATOR_V08_FIXTURE = "test/fixtures/sender-creator-v0.8.hex";

    function _fixture(string memory path) internal view returns (bytes memory) {
        return vm.parseBytes(vm.trim(vm.readFile(path)));
    }

    /// Puts EntryPoint v0.8 and its SenderCreator at their canonical addresses. Runs on Sepolia's chain id so the
    /// EntryPoint's cached EIP-712 domain (an immutable) is used exactly as on Sepolia.
    function _etchEntryPointV08() internal returns (IEntryPoint) {
        vm.chainId(11155111);
        vm.etch(ENTRYPOINT_V08, _fixture(ENTRYPOINT_V08_FIXTURE));
        vm.etch(SENDER_CREATOR_V08, _fixture(SENDER_CREATOR_V08_FIXTURE));
        return IEntryPoint(ENTRYPOINT_V08);
    }

    IEntryPoint internal ep;
    PQSmartAccount internal impl;
    PQSmartAccountFactory internal factory;
    ECDSAValidator internal ecdsaV;
    HybridValidator internal hybridV;
    address internal bundler;
    address internal recipient;

    function setUp() public virtual {
        ep = _etchEntryPointV08();
        impl = new PQSmartAccount(ep);
        factory = new PQSmartAccountFactory(impl);
        ecdsaV = new ECDSAValidator();
        hybridV = new HybridValidator();
        bundler = makeAddr("bundler");
        recipient = makeAddr("recipient");
        vm.deal(recipient, 1 ether); // existing account: no new-account surcharge on transfers
    }

    // ------------------------------------------------------------------ keys and signatures

    function _ecdsaKey(uint256 pk) internal pure returns (bytes memory) {
        return abi.encode(vm.addr(pk));
    }

    function _ecdsaSig(uint256 pk, bytes32 h) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, h);
        return abi.encodePacked(r, s, v);
    }

    /// Hybrid key: ECDSA_KEY first, `second` as the other half
    function _hybridKey(uint256 second) internal view returns (bytes memory) {
        return abi.encode(ecdsaV, _ecdsaKey(ECDSA_KEY), ecdsaV, _ecdsaKey(second));
    }

    function _hybridSig(uint256 second, bytes32 h) internal pure returns (bytes memory) {
        return abi.encode(_ecdsaSig(ECDSA_KEY, h), _ecdsaSig(second, h));
    }

    // ------------------------------------------------------------------ userOps

    function _op(address sender, bytes memory callData) internal view returns (PackedUserOperation memory op) {
        op.sender = sender;
        op.nonce = ep.getNonce(sender, 0);
        op.callData = callData;
        op.accountGasLimits = bytes32((uint256(3_000_000) << 128) | 3_000_000);
        op.preVerificationGas = 100_000;
        op.gasFees = bytes32((uint256(1 gwei) << 128) | 1 gwei);
    }

    function _transfer() internal view returns (bytes memory) {
        return abi.encodeCall(BaseAccount.execute, (recipient, 1, ""));
    }

    function _handle(PackedUserOperation memory op) internal {
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        vm.prank(bundler, bundler);
        ep.handleOps(ops, payable(bundler));
    }
}
