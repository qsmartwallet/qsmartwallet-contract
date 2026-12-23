// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IValidator} from "../IValidator.sol";

/// @title Hybrid validator: both signatures must be valid (ECDSA + leanSPHINCS in the wallet)
/// @notice key = abi.encode(IValidator a, bytes keyA, IValidator b, bytes keyB)
///         sig = abi.encode(bytes sigA, bytes sigB)
///         Turning ECDSA off later ("PQ-only") is a setValidator call to the PQ validator alone.
contract HybridValidator is IValidator {
    function isValid(bytes calldata key, bytes32 hash, bytes calldata sig) external view returns (bool) {
        (IValidator a, bytes memory keyA, IValidator b, bytes memory keyB) =
            abi.decode(key, (IValidator, bytes, IValidator, bytes));
        (bytes memory sigA, bytes memory sigB) = abi.decode(sig, (bytes, bytes));
        // a malformed key or sig reverts in abi.decode; the account treats a revert as "invalid"
        // abi.decode ignores padding, trailing bytes and where the offsets point: only the canonical encoding counts,
        // so one pair of signatures has exactly one valid `sig`
        if (keccak256(sig) != keccak256(abi.encode(sigA, sigB))) return false;
        return _ok(a, keyA, hash, sigA) && _ok(b, keyB, hash, sigB);
    }

    function _ok(IValidator v, bytes memory key, bytes32 hash, bytes memory sig) private view returns (bool) {
        try v.isValid(key, hash, sig) returns (bool ok) {
            return ok;
        } catch {
            return false;
        }
    }
}
