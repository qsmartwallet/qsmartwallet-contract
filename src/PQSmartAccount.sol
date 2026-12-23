// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {BaseAccount} from "account-abstraction/core/BaseAccount.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {SIG_VALIDATION_FAILED, SIG_VALIDATION_SUCCESS} from "account-abstraction/core/Helpers.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {ERC721Holder} from "@openzeppelin/contracts/token/ERC721/utils/ERC721Holder.sol";
import {ERC1155Holder} from "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";
import {IValidator} from "./IValidator.sol";

/// @title PQSmartAccount: minimal, upgradeable ERC-4337 account with one swappable validator
/// @notice Prototype. Not audited.
///   - Deployed per user as an ERC-1967 proxy. UUPS upgrades are authorized only by the account itself.
///   - One validator slot. The key is stored in the account (ERC-7201 namespace) and passed to the stateless
///     validator on each call.
///   - Privileged paths (setValidator, upgradeToAndCall, execute) are callable only by the EntryPoint (after
///     validateUserOp) or by the account itself. There is no admin key.
///   - setValidator requires proof of possession: the NEW validator must accept a signature over the change,
///     so a wrong key fails the swap instead of bricking the account.
///   - Accepts ERC-721 and ERC-1155 tokens through plain receiver functions, and reports its interfaces (ERC-165).
///   - Intentionally absent: hooks, executors, fallback handlers, module registry.
contract PQSmartAccount is BaseAccount, UUPSUpgradeable, Initializable, IERC1271, ERC721Holder, ERC1155Holder {
    /// @custom:storage-location erc7201:pqwallet.account
    struct AccountStorage {
        IValidator validator;
        bytes key;
    }

    // keccak256(abi.encode(uint256(keccak256("pqwallet.account")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant STORAGE_SLOT = 0x5676feb2f893e171d8be48d1e7c7fd627349fadf9e6b450d5d782605ae50de00;

    bytes32 private constant VALIDATOR_CHANGE_TAG = keccak256("PQSmartAccount.ValidatorChange");
    bytes32 private constant ERC1271_TAG = keccak256("PQSmartAccount.ERC1271");

    IEntryPoint private immutable _entryPoint;

    event ValidatorChanged(IValidator indexed validator, bytes key);

    error OnlyEntryPointOrSelf(address caller);
    error InvalidValidator();
    error InvalidValidatorProof();

    /// @dev The EntryPoint is an immutable of the IMPLEMENTATION: moving to a new EntryPoint is an upgrade.
    constructor(IEntryPoint entryPoint_) {
        _entryPoint = entryPoint_;
        _disableInitializers();
    }

    /// @notice Called once, by the proxy constructor (atomic with deployment).
    function initialize(IValidator validator_, bytes calldata key_) external initializer {
        _setValidator(validator_, key_);
    }

    receive() external payable {}

    /// @notice ERC-165: IERC165 and IERC1155Receiver (from ERC1155Holder), IERC721Receiver, IERC1271.
    function supportsInterface(bytes4 id) public view override returns (bool) {
        return
            id == type(IERC721Receiver).interfaceId || id == type(IERC1271).interfaceId || super.supportsInterface(id);
    }

    // ------------------------------------------------------------------ views

    function entryPoint() public view override returns (IEntryPoint) {
        return _entryPoint;
    }

    function validator() external view returns (IValidator, bytes memory) {
        AccountStorage storage $ = _storage();
        return ($.validator, $.key);
    }

    /// @notice The digest the new validator must sign in `setValidator`.
    function validatorChangeHash(IValidator newValidator, bytes calldata newKey) public view returns (bytes32) {
        return
            keccak256(abi.encode(VALIDATOR_CHANGE_TAG, address(this), block.chainid, newValidator, keccak256(newKey)));
    }

    /// @notice ERC-1271 messages are signed as this account-bound digest, so a signature for one account
    ///         (or chain) is not valid for another account that shares the same key.
    function replaySafeHash(bytes32 hash) public view returns (bytes32) {
        return keccak256(abi.encode(ERC1271_TAG, address(this), block.chainid, hash));
    }

    // ------------------------------------------------------------------ privileged (EntryPoint or self)

    /// @notice Swap the validator and/or key. `proof` is a signature over `validatorChangeHash` that the NEW
    ///         validator accepts under `newKey` (proof of possession).
    function setValidator(IValidator newValidator, bytes calldata newKey, bytes calldata proof) external {
        _requireForExecute();
        // checked before the proof: an external call to an address without code reverts in the caller
        if (address(newValidator).code.length == 0) revert InvalidValidator();
        if (!_check(newValidator, newKey, validatorChangeHash(newValidator, newKey), proof)) {
            revert InvalidValidatorProof();
        }
        _setValidator(newValidator, newKey);
    }

    function _authorizeUpgrade(address) internal view override {
        _requireForExecute();
    }

    function _requireForExecute() internal view override {
        if (msg.sender != address(_entryPoint) && msg.sender != address(this)) revert OnlyEntryPointOrSelf(msg.sender);
    }

    // ------------------------------------------------------------------ signatures

    function _validateSignature(PackedUserOperation calldata userOp, bytes32 userOpHash)
        internal
        view
        override
        returns (uint256)
    {
        return _isValid(userOpHash, userOp.signature) ? SIG_VALIDATION_SUCCESS : SIG_VALIDATION_FAILED;
    }

    function isValidSignature(bytes32 hash, bytes calldata signature) external view returns (bytes4) {
        return _isValid(replaySafeHash(hash), signature) ? IERC1271.isValidSignature.selector : bytes4(0xffffffff);
    }

    function _isValid(bytes32 hash, bytes calldata sig) internal view returns (bool) {
        AccountStorage storage $ = _storage();
        return _check($.validator, $.key, hash, sig);
    }

    function _check(IValidator v, bytes memory key, bytes32 hash, bytes calldata sig) internal view returns (bool) {
        try v.isValid(key, hash, sig) returns (bool ok) {
            return ok;
        } catch {
            return false;
        }
    }

    // ------------------------------------------------------------------ storage

    function _setValidator(IValidator v, bytes calldata key) internal {
        if (address(v).code.length == 0) revert InvalidValidator();
        AccountStorage storage $ = _storage();
        $.validator = v;
        $.key = key;
        emit ValidatorChanged(v, key);
    }

    function _storage() private pure returns (AccountStorage storage $) {
        assembly ("memory-safe") {
            $.slot := STORAGE_SLOT
        }
    }
}
