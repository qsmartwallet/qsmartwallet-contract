// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {ILeanSphincs} from "lean-sphincs/ILeanSphincs.sol";
import {LeanSphincs} from "lean-sphincs/LeanSphincs.sol";
import {ECDSAValidator} from "../src/validators/ECDSAValidator.sol";
import {HybridValidator} from "../src/validators/HybridValidator.sol";
import {IValidator} from "../src/IValidator.sol";
import {LeanSphincsValidator} from "../src/validators/LeanSphincsValidator.sol";

/// The leanSPHINCS validator against upstream's verifier (lib/lean-sphincs, the bytes it ships), with a signature from
/// upstream's Python reference signer (test/fixtures/leansphincs-validator.json, from make_validator_fixture.py).
contract LeanSphincsValidatorTest is Test {
    ILeanSphincs verifier;
    LeanSphincsValidator validator;
    bytes pk;
    bytes32 hash;
    bytes sig;

    function setUp() public {
        bytes memory initcode = vm.parseBytes(vm.readFile("lib/lean-sphincs/evm/bytecode/leansphincs_initcode.hex"));
        address a;
        assembly {
            a := create(0, add(initcode, 32), mload(initcode))
        }
        verifier = ILeanSphincs(a);
        validator = new LeanSphincsValidator(verifier);
        string memory json = vm.readFile("test/fixtures/leansphincs-validator.json");
        pk = vm.parseJsonBytes(json, ".pk");
        hash = vm.parseJsonBytes32(json, ".hash");
        sig = vm.parseJsonBytes(json, ".sig");
    }

    function _flip(bytes memory b, uint256 i) internal pure returns (bytes memory c) {
        c = bytes.concat(b);
        c[i] = c[i] ^ 0x10;
    }

    function _sized(uint256 n) internal view returns (bytes memory c) {
        c = new bytes(n);
        for (uint256 i; i < n && i < pk.length; i++) {
            c[i] = pk[i];
        }
    }

    function test_acceptsTheReferenceSignature() public view {
        assertEq(pk.length, 40);
        assertEq(sig.length, 6772);
        assertTrue(validator.isValid(pk, hash, sig));
    }

    function test_rejectsAnotherHash() public view {
        assertFalse(validator.isValid(pk, keccak256("another"), sig));
    }

    function test_rejectsAFlippedSignatureByte() public view {
        assertFalse(validator.isValid(pk, hash, _flip(sig, 100)));
    }

    function test_rejectsAnotherKey() public view {
        assertFalse(validator.isValid(_flip(pk, 30), hash, sig));
    }

    function test_rejectsKeysThatAreNot40Bytes() public view {
        assertFalse(validator.isValid(_sized(39), hash, sig));
        assertFalse(validator.isValid(_sized(41), hash, sig));
        assertFalse(validator.isValid(abi.encode(address(verifier), bytes32(0), bytes32(0)), hash, sig));
    }

    function test_wrongLengthSignatureIsFalseNotRevert() public view {
        bytes memory short = new bytes(6771);
        for (uint256 i; i < short.length; i++) {
            short[i] = sig[i];
        }
        assertFalse(validator.isValid(pk, hash, short));
        assertFalse(validator.isValid(pk, hash, ""));
    }

    function test_constructorRefusesAnotherVerifier() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                LeanSphincs.InvalidVerifierCodehash.selector, address(0xbeef), bytes32(0), LeanSphincs.RUNTIME_CODEHASH
            )
        );
        new LeanSphincsValidator(ILeanSphincs(address(0xbeef)));
    }

    function test_verifyGas() public {
        (bytes memory k, bytes memory s) = (pk, sig); // out of storage first: only the call is measured
        uint256 g = gasleft();
        bool ok = validator.isValid(k, hash, s);
        uint256 used = g - gasleft();
        assertTrue(ok);
        emit log_named_uint("LeanSphincsValidator.isValid gas", used);
        assertLt(used, 150_000);
    }

    // ---------------------------------------------------------------- hybrid: ECDSA + leanSPHINCS

    function _hybrid() internal returns (HybridValidator h, bytes memory key, bytes memory hybridSig) {
        (address signer, uint256 secret) = makeAddrAndKey("owner");
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(secret, hash);
        ECDSAValidator ecdsa = new ECDSAValidator();
        h = new HybridValidator();
        key = abi.encode(IValidator(address(ecdsa)), abi.encode(signer), IValidator(address(validator)), pk);
        hybridSig = abi.encode(abi.encodePacked(r, s, v), sig);
    }

    function test_hybridAcceptsCanonical() public {
        (HybridValidator h, bytes memory key, bytes memory s) = _hybrid();
        assertTrue(h.isValid(key, hash, s));
    }

    function test_hybridRejectsDirtyPadding() public {
        (HybridValidator h, bytes memory key, bytes memory s) = _hybrid();
        s[s.length - 1] = 0x01; // the last padding byte of the leanSPHINCS signature (6,772 is not a multiple of 32)
        assertFalse(h.isValid(key, hash, s));
    }

    function test_hybridRejectsTrailingBytes() public {
        (HybridValidator h, bytes memory key, bytes memory s) = _hybrid();
        assertFalse(h.isValid(key, hash, bytes.concat(s, new bytes(32))));
    }
}
