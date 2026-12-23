// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {CommonBase} from "forge-std/Base.sol";

/// Reads deployments/deployments.json (see Create2Deployment.sol for the rules it follows).
abstract contract DeploymentsJson is CommonBase {
    string internal constant DEPLOYMENTS_FILE = "deployments/deployments.json";

    /// One entry. Fields in alphabetical order: forge decodes JSON objects by sorted key.
    struct Entry {
        address ecdsaValidator;
        address entryPoint;
        address factory;
        address hybridValidator;
        string id;
        address implementation;
        address leanSphincsValidator;
        address leanSphincsVerifier;
    }

    function _latestEntry() internal view returns (Entry memory) {
        Entry[] memory all = abi.decode(vm.parseJson(vm.readFile(DEPLOYMENTS_FILE), ".deployments"), (Entry[]));
        require(all.length > 0, "deployments.json has no entries");
        return all[all.length - 1];
    }
}
