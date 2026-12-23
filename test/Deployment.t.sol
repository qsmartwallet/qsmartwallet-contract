// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";

import {Create2Deployment} from "../script/Create2Deployment.sol";
import {DeploymentsJson} from "../script/DeploymentsJson.sol";
import {PQSmartAccount} from "../src/PQSmartAccount.sol";
import {PQSmartAccountFactory} from "../src/PQSmartAccountFactory.sol";
import {ECDSAValidator} from "../src/validators/ECDSAValidator.sol";
import {HybridValidator} from "../src/validators/HybridValidator.sol";

///   forge test --mc DeploymentTest -vv
contract DeploymentTest is Test, Create2Deployment, DeploymentsJson {
    /// The standard CREATE2 deployer's runtime code
    bytes internal constant CREATE2_DEPLOYER_CODE =
        hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";

    function setUp() public {
        if (CREATE2_DEPLOYER.code.length == 0) vm.etch(CREATE2_DEPLOYER, CREATE2_DEPLOYER_CODE);
        // the canonical EntryPoint v0.8, vendored from Sepolia (see PrototypeBase)
        vm.etch(ENTRYPOINT, vm.parseBytes(vm.trim(vm.readFile("test/fixtures/entrypoint-v0.8.hex"))));
    }

    function test_predictedAddressesMatchLatestDeploymentEntry() public view {
        Addresses memory p = _predict();
        Entry memory e = _latestEntry();
        assertEq(e.entryPoint, ENTRYPOINT, "entryPoint");
        assertEq(p.leanSphincsVerifier, e.leanSphincsVerifier, "leanSphincsVerifier");
        assertEq(p.ecdsaValidator, e.ecdsaValidator, "ecdsaValidator");
        assertEq(p.leanSphincsValidator, e.leanSphincsValidator, "leanSphincsValidator");
        assertEq(p.hybridValidator, e.hybridValidator, "hybridValidator");
        assertEq(p.implementation, e.implementation, "implementation");
        assertEq(p.factory, e.factory, "factory");
    }

    function test_deployPutsEveryContractAtItsPredictedAddress() public {
        Addresses memory d = _deploy();
        Addresses memory p = _predict();
        assertEq(abi.encode(d), abi.encode(p));
        assertGt(p.leanSphincsVerifier.code.length, 0);
        assertGt(p.ecdsaValidator.code.length, 0);
        assertGt(p.leanSphincsValidator.code.length, 0);
        assertGt(p.hybridValidator.code.length, 0);
        assertGt(p.implementation.code.length, 0);
        assertGt(p.factory.code.length, 0);
        assertEq(address(PQSmartAccountFactory(p.factory).implementation()), p.implementation);
        assertEq(address(PQSmartAccount(payable(p.implementation)).entryPoint()), ENTRYPOINT);
    }

    function test_secondDeployChangesNothing() public {
        Addresses memory first = _deploy();
        Addresses memory second = _deploy();
        assertEq(abi.encode(first), abi.encode(second));
    }

    function test_partialDeploymentCompletes() public {
        Addresses memory p = _predict();
        // a run that stopped after two of the validators: deploy them by hand through the deployer
        (bool ok,) = CREATE2_DEPLOYER.call(abi.encodePacked(SALT, type(ECDSAValidator).creationCode));
        assertTrue(ok);
        (ok,) = CREATE2_DEPLOYER.call(abi.encodePacked(SALT, type(HybridValidator).creationCode));
        assertTrue(ok);
        assertGt(p.hybridValidator.code.length, 0, "precondition: deployed by hand");
        Addresses memory d = _deploy();
        assertEq(abi.encode(d), abi.encode(p));
        assertGt(p.factory.code.length, 0);
    }

    function test_revertsWithoutCreate2Deployer() public {
        vm.etch(CREATE2_DEPLOYER, "");
        vm.expectRevert(bytes("no CREATE2 deployer"));
        this.deployExternal();
    }

    function test_revertsWithoutEntryPoint() public {
        vm.etch(ENTRYPOINT, "");
        vm.expectRevert(bytes("no EntryPoint v0.8"));
        this.deployExternal();
    }

    function deployExternal() external returns (Addresses memory) {
        return _deploy();
    }
}
