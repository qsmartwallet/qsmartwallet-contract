// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {BaseAccount} from "account-abstraction/core/BaseAccount.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";

import {PrototypeBase} from "./PrototypeBase.sol";
import {PQSmartAccount} from "../src/PQSmartAccount.sol";
import {PQSmartAccountV2} from "./mocks/PQSmartAccountV2.sol";
import {IValidator} from "../src/IValidator.sol";

/// The wallet's "update your account" step: one userOp whose callData is
/// executeBatch([upgradeToAndCall(newImpl, ""), setValidator(newValidator, newKey, proof)]), either part optional.
/// Hybrids pair two ECDSA keys here so Foundry can sign both halves; replacing the second half's key stands in for a
/// new leanSPHINCS verifier, which lives inside the validator key.
///   forge test --mc AccountUpdateTest -vv
contract AccountUpdateTest is PrototypeBase {
    uint256 internal constant K1 = uint256(keccak256("quantum-update/k1"));
    uint256 internal constant K2 = uint256(keccak256("quantum-update/k2"));
    uint256 internal constant K3 = uint256(keccak256("quantum-update/k3"));
    uint256 internal constant K4 = uint256(keccak256("quantum-update/k4"));

    address internal newImpl;

    function setUp() public override {
        super.setUp();
        newImpl = address(new PQSmartAccountV2(IEntryPoint(address(ep))));
    }

    function _hkey(uint256 a, uint256 b) internal view returns (bytes memory) {
        return abi.encode(ecdsaV, _ecdsaKey(a), ecdsaV, _ecdsaKey(b));
    }

    function _hsig(uint256 a, uint256 b, bytes32 h) internal pure returns (bytes memory) {
        return abi.encode(_ecdsaSig(a, h), _ecdsaSig(b, h));
    }

    function _update(address account, address impl_, bytes memory newKey, bytes memory proof)
        internal
        view
        returns (bytes memory)
    {
        BaseAccount.Call[] memory calls = new BaseAccount.Call[](impl_ == address(0) ? 1 : 2);
        uint256 i;
        if (impl_ != address(0)) {
            calls[i++] = BaseAccount.Call(account, 0, abi.encodeCall(UUPSUpgradeable.upgradeToAndCall, (impl_, "")));
        }
        calls[i] = BaseAccount.Call(account, 0, abi.encodeCall(PQSmartAccount.setValidator, (hybridV, newKey, proof)));
        return abi.encodeCall(BaseAccount.executeBatch, (calls));
    }

    function _implOf(address account) internal view returns (address) {
        return address(uint160(uint256(vm.load(account, ERC1967Utils.IMPLEMENTATION_SLOT))));
    }

    function _keyOf(address account) internal view returns (bytes memory key) {
        (, key) = PQSmartAccount(payable(account)).validator();
    }

    function test_updateDeployedAccountInOneUserOp() public {
        PQSmartAccount acct = factory.createAccount(hybridV, _hkey(K1, K2), 0);
        vm.deal(address(acct), 1 ether);
        bytes memory newKey = _hkey(K1, K3);
        bytes memory proof = _hsig(K1, K3, acct.validatorChangeHash(hybridV, newKey));
        PackedUserOperation memory op = _op(address(acct), _update(address(acct), newImpl, newKey, proof));
        op.signature = _hsig(K1, K2, ep.getUserOpHash(op));
        _handle(op);

        assertEq(PQSmartAccountV2(payable(address(acct))).version(), 2, "upgraded");
        assertEq(_keyOf(address(acct)), newKey, "key changed");
        // old key rejected, new key accepted
        op = _op(address(acct), _transfer());
        op.signature = _hsig(K1, K2, ep.getUserOpHash(op));
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA24 signature error"));
        _handle(op);
        op.signature = _hsig(K1, K3, ep.getUserOpHash(op));
        uint256 before = recipient.balance;
        _handle(op);
        assertEq(recipient.balance, before + 1, "new key signs");
    }

    function test_undeployedAccountDeploysThroughOriginalFactoryAndUpdatesInSameUserOp() public {
        address predicted = factory.getAddress(hybridV, _hkey(K1, K2), 0);
        vm.deal(predicted, 1 ether); // it only ever received funds
        bytes memory newKey = _hkey(K1, K3);
        // the proof binds the account's address, which is known before deployment
        bytes32 changeHash = keccak256(
            abi.encode(
                keccak256("PQSmartAccount.ValidatorChange"), predicted, block.chainid, hybridV, keccak256(newKey)
            )
        );
        bytes memory proof = _hsig(K1, K3, changeHash);
        PackedUserOperation memory op = _op(predicted, _update(predicted, newImpl, newKey, proof));
        op.initCode =
            abi.encodePacked(address(factory), abi.encodeCall(factory.createAccount, (hybridV, _hkey(K1, K2), 0)));
        op.signature = _hsig(K1, K2, ep.getUserOpHash(op));
        _handle(op);

        assertGt(predicted.code.length, 0, "deployed");
        assertEq(PQSmartAccountV2(payable(predicted)).version(), 2, "upgraded");
        assertEq(_keyOf(predicted), newKey, "key changed");
        assertEq(PQSmartAccount(payable(predicted)).validatorChangeHash(hybridV, newKey), changeHash, "same hash");
    }

    function test_failedUpdateLeavesAccountUntouched() public {
        PQSmartAccount acct = factory.createAccount(hybridV, _hkey(K1, K2), 0);
        vm.deal(address(acct), 1 ether);
        bytes memory newKey = _hkey(K1, K3);
        bytes memory badProof = _hsig(K1, K4, acct.validatorChangeHash(hybridV, newKey)); // wrong second half
        PackedUserOperation memory op = _op(address(acct), _update(address(acct), newImpl, newKey, badProof));
        op.signature = _hsig(K1, K2, ep.getUserOpHash(op));
        vm.recordLogs();
        _handle(op); // included; its execution reverts inside the EntryPoint
        assertTrue(_userOpReverted(), "execution reverted");

        assertEq(_implOf(address(acct)), address(impl), "implementation unchanged");
        assertEq(_keyOf(address(acct)), _hkey(K1, K2), "key unchanged");
        op = _op(address(acct), _transfer());
        op.signature = _hsig(K1, K2, ep.getUserOpHash(op));
        uint256 before = recipient.balance;
        _handle(op);
        assertEq(recipient.balance, before + 1, "old key still signs");
    }

    function test_erc1271StillWorksAfterUpdate() public {
        PQSmartAccount acct = factory.createAccount(hybridV, _hkey(K1, K2), 0);
        vm.deal(address(acct), 1 ether);
        bytes memory newKey = _hkey(K1, K3);
        bytes memory proof = _hsig(K1, K3, acct.validatorChangeHash(hybridV, newKey));
        PackedUserOperation memory op = _op(address(acct), _update(address(acct), newImpl, newKey, proof));
        op.signature = _hsig(K1, K2, ep.getUserOpHash(op));
        _handle(op);
        assertEq(_implOf(address(acct)), newImpl, "precondition: updated");

        bytes32 msgHash = keccak256("hello");
        bytes32 bound = acct.replaySafeHash(msgHash);
        assertEq(acct.isValidSignature(msgHash, _hsig(K1, K3, bound)), IERC1271.isValidSignature.selector, "new key");
        assertEq(acct.isValidSignature(msgHash, _hsig(K1, K2, bound)), bytes4(0xffffffff), "old key");
        // bound to the account's own address, not to the implementation it now runs
        assertEq(
            bound, keccak256(abi.encode(keccak256("PQSmartAccount.ERC1271"), address(acct), block.chainid, msgHash))
        );
    }

    /// Whether the last handleOps logged UserOperationEvent with success == false.
    function _userOpReverted() internal view returns (bool) {
        bytes32 topic = IEntryPoint.UserOperationEvent.selector;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] == topic) {
                (, bool success,,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
                return !success;
            }
        }
        revert("no UserOperationEvent");
    }
}
