// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {PQSmartAccount} from "./PQSmartAccount.sol";
import {IValidator} from "./IValidator.sol";

/// @title CREATE2 factory for PQSmartAccount proxies (usable as ERC-4337 initCode)
/// @notice The address commits to (implementation, validator, key, salt). The proxy is initialized in its
///         constructor, so nobody can front-run `initialize`.
contract PQSmartAccountFactory {
    PQSmartAccount public immutable implementation;

    constructor(PQSmartAccount implementation_) {
        implementation = implementation_;
    }

    function createAccount(IValidator validator, bytes calldata key, uint256 salt) external returns (PQSmartAccount) {
        address addr = getAddress(validator, key, salt);
        if (addr.code.length != 0) return PQSmartAccount(payable(addr));
        return PQSmartAccount(
            payable(new ERC1967Proxy{salt: bytes32(salt)}(address(implementation), _initData(validator, key)))
        );
    }

    function getAddress(IValidator validator, bytes calldata key, uint256 salt) public view returns (address) {
        bytes memory initCode = abi.encodePacked(
            type(ERC1967Proxy).creationCode, abi.encode(address(implementation), _initData(validator, key))
        );
        return Create2.computeAddress(bytes32(salt), keccak256(initCode));
    }

    function _initData(IValidator validator, bytes calldata key) private pure returns (bytes memory) {
        return abi.encodeCall(PQSmartAccount.initialize, (validator, key));
    }
}
