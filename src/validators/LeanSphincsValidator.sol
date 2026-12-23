// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ILeanSphincs} from "lean-sphincs/ILeanSphincs.sol";
import {LeanSphincs} from "lean-sphincs/LeanSphincs.sol";
import {IValidator} from "../IValidator.sol";

/// @title leanSPHINCS validator over upstream's verifier
/// @notice The verifier is ethereum/lean-sphincs's standalone one (lib/lean-sphincs/evm/bytecode, pinned at
///         d06a1ad: parameter set leanSPHINCS:160-v1), fixed at construction and checked by its codehash.
///         key = the 40-byte public key, P ‖ root
///         sig = the raw 6,772-byte signature
///         The signed message is 40 bytes: `hash` followed by eight zero bytes.
///         leanSPHINCS is under audit upstream and may still change.
contract LeanSphincsValidator is IValidator {
    ILeanSphincs public immutable verifier;

    constructor(ILeanSphincs verifier_) {
        verifier = LeanSphincs.requireValidVerifier(address(verifier_));
    }

    function isValid(bytes calldata key, bytes32 hash, bytes calldata sig) external view returns (bool) {
        if (key.length != LeanSphincs.PUBLIC_KEY_BYTES) return false;
        // the verifier returns false for a wrong length and reverts on malformed calldata: both are "invalid" here
        try verifier.verify(key, abi.encodePacked(hash, bytes8(0)), sig) returns (bool ok) {
            return ok;
        } catch {
            return false;
        }
    }
}
