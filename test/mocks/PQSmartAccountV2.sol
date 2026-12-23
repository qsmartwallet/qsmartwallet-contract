// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PQSmartAccount} from "../../src/PQSmartAccount.sol";

/// @title Example next version of the account, for the upgrade tests (here and the wallet's chain tests)
/// @notice Same storage namespace as v1, one new function. Test-only: never deployed anywhere else.
contract PQSmartAccountV2 is PQSmartAccount {
    constructor(IEntryPoint ep) PQSmartAccount(ep) {}

    function version() external pure returns (uint256) {
        return 2;
    }
}
