#!/usr/bin/env bash
# Deploys the production contracts to Sepolia at their fixed CREATE2 addresses (script/Create2Deployment.sol).
# Settings come from the gitignored .env.sepolia next to foundry.toml: VITE_SEPOLIA_RPC_URL and DEPLOYER_PRIVATE_KEY
# (a key holding Sepolia ETH).
#   ./script/deploy-sepolia.sh              dry run: simulates against Sepolia, prints the addresses and estimated cost
#   ./script/deploy-sepolia.sh --broadcast  sends the transactions
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="$ROOT/.env.sepolia"
ENTRYPOINT=0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108 # EntryPoint v0.8, same address on every chain
CREATE2_DEPLOYER=0x4e59b44847b379578588920cA78FbF26c0B4956C

[ -f "$ENV_FILE" ] || { echo "Missing $ENV_FILE: create it with VITE_SEPOLIA_RPC_URL= and DEPLOYER_PRIVATE_KEY=." >&2; exit 1; }
set -a; source "$ENV_FILE"; set +a
: "${VITE_SEPOLIA_RPC_URL:?set in .env.sepolia}" "${DEPLOYER_PRIVATE_KEY:?set in .env.sepolia}"

chain=$(cast chain-id --rpc-url "$VITE_SEPOLIA_RPC_URL")
[ "$chain" = 11155111 ] || { echo "VITE_SEPOLIA_RPC_URL is chain $chain, not Sepolia (11155111)." >&2; exit 1; }
[ "$(cast code "$ENTRYPOINT" --rpc-url "$VITE_SEPOLIA_RPC_URL")" != 0x ] || { echo "No EntryPoint v0.8 at $ENTRYPOINT." >&2; exit 1; }
[ "$(cast code "$CREATE2_DEPLOYER" --rpc-url "$VITE_SEPOLIA_RPC_URL")" != 0x ] || { echo "No CREATE2 deployer at $CREATE2_DEPLOYER." >&2; exit 1; }
deployer=$(cast wallet address --private-key "$DEPLOYER_PRIVATE_KEY")
echo "deployer $deployer, balance $(cast balance --ether "$deployer" --rpc-url "$VITE_SEPOLIA_RPC_URL") ETH"

cd "$ROOT"
# Sepolia runs Glamsterdam: EIP-8037 charges ~1,530 gas per byte of new state (deployed code included) where
# forge's simulation still charges 200, so its gas limits come out up to ~7.6x short. Pad 10x; unused gas is refunded.
forge script script/Deploy.s.sol --rpc-url "$VITE_SEPOLIA_RPC_URL" \
  --private-key "$DEPLOYER_PRIVATE_KEY" --slow --gas-estimate-multiplier 1000 "$@"
