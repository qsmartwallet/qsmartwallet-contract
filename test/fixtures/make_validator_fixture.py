"""A leanSPHINCS signature from the upstream Python reference (lib/lean-sphincs/evm/sphincs.py, pure Python: a few
minutes), for the Forge test of LeanSphincsValidator. The signed message is what the validator checks: the 32-byte
hash, then eight zero bytes.

    python3 test/fixtures/make_validator_fixture.py

Writes leansphincs-validator.json next to this file.
"""
import importlib.util
import json
import pathlib

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parents[1]
REF = REPO / "lib/lean-sphincs/evm/sphincs.py"

spec = importlib.util.spec_from_file_location("sphincs", REF)
sphincs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sphincs)


def main():
    seed = bytes(32)
    pk, sk = sphincs.keygen(seed, sphincs.STANDARD)
    h = sphincs.keccak256(b"LeanSphincsValidator test")
    m = h + bytes(8)
    sig = sphincs.sign(sk, m)
    if sig is None:
        raise SystemExit("reference signing failed")
    assert len(pk) == 40 and len(sig) == sphincs.SIG == 6772 and sphincs.verify(pk, m, sig)
    out = {
        "generatedBy": "python3 test/fixtures/make_validator_fixture.py (upstream evm/sphincs.py at the pinned commit)",
        "seed": "0x" + seed.hex(),
        "pk": "0x" + pk.hex(),
        "hash": "0x" + h.hex(),
        "sig": "0x" + sig.hex(),
    }
    (HERE / "leansphincs-validator.json").write_text(json.dumps(out, indent=1) + "\n")
    print("wrote leansphincs-validator.json")


if __name__ == "__main__":
    main()
