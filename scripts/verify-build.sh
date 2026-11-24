#!/usr/bin/env bash
# Compare canister Wasm hashes with the modules currently installed on IC mainnet.
# Builds in an isolated, standardized container to ensure consistent toolchain inputs.
#
# Flags:
#   --skip-build: Skip container image build and assume the image is already present
#                 (e.g., built and loaded by CI with Docker cache action).
#
# Exit codes:
#   0 = all hashes match
#   1 = hash mismatch (build succeeded, but hashes differ from mainnet)
#   2 = tool or environment error (Docker missing, build failure, network error)
set -euo pipefail

skip_build=false
for arg in "$@"; do
  case "$arg" in
    --skip-build)
      skip_build=true
      shift
      ;;
  esac
done

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
indexer_id=velsb-oiaaa-aaaae-ahdwa-cai
token_id=vrmdm-paaaa-aaaae-ahdvq-cai
image_name="icg-build-compare"

log_info()   { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
log_warn()   { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
log_error()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; }
log_step()   { printf '\033[1;36m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
log_success(){ printf '\033[1;32m[SUCCESS]\033[0m %s\n' "$*"; }

# ---------------------------------------------------------------------------
# Step 1: Check Docker environment
# ---------------------------------------------------------------------------
log_step "Step 1/4: Checking Docker environment..."
if ! command -v docker >/dev/null 2>&1; then
  log_error "Docker is required to verify builds in a standardized environment."
  exit 2
fi

docker_cmd=(docker)
if ! docker info >/dev/null 2>&1; then
  if sudo -n docker info >/dev/null 2>&1; then
    docker_cmd=(sudo docker)
  else
    log_error "Docker daemon is not running or current user cannot access it."
    exit 2
  fi
fi
log_success "Docker is ready."

# ---------------------------------------------------------------------------
# Step 2: Build or verify container image
# ---------------------------------------------------------------------------
if [[ "$skip_build" == "true" ]]; then
  log_step "Step 2/4: Verifying pre-built container image (skipped build)..."
  if ! "${docker_cmd[@]}" image inspect "$image_name" >/dev/null 2>&1; then
    log_error "Pre-built image '$image_name' not found. Cannot proceed with --skip-build."
    exit 2
  fi
  log_success "Pre-built container image '$image_name' is present."
else
  log_step "Step 2/4: Building canisters in isolated container..."
  "${docker_cmd[@]}" build --platform linux/amd64 \
    -f "$repo_dir/Dockerfile.reproducible" -t "$image_name" "$repo_dir" \
    || { log_error "Container build failed."; exit 2; }
  log_success "Container image '$image_name' ready."
fi

# ---------------------------------------------------------------------------
# Helper: parse a 64-hex module hash from dfx canister info output
# ---------------------------------------------------------------------------
parse_module_hash() {
  local info_output="$1" canister_id="$2" module_hash
  module_hash=$(printf '%s\n' "$info_output" \
    | sed -nE 's/^[[:space:]]*Module hash:[[:space:]]*(0x)?([[:xdigit:]]{64}).*/\2/p' \
    | head -n 1)
  if [[ ! ${module_hash:-} =~ ^[[:xdigit:]]{64}$ ]]; then
    log_error "No valid 64-hex module hash in output for $canister_id"
    return 1
  fi
  printf '%s\n' "$module_hash" | tr '[:upper:]' '[:lower:]'
}

# ---------------------------------------------------------------------------
# Step 3: Fetch mainnet module hashes from inside container
# ---------------------------------------------------------------------------
log_step "Step 3/4: Fetching mainnet module hashes from IC mainnet..."

indexer_info=$("${docker_cmd[@]}" run --rm --workdir /build \
  --entrypoint /bin/bash "$image_name" -c \
  "export DFX_WARNING=-mainnet_plaintext_identity; dfx canister --network ic info $indexer_id 2>&1") \
  || { log_error "Failed to query Indexer ($indexer_id) from container."; exit 2; }
chain_indexer=$(parse_module_hash "$indexer_info" "$indexer_id") || exit 2
log_info "Indexer ($indexer_id): $chain_indexer"

token_info=$("${docker_cmd[@]}" run --rm --workdir /build \
  --entrypoint /bin/bash "$image_name" -c \
  "export DFX_WARNING=-mainnet_plaintext_identity; dfx canister --network ic info $token_id 2>&1") \
  || { log_error "Failed to query Token ($token_id) from container."; exit 2; }
chain_token=$(parse_module_hash "$token_info" "$token_id") || exit 2
log_info "Token   ($token_id): $chain_token"

log_success "Mainnet module hashes retrieved."

# ---------------------------------------------------------------------------
# Step 4: Extract build hashes from container
# ---------------------------------------------------------------------------
log_step "Step 4/4: Extracting build checksums from container..."
hash_output=$("${docker_cmd[@]}" run --rm --platform linux/amd64 \
  --entrypoint /bin/bash "$image_name" -lc \
  'sha256sum /build/.dfx/ic/canisters/indexer/indexer.wasm /build/.dfx/ic/canisters/indexer/indexer.wasm.gz /build/.dfx/ic/canisters/icg_ledger/icg_ledger.wasm') \
  || { log_error "Failed to extract hashes from container."; exit 2; }

local_indexer_raw=$(printf  '%s\n' "$hash_output" | awk '$2 ~ /indexer\.wasm$/     { print tolower($1) }')
local_indexer_gzip=$(printf '%s\n' "$hash_output" | awk '$2 ~ /indexer\.wasm\.gz$/ { print tolower($1) }')
local_token=$(printf        '%s\n' "$hash_output" | awk '$2 ~ /icg_ledger\.wasm$/  { print tolower($1) }')

# Validate all three local hashes are 64-hex strings
hash_valid=true
for h_name in local_indexer_raw local_indexer_gzip local_token; do
  h_val="${!h_name}"
  if [[ ! ${h_val:-} =~ ^[[:xdigit:]]{64}$ ]]; then
    log_error "Invalid or missing hash for $h_name: '${h_val:-}'"
    hash_valid=false
  fi
done
if [[ "$hash_valid" != "true" ]]; then
  log_error "One or more Wasm artifacts are missing or corrupted. Build may have failed silently."
  exit 2
fi

log_success "Build hashes successfully computed and validated."

# ---------------------------------------------------------------------------
# Comparison & Summary
# ---------------------------------------------------------------------------
compare_status=0

indexer_match_hash=""
indexer_match_label=""
if [[ "$chain_indexer" == "$local_indexer_gzip" ]]; then
  indexer_match_hash="$local_indexer_gzip"
  indexer_match_label="gzip"
elif [[ "$chain_indexer" == "$local_indexer_raw" ]]; then
  indexer_match_hash="$local_indexer_raw"
  indexer_match_label="raw"
fi

printf '\n\033[1;35m======================== VERIFICATION SUMMARY ========================\033[0m\n'

printf '\n\033[1m1. Indexer Canister\033[0m (%s)\n' "$indexer_id"
printf '   Mainnet hash:    %s\n' "$chain_indexer"
printf '   Local (raw):     %s\n' "$local_indexer_raw"
printf '   Local (gzip):    %s\n' "$local_indexer_gzip"
if [[ -n "$indexer_match_hash" ]]; then
  printf '   Result:          \033[1;32m[MATCH]\033[0m (matched %s artifact)\n' "$indexer_match_label"
else
  printf '   Result:          \033[1;33m[MISMATCH]\033[0m\n'
  compare_status=1
fi

printf '\n\033[1m2. Token Canister\033[0m (%s)\n' "$token_id"
printf '   Mainnet hash:    %s\n' "$chain_token"
printf '   Local (raw):     %s\n' "$local_token"
if [[ "$chain_token" == "$local_token" ]]; then
  printf '   Result:          \033[1;32m[MATCH]\033[0m\n'
else
  printf '   Result:          \033[1;33m[MISMATCH]\033[0m\n'
  compare_status=1
fi

printf '\033[1;35m======================================================================\033[0m\n\n'

# ---------------------------------------------------------------------------
# GitHub Actions Step Summary
# ---------------------------------------------------------------------------
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  short_hash() { printf '%s…%s' "${1:0:10}" "${1: -6}"; }

  verified_badge='![Verified: SHA-256 matches mainnet](https://img.shields.io/badge/Verified-1a7f37?style=flat-square)'
  mismatch_badge='![Mismatch: SHA-256 differs from mainnet](https://img.shields.io/badge/Mismatch-9a6700?style=flat-square)'
  verified_count=0
  indexer_badge="$mismatch_badge"
  token_badge="$mismatch_badge"
  indexer_display_hash="$local_indexer_raw"
  indexer_artifact_note='Neither the raw nor gzip Wasm hash matches mainnet. The table shows the raw hash.'
  if [[ -n "$indexer_match_hash" ]]; then
    verified_count=$((verified_count + 1))
    indexer_badge="$verified_badge"
    indexer_display_hash="$indexer_match_hash"
    indexer_artifact_note="The $indexer_match_label Wasm artifact matches mainnet."
  fi
  if [[ "$chain_token" == "$local_token" ]]; then
    verified_count=$((verified_count + 1))
    token_badge="$verified_badge"
  fi
  summary_color=9a6700
  if [[ $compare_status -eq 0 ]]; then
    summary_color=1a7f37
  fi

  {
    echo "## Canister build verification"
    echo ""
    echo "![Canisters: $verified_count of 2 verified](https://img.shields.io/badge/canisters-${verified_count}%2F2_verified-${summary_color}?style=flat-square)"
    echo ""
    if [[ -n "${GITHUB_SHA:-}" && -n "${GITHUB_REPOSITORY:-}" ]]; then
      repo_url="${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY"
      printf '**Commit** [`%s`](%s/commit/%s) &nbsp; · &nbsp; ' "${GITHUB_SHA:0:7}" "$repo_url" "$GITHUB_SHA"
    fi
    echo '**Network** IC mainnet &nbsp; · &nbsp; **Build** Docker `linux/amd64`'
    echo ""
    echo "### Module comparison"
    echo ""
    echo "| Canister | Result | Mainnet hash | Build hash |"
    echo "| :--- | :--- | :--- | :--- |"
    printf '| **Indexer** | %s | `%s` | `%s` |\n' "$indexer_badge" "$(short_hash "$chain_indexer")" "$(short_hash "$indexer_display_hash")"
    printf '| **ICG token** | %s | `%s` | `%s` |\n' "$token_badge" "$(short_hash "$chain_token")" "$(short_hash "$local_token")"
    echo ""
    echo '<sub>Verified means the full SHA-256 hash matches mainnet. Hashes are shortened here for readability.</sub>'
    echo ""
    echo "### Verification details"
    echo ""
    echo '<details>'
    echo '<summary><strong>Indexer</strong> — full hashes and canister ID</summary>'
    echo ""
    printf '**Canister:** `%s`\n\n' "$indexer_id"
    echo "$indexer_artifact_note"
    echo ""
    echo '```text'
    printf 'Mainnet\n%s\n\nBuild · raw Wasm\n%s\n\nBuild · gzip Wasm\n%s\n' "$chain_indexer" "$local_indexer_raw" "$local_indexer_gzip"
    echo '```'
    echo ""
    echo '</details>'
    echo ""
    echo '<details>'
    echo '<summary><strong>ICG token</strong> — full hashes and canister ID</summary>'
    echo ""
    printf '**Canister:** `%s`\n\n' "$token_id"
    echo '```text'
    printf 'Mainnet\n%s\n\nBuild · raw Wasm\n%s\n' "$chain_token" "$local_token"
    echo '```'
    echo ""
    echo '</details>'

    if [[ -n "${GITHUB_SHA:-}" && -n "${GITHUB_REPOSITORY:-}" ]]; then
      echo ""
      echo '---'
      echo ""
      printf '[View source](%s/tree/%s) &nbsp; · &nbsp; [Verification guide](%s/blob/%s/docs/VERIFY_BUILD.md)\n' "$repo_url" "$GITHUB_SHA" "$repo_url" "$GITHUB_SHA"
    fi
  } >> "$GITHUB_STEP_SUMMARY"
fi

# ---------------------------------------------------------------------------
# Exit
# ---------------------------------------------------------------------------
if [[ $compare_status -ne 0 ]]; then
  log_warn "One or more canisters did not match. Possible causes: undeployed local changes, pending canister upgrade, or toolchain version differences."
  exit 1
fi

log_success "All canister hashes match mainnet."
exit 0
