// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PrototypeBase} from "./PrototypeBase.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {BaseAccount} from "account-abstraction/core/BaseAccount.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";

import {PQSmartAccount} from "../src/PQSmartAccount.sol";
import {PQSmartAccountV2} from "./mocks/PQSmartAccountV2.sol";
import {IValidator} from "../src/IValidator.sol";

///   forge test --mc PQSmartAccountTest -vv
contract PQSmartAccountTest is PrototypeBase {
    uint256 internal constant KEY2 = uint256(keccak256("pq-wallet-prototype/key2"));
    uint256 internal constant KEY3 = uint256(keccak256("pq-wallet-prototype/key3"));

    PQSmartAccount internal acct;

    function setUp() public override {
        super.setUp();
        acct = factory.createAccount(ecdsaV, _ecdsaKey(ECDSA_KEY), 0);
        vm.deal(address(acct), 1 ether);
    }

    function _currentKey() internal view returns (IValidator v, bytes memory key) {
        return acct.validator();
    }

    // ------------------------------------------------------------------ deployment

    function test_counterfactualDeployThroughInitCode() public {
        bytes memory key = _ecdsaKey(ECDSA_KEY);
        address predicted = factory.getAddress(ecdsaV, key, 7);
        assertEq(predicted.code.length, 0);
        vm.deal(predicted, 1 ether);

        PackedUserOperation memory op = _op(predicted, _transfer());
        op.initCode = abi.encodePacked(address(factory), abi.encodeCall(factory.createAccount, (ecdsaV, key, 7)));
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        uint256 before = recipient.balance;
        _handle(op);

        assertGt(predicted.code.length, 0, "deployed");
        assertEq(recipient.balance, before + 1, "first userOp executed");
        assertEq(
            address(uint160(uint256(vm.load(predicted, ERC1967Utils.IMPLEMENTATION_SLOT)))), address(impl), "proxy"
        );
    }

    function test_implementationCannotBeInitialized() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(ecdsaV, _ecdsaKey(KEY3));
    }

    function test_proxyCannotBeReinitialized() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        acct.initialize(ecdsaV, _ecdsaKey(KEY3));
    }

    // ------------------------------------------------------------------ userOps

    function test_userOpWithCurrentValidator() public {
        PackedUserOperation memory op = _op(address(acct), _transfer());
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        uint256 before = recipient.balance;
        _handle(op);
        assertEq(recipient.balance, before + 1);
    }

    function test_userOpWithWrongKeyIsRejected() public {
        PackedUserOperation memory op = _op(address(acct), _transfer());
        op.signature = _ecdsaSig(KEY3, ep.getUserOpHash(op));
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA24 signature error"));
        _handle(op);
    }

    // ------------------------------------------------------------------ validator swap

    /// Key rotation through `execute` to self, proven by the new key.
    function test_rotateKeyThroughExecuteToSelf() public {
        bytes memory newKey = _ecdsaKey(KEY2);
        bytes memory proof = _ecdsaSig(KEY2, acct.validatorChangeHash(ecdsaV, newKey));
        bytes memory call = abi.encodeCall(PQSmartAccount.setValidator, (ecdsaV, newKey, proof));
        PackedUserOperation memory op =
            _op(address(acct), abi.encodeCall(BaseAccount.execute, (address(acct), 0, call)));
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        _handle(op);

        (, bytes memory key) = _currentKey();
        assertEq(key, newKey, "rotated");

        // old key no longer works, new key does
        op = _op(address(acct), _transfer());
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA24 signature error"));
        _handle(op);
        op.signature = _ecdsaSig(KEY2, ep.getUserOpHash(op));
        _handle(op);
    }

    function test_setValidatorRejectsProofFromWrongKey() public {
        bytes memory newKey = _ecdsaKey(KEY2);
        bytes memory proof = _ecdsaSig(KEY3, acct.validatorChangeHash(ecdsaV, newKey));
        vm.prank(address(ep));
        vm.expectRevert(PQSmartAccount.InvalidValidatorProof.selector);
        acct.setValidator(ecdsaV, newKey, proof);
    }

    function test_setValidatorRejectsProofForOtherAccount() public {
        PQSmartAccount other = factory.createAccount(ecdsaV, _ecdsaKey(ECDSA_KEY), 1);
        bytes memory newKey = _ecdsaKey(KEY2);
        bytes memory proof = _ecdsaSig(KEY2, other.validatorChangeHash(ecdsaV, newKey));
        vm.prank(address(ep));
        vm.expectRevert(PQSmartAccount.InvalidValidatorProof.selector);
        acct.setValidator(ecdsaV, newKey, proof);
    }

    function test_setValidatorRejectsAddressWithoutCode() public {
        vm.prank(address(ep));
        vm.expectRevert(PQSmartAccount.InvalidValidator.selector);
        acct.setValidator(IValidator(makeAddr("eoa")), _ecdsaKey(KEY2), "");
    }

    /// ECDSA -> hybrid (first key + second key) -> second key only, same address throughout.
    function test_swapEcdsaToHybridToSecondKeyOnly() public {
        bytes memory hybridKey = _hybridKey(KEY2);
        bytes memory secondKey = _ecdsaKey(KEY2);

        // 1. ECDSA-signed userOp installs the hybrid validator, with a hybrid proof
        bytes memory proof = _hybridSig(KEY2, acct.validatorChangeHash(hybridV, hybridKey));
        PackedUserOperation memory op =
            _op(address(acct), abi.encodeCall(PQSmartAccount.setValidator, (hybridV, hybridKey, proof)));
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        _handle(op);
        (IValidator v,) = _currentKey();
        assertEq(address(v), address(hybridV), "hybrid installed");

        // 2. ECDSA alone no longer validates
        op = _op(address(acct), _transfer());
        bytes32 h = ep.getUserOpHash(op);
        op.signature = _ecdsaSig(ECDSA_KEY, h);
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA24 signature error"));
        _handle(op);

        // 3. both keys do
        op.signature = _hybridSig(KEY2, h);
        uint256 before = recipient.balance;
        _handle(op);
        assertEq(recipient.balance, before + 1, "hybrid userOp executed");

        // 4. drop the first key: hybrid-signed userOp installs the second key alone
        proof = _ecdsaSig(KEY2, acct.validatorChangeHash(ecdsaV, secondKey));
        op = _op(address(acct), abi.encodeCall(PQSmartAccount.setValidator, (ecdsaV, secondKey, proof)));
        op.signature = _hybridSig(KEY2, ep.getUserOpHash(op));
        _handle(op);
        (v,) = _currentKey();
        assertEq(address(v), address(ecdsaV), "single validator installed");

        // 5. the first key alone is rejected, the second alone works
        op = _op(address(acct), _transfer());
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA24 signature error"));
        _handle(op);
        op.signature = _ecdsaSig(KEY2, ep.getUserOpHash(op));
        _handle(op);
        assertEq(recipient.balance, before + 2, "second-key userOp executed");
    }

    // ------------------------------------------------------------------ upgrade

    function test_upgradeKeepsAddressStateAndValidator() public {
        PQSmartAccountV2 v2 = new PQSmartAccountV2(IEntryPoint(address(ep)));
        (IValidator vBefore, bytes memory kBefore) = _currentKey();
        uint256 balBefore = address(acct).balance;

        PackedUserOperation memory op =
            _op(address(acct), abi.encodeCall(UUPSUpgradeable.upgradeToAndCall, (address(v2), "")));
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        _handle(op);

        assertEq(PQSmartAccountV2(payable(address(acct))).version(), 2, "new code");
        (IValidator vAfter, bytes memory kAfter) = _currentKey();
        assertEq(address(vAfter), address(vBefore), "validator kept");
        assertEq(kAfter, kBefore, "key kept");
        assertLt(address(acct).balance, balBefore, "paid for the op from the same balance");

        // the next userOp still validates with the same key
        op = _op(address(acct), _transfer());
        op.signature = _ecdsaSig(ECDSA_KEY, ep.getUserOpHash(op));
        uint256 before = recipient.balance;
        _handle(op);
        assertEq(recipient.balance, before + 1);
    }

    function test_upgradeToNonUUPSContractFails() public {
        vm.prank(address(ep));
        vm.expectRevert(abi.encodeWithSelector(ERC1967Utils.ERC1967InvalidImplementation.selector, address(ecdsaV)));
        acct.upgradeToAndCall(address(ecdsaV), "");
    }

    // ------------------------------------------------------------------ access control

    function test_privilegedPathsRejectOtherCallers() public {
        address attacker = makeAddr("attacker");
        bytes memory k = _ecdsaKey(KEY3);
        bytes memory proof = _ecdsaSig(KEY3, acct.validatorChangeHash(ecdsaV, k)); // a valid proof: only the caller is wrong
        vm.startPrank(attacker);
        vm.expectRevert(abi.encodeWithSelector(PQSmartAccount.OnlyEntryPointOrSelf.selector, attacker));
        acct.setValidator(ecdsaV, k, proof);
        vm.expectRevert(abi.encodeWithSelector(PQSmartAccount.OnlyEntryPointOrSelf.selector, attacker));
        acct.upgradeToAndCall(address(impl), "");
        vm.expectRevert(abi.encodeWithSelector(PQSmartAccount.OnlyEntryPointOrSelf.selector, attacker));
        acct.execute(attacker, 1 ether, "");
        vm.stopPrank();
    }

    // ------------------------------------------------------------------ ERC-1271

    function test_erc1271IsAccountBound() public {
        bytes32 h = keccak256("hello");
        bytes memory good = _ecdsaSig(ECDSA_KEY, acct.replaySafeHash(h));
        assertEq(acct.isValidSignature(h, good), IERC1271.isValidSignature.selector, "valid");
        assertEq(acct.isValidSignature(h, _ecdsaSig(ECDSA_KEY, h)), bytes4(0xffffffff), "raw hash not accepted");

        PQSmartAccount other = factory.createAccount(ecdsaV, _ecdsaKey(ECDSA_KEY), 1);
        assertEq(other.isValidSignature(h, good), bytes4(0xffffffff), "not replayable on another account");
    }
}
