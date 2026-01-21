#!/bin/bash
# Check treasury and DEX configuration

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/helpers/test_utils.sh
source "${ROOT_DIR}/tests/helpers/test_utils.sh"

require_mainnet_confirmation

log_step "Querying treasury configuration"
TREASURY_INFO=$(dfx canister --network "$NETWORK" call "$TOKEN_CANISTER_ID" get_treasury)
log_info "Treasury info: ${TREASURY_INFO}"
if [[ "$TREASURY_INFO" != *"$INDEXER_CANISTER_ID"* ]]; then
  fail "Treasury is not set to indexer canister"
fi
log_success "Treasury points to indexer canister"

log_step "Checking DEX registration"
DEX_STATUS=$(dfx canister --network "$NETWORK" call "$TOKEN_CANISTER_ID" is_registered_dex_public "(principal \"$POOL_CANISTER_ID\")")
log_info "DEX registered? ${DEX_STATUS}"
if [[ "$DEX_STATUS" != *"true"* ]]; then
  fail "Pool canister is not registered as DEX"
fi
log_success "Pool canister registered as DEX"

log_step "Fetching allowed canisters"
ALLOWED=$(dfx canister --network "$NETWORK" call "$TOKEN_CANISTER_ID" get_allowed_canisters)
log_info "Allowed canisters: ${ALLOWED}"
assert_not_empty "$ALLOWED" "allowed canisters response"

log_success "Tax configuration checks passed."

