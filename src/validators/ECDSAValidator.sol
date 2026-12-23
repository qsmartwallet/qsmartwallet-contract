// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {IValidator} from "../IValidator.sol";

/// @title secp256k1 validator
/// @notice key = abi.encode(address signer). sig = r || s || v (65 B) over the raw hash.
contract ECDSAValidator is IValidator {
    function isValid(bytes calldata key, bytes32 hash, bytes calldata sig) external pure returns (bool) {
        if (key.length != 32) return false;
        address signer = abi.decode(key, (address));
        (address rec, ECDSA.RecoverError err,) = ECDSA.tryRecover(hash, sig);
        return err == ECDSA.RecoverError.NoError && rec == signer && signer != address(0);
    }
}
