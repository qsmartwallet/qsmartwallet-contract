// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

// The production contracts, deployed through the standard CREATE2 deployer with one fixed salt, so they land at the
// same addresses on every chain that has the deployer and EntryPoint v0.8.
//
// deployments/deployments.json is the list of every deployment ever made, newest last; the wallet reads it to find
// and update accounts. Any change to a deployed contract's source (or to the compiler settings) changes its address:
// test/Deployment.t.sol then fails, and the fix is to APPEND a new entry, never to edit an old one. Accounts made
// from an old entry are updated in place from the wallet.

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {CommonBase} from "forge-std/Base.sol";
import {ILeanSphincs} from "lean-sphincs/ILeanSphincs.sol";

import {PQSmartAccount} from "../src/PQSmartAccount.sol";
import {PQSmartAccountFactory} from "../src/PQSmartAccountFactory.sol";
import {ECDSAValidator} from "../src/validators/ECDSAValidator.sol";
import {HybridValidator} from "../src/validators/HybridValidator.sol";
import {LeanSphincsValidator} from "../src/validators/LeanSphincsValidator.sol";

abstract contract Create2Deployment is CommonBase {
    /// upstream's verifier: assembled bytes, shipped in the pinned submodule (not compiled here)
    string internal constant LEAN_SPHINCS_INITCODE = "lib/lean-sphincs/evm/bytecode/leansphincs_initcode.hex";
    address internal constant ENTRYPOINT = 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108; // EntryPoint v0.8
    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    bytes32 internal constant SALT = keccak256("quantum-smart-wallet");

    struct Addresses {
        address leanSphincsVerifier;
        address ecdsaValidator;
        address leanSphincsValidator;
        address hybridValidator;
        address implementation;
        address factory;
    }

    /// Where each contract lands for the current source: CREATE2 arithmetic only, no chain access.
    function _predict() internal view returns (Addresses memory a) {
        a.leanSphincsVerifier = _create2Address(_verifierInitCode());
        a.ecdsaValidator = _create2Address(type(ECDSAValidator).creationCode);
        a.leanSphincsValidator = _create2Address(_leanSphincsValidatorInitCode(a.leanSphincsVerifier));
        a.hybridValidator = _create2Address(type(HybridValidator).creationCode);
        a.implementation = _create2Address(_implementationInitCode());
        a.factory = _create2Address(_factoryInitCode(a.implementation));
    }

    /// Deploys whatever is missing through CREATE2_DEPLOYER and returns the addresses. Never deploys any other way.
    function _deploy() internal returns (Addresses memory a) {
        require(CREATE2_DEPLOYER.code.length > 0, "no CREATE2 deployer");
        require(ENTRYPOINT.code.length > 0, "no EntryPoint v0.8");
        a.leanSphincsVerifier = _deployOne(_verifierInitCode(), "LeanSphincs verifier");
        a.ecdsaValidator = _deployOne(type(ECDSAValidator).creationCode, "ECDSAValidator");
        a.leanSphincsValidator =
            _deployOne(_leanSphincsValidatorInitCode(a.leanSphincsVerifier), "LeanSphincsValidator");
        a.hybridValidator = _deployOne(type(HybridValidator).creationCode, "HybridValidator");
        a.implementation = _deployOne(_implementationInitCode(), "PQSmartAccount");
        a.factory = _deployOne(_factoryInitCode(a.implementation), "PQSmartAccountFactory");
    }

    function _verifierInitCode() private view returns (bytes memory) {
        return vm.parseBytes(vm.readFile(LEAN_SPHINCS_INITCODE));
    }

    function _leanSphincsValidatorInitCode(address verifier) private pure returns (bytes memory) {
        return abi.encodePacked(type(LeanSphincsValidator).creationCode, abi.encode(ILeanSphincs(verifier)));
    }

    function _implementationInitCode() private pure returns (bytes memory) {
        return abi.encodePacked(type(PQSmartAccount).creationCode, abi.encode(IEntryPoint(ENTRYPOINT)));
    }

    function _factoryInitCode(address implementation) private pure returns (bytes memory) {
        return abi.encodePacked(type(PQSmartAccountFactory).creationCode, abi.encode(implementation));
    }

    function _create2Address(bytes memory initCode) private pure returns (address) {
        return address(
            uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), CREATE2_DEPLOYER, SALT, keccak256(initCode)))))
        );
    }

    function _deployOne(bytes memory initCode, string memory name) private returns (address predicted) {
        predicted = _create2Address(initCode);
        if (predicted.code.length > 0) return predicted;
        (bool ok,) = CREATE2_DEPLOYER.call(abi.encodePacked(SALT, initCode));
        require(ok && predicted.code.length > 0, string.concat(name, " deploy failed"));
    }
}
