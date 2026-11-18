#!/usr/bin/env bash
# Compare locally built Wasm hashes with the modules currently installed on IC.
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
image_name=icg-build-compare
indexer_id=velsb-oiaaa-aaaae-ahdwa-cai
token_id=vrmdm-paaaa-aaaae-ahdvq-cai

for tool_name in dfx docker awk sed; do
  if ! command -v "$tool_name" >/dev/null 2>&1; then
    printf 'Required command is missing: %s\n' "$tool_name" >&2
    exit 2
  fi
done

get_chain_hash() {
  local canister_id=$1
  local info_output module_hash
  if ! info_output=$(dfx canister --network ic info "$canister_id"); then
    printf 'Could not read the mainnet module hash for %s\n' "$canister_id" >&2
    return 1
  fi
  module_hash=$(printf '%s\n' "$info_output" | sed -nE 's/^[[:space:]]*Module hash:[[:space:]]*(0x)?([[:xdigit:]]{64}).*/\2/p' | head -n 1)
  if [[ ! $module_hash =~ ^[[:xdigit:]]{64}$ ]]; then
    printf 'No 64-digit module hash found for %s\n' "$canister_id" >&2
    return 1
  fi
  printf '%s\n' "${module_hash,,}"
}

printf 'Reading current mainnet module hashes...\n'
chain_indexer=$(get_chain_hash "$indexer_id")
chain_token=$(get_chain_hash "$token_id")

printf 'Building both canisters in Docker...\n'
docker build --platform linux/amd64 -f "$repo_dir/Dockerfile.reproducible" -t "$image_name" "$repo_dir"

# Indexer has gzip=true in dfx.json; compare both the raw and gzip artifact
# because the installed module hash depends on the exact submitted bytes.
# The token canister has no gzip setting and uses its raw Wasm artifact.
printf 'Hashing built artifacts...\n'
hash_output=$(docker run --rm --platform linux/amd64 --entrypoint /bin/bash "$image_name" -lc \
  'sha256sum /build/.dfx/ic/canisters/indexer/indexer.wasm /build/.dfx/ic/canisters/indexer/indexer.wasm.gz /build/.dfx/ic/canisters/icg_ledger/icg_ledger.wasm')

get_local_hash() {
  printf '%s\n' "$hash_output" | awk -v wanted="$1" '$2 == wanted { print tolower($1) }'
}

local_indexer_raw=$(get_local_hash /build/.dfx/ic/canisters/indexer/indexer.wasm)
local_indexer_gzip=$(get_local_hash /build/.dfx/ic/canisters/indexer/indexer.wasm.gz)
local_token=$(get_local_hash /build/.dfx/ic/canisters/icg_ledger/icg_ledger.wasm)

for module_hash in "$local_indexer_raw" "$local_indexer_gzip" "$local_token"; do
  if [[ ! $module_hash =~ ^[[:xdigit:]]{64}$ ]]; then
    printf 'The container did not produce all expected Wasm hashes.\n' >&2
    exit 2
  fi
done

compare_status=0
printf '\nIndexer (%s)\n' "$indexer_id"
printf '  mainnet: %s\n  local raw: %s\n  local gzip: %s\n' "$chain_indexer" "$local_indexer_raw" "$local_indexer_gzip"
if [[ $chain_indexer == "$local_indexer_raw" || $chain_indexer == "$local_indexer_gzip" ]]; then
  printf '  MATCH\n'
else
  printf '  MISMATCH\n'
  compare_status=1
fi

printf '\nToken (%s)\n' "$token_id"
printf '  mainnet: %s\n  local raw: %s\n' "$chain_token" "$local_token"
if [[ $chain_token == "$local_token" ]]; then
  printf '  MATCH\n'
else
  printf '  MISMATCH\n'
  compare_status=1
fi

exit "$compare_status"
