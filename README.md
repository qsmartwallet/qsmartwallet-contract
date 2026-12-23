# pq-wallet contracts: minimal upgradeable post-quantum smart account

An upgradeable ERC-4337 smart account with hybrid ECDSA + leanSPHINCS signing: keep the address, swap the parts.
**Not audited. Not for real funds.** The browser-extension wallet that uses it lives in its own repository, with
this one as its `contracts/` submodule. MIT licensed (see `LICENSE`).

| Folder | What's in it |
|---|---|
| `src/`, `test/`, `script/` | the account, its factory and validators; Forge tests; deploy scripts |
| `deployments/` | `deployments.json`, every deployment ever made; the wallet reads it |
| `lib/` | pinned dependencies: account-abstraction v0.8, OpenZeppelin 5.1, forge-std, leanSPHINCS |

```bash
git submodule update --init --recursive
forge test -vv                               # everything (~2 s after the first build)
forge test --mc PQSmartAccountTest           # behaviour
```

Compiler settings (solc 0.8.30, via-IR, runs 1e6, osaka), the remappings in `foundry.toml` (listed in full, with
auto-detection off) and the pinned `lib/` versions stay fixed: the contracts' CREATE2 addresses depend on the
bytecode, and solc's metadata embeds all three. It also embeds each source's path relative to the project root, so
this repository's root stays the Foundry root: build from here (or from inside the wallet's `contracts/`), never
from a parent folder with remappings into this one.

## What's in it

| File | What it is |
|---|---|
| `src/PQSmartAccount.sol` | The account: `BaseAccount` (EntryPoint v0.8) + OpenZeppelin `UUPSUpgradeable` + `Initializable`. One validator slot, ERC-7201 storage, ERC-1271. ~150 lines. |
| `src/PQSmartAccountFactory.sol` | CREATE2 factory deploying `ERC1967Proxy`s, usable as userOp `initCode`. The address commits to implementation, validator, key and salt. |
| `src/IValidator.sol` | `isValid(bytes key, bytes32 hash, bytes sig) view returns (bool)`. Validators are stateless. |
| `src/validators/ECDSAValidator.sol` | secp256k1. key = `abi.encode(address)`. |
| `src/validators/HybridValidator.sol` | Two validators that must both accept: ECDSA + leanSPHINCS. |
| `src/validators/LeanSphincsValidator.sol` | leanSPHINCS over the pinned upstream verifier (`lib/lean-sphincs`). key = `abi.encode(verifier, P, root)`. |

What it deliberately does not have: hooks, executors, fallback handlers, a module registry, an admin key.

## Rules the code enforces

- **Who can do what.** `setValidator`, `upgradeToAndCall`, `execute` and `executeBatch` are callable only by the EntryPoint (after `validateUserOp`) or by the account itself. There is no other path.
- **Proof of possession.** `setValidator(newValidator, newKey, proof)` reverts unless the *new* validator accepts `proof` as a signature over `validatorChangeHash(newValidator, newKey)`. That hash is bound to the account and the chain. A wrong key fails the swap instead of bricking the account.
- **Upgrades keep everything.** The address, balance, validator and key survive an upgrade. The EntryPoint is an immutable of the *implementation*, so moving to a new EntryPoint is itself an upgrade.
- **ERC-1271 is account-bound.** Messages are signed as `replaySafeHash(hash)` (account + chain + hash), so a signature for one account is not valid for another account that shares the key.
- **Ready for EIP-8141 later.** Validators are stateless and the key lives in the account's storage, so validation reads no other contract's storage. Validators never know which hash they are checking, so an 8141 signature hash can go through the same validator once an 8141 entry point is added by upgrade.

## Tests

Every userOp test runs on the canonical EntryPoint v0.8, the one the contracts use in production: its runtime code
is vendored from Sepolia (`test/fixtures/entrypoint-v0.8.hex`, checked by `test/EntryPointV08.t.sol`) and placed at
its real address, on Sepolia's chain id. The account itself compiles against the v0.8 sources in `lib/`; the vendored
code is the exact deployment, compiler settings included.

`test/LeanSphincsValidator.t.sol` checks the leanSPHINCS validator against the upstream verifier (`lib/lean-sphincs`)
with a signature from upstream's Python reference signer (`test/fixtures/make_validator_fixture.py`), and
`test/TokenReceiver.t.sol` checks that the account accepts ERC-721 and ERC-1155 tokens and answers ERC-165
correctly. The account itself is `test/PQSmartAccount.t.sol` (14 tests):

- Counterfactual deployment through `initCode`. The implementation and the proxy cannot be (re)initialized.
- A userOp with the current key passes. A wrong key fails with `AA24`.
- Key rotation through `execute` to self: the old key stops working and the new key works.
- `setValidator` rejects: a proof from the wrong key, a proof made for another account, a validator address without code.
- **ECDSA → hybrid (two keys) → the second key only, at the same address.** The first key alone is rejected once the hybrid validator is installed, and again once it's dropped.
- Upgrade to a V2 implementation through a userOp: new code, same address, validator, key and balance; the next userOp still validates. An upgrade to a non-UUPS contract is rejected.
- Anyone other than the EntryPoint or the account is rejected on every privileged path.
- ERC-1271, including replay across accounts.

`test/AccountUpdate.t.sol` covers the wallet's "update your account" step: one userOp that upgrades the
implementation and changes the key, on a deployed account and on one that has only received funds; a failed update
changes nothing.

## Deploying the contracts

The six production contracts (leanSPHINCS verifier, ECDSA, leanSPHINCS and hybrid validators, the account
implementation and the factory) go through the standard CREATE2 deployer
(`0x4e59b44847b379578588920cA78FbF26c0B4956C`) with one salt, against EntryPoint v0.8
(`0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108`). They land at the same addresses on every chain that has both, so
anyone can deploy them to a new chain and get the addresses the wallet already knows.

```bash
./script/deploy-sepolia.sh               # dry run against Sepolia: addresses and estimated cost
./script/deploy-sepolia.sh --broadcast   # send
```

Both read a gitignored `.env.sepolia` next to `foundry.toml`, with `VITE_SEPOLIA_RPC_URL` (a Sepolia RPC) and
`DEPLOYER_PRIVATE_KEY` (a key holding Sepolia ETH).

`deployments/deployments.json` lists every deployment ever made, newest last, and the wallet reads it. It is
append-only: changing a deployed contract's source, the compiler settings, the remappings or a pinned library changes
its address, and `test/Deployment.t.sol` fails until a new entry is **appended** (`forge script Deploy --sig
"print()"` prints it). Old entries stay, because accounts made from them are updated in place. `beta-2` is live on
Sepolia.
