#!/bin/bash
# Validate that icrc1 transfers respect DEX tax configuration

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/helpers/test_utils.sh
source "${ROOT_DIR}/tests/helpers/test_utils.sh"

require_mainnet_confirmation

log_step "Ensuring pool canister remains registered as DEX"
DEX_STATUS=$(dfx canister --network "$NETWORK" call "$TOKEN_CANISTER_ID" is_registered_dex_public "(principal \"$POOL_CANISTER_ID\")")
if [[ "$DEX_STATUS" != *"true"* ]]; then
  fail "Pool canister is not registered as DEX; cannot test transfer tax."
fi
log_success "DEX registration confirmed."

log_step "Reminder: direct icrc1_transfer tests require a DEX-capable identity/canister."
log_info "Skipping live transfer check; swap integration test covers actual tax enforcement."

log_success "Transfer tax preconditions verified."

