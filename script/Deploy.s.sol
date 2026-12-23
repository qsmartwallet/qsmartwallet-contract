// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";

import {Create2Deployment} from "./Create2Deployment.sol";
import {DeploymentsJson} from "./DeploymentsJson.sol";

/// Deploys the production contracts at their fixed addresses (Create2Deployment.sol).
///
///   ./script/deploy-sepolia.sh               dry run against Sepolia
///   ./script/deploy-sepolia.sh --broadcast   sends the transactions
///   forge script Deploy --sig "print()"   the addresses for a new deployments.json entry
contract Deploy is Script, Create2Deployment, DeploymentsJson {
    function run() external {
        vm.startBroadcast();
        Addresses memory a = _deploy();
        vm.stopBroadcast();
        _log(a);

        Entry memory e = _latestEntry();
        require(
            e.entryPoint == ENTRYPOINT && e.leanSphincsVerifier == a.leanSphincsVerifier
                && e.ecdsaValidator == a.ecdsaValidator && e.leanSphincsValidator == a.leanSphincsValidator
                && e.hybridValidator == a.hybridValidator && e.implementation == a.implementation
                && e.factory == a.factory,
            "deployments.json is out of date: append a new entry"
        );
        console.log("matches deployments.json entry", e.id);
    }

    function print() external view {
        _log(_predict());
    }

    function _log(Addresses memory a) internal pure {
        console.log("\"entryPoint\": \"%s\",", ENTRYPOINT);
        console.log("\"leanSphincsVerifier\": \"%s\",", a.leanSphincsVerifier);
        console.log("\"ecdsaValidator\": \"%s\",", a.ecdsaValidator);
        console.log("\"leanSphincsValidator\": \"%s\",", a.leanSphincsValidator);
        console.log("\"hybridValidator\": \"%s\",", a.hybridValidator);
        console.log("\"implementation\": \"%s\",", a.implementation);
        console.log("\"factory\": \"%s\"", a.factory);
    }
}
