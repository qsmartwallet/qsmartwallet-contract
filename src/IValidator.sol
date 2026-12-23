// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title Stateless signature validator
/// @notice A validator holds no state. The account keeps the key in its own storage and passes it in on
///         every call, so validation reads no storage outside the account. ERC-7562 (ERC-4337) and the
///         EIP-8141 public mempool both restrict that kind of storage access. The validator also never sees
///         where `hash` came from (a userOpHash, an ERC-1271 hash, a validator-change hash, later an EIP-8141
///         signature hash), so one validator serves all of them.
interface IValidator {
    /// @param key  the account's key material for this validator (validator-specific encoding)
    /// @param hash the 32-byte digest that was signed
    /// @param sig  the signature (validator-specific encoding)
    /// @return true if `sig` is a valid signature of `hash` under `key`. Should return false rather than revert.
    function isValid(bytes calldata key, bytes32 hash, bytes calldata sig) external view returns (bool);
}
