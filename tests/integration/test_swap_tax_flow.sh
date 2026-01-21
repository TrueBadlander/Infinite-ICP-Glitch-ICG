#!/bin/bash
# Integration test: verify 5% tax on tICP <-> ICG swaps

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/helpers/test_utils.sh
source "${ROOT_DIR}/tests/helpers/test_utils.sh"

require_mainnet_confirmation

timestamp_ns() {
  python3 - <<'PY'
import time, random
print(int(time.time() * 1_000_000_000) + random.randrange(1_000_000))
PY
}

log_step "Fetching principals"
ADMIN_PRINCIPAL=$(dfx identity --identity "$ADMIN_IDENTITY" get-principal)
USER_PRINCIPAL=$(dfx identity --identity "$USER_IDENTITY" get-principal)
log_info "Admin principal: ${ADMIN_PRINCIPAL}"
log_info "User principal : ${USER_PRINCIPAL}"

log_step "Configuring treasury and DEX (admin identity: ${ADMIN_IDENTITY})"
dfx identity use "$ADMIN_IDENTITY" >/dev/null
run_dfx "$ADMIN_IDENTITY" call "$TOKEN_CANISTER_ID" admin_set_treasury \
  "(record { owner = principal \"$INDEXER_CANISTER_ID\"; subaccount = null })" >/dev/null
run_dfx "$ADMIN_IDENTITY" call "$TOKEN_CANISTER_ID" admin_add_dex \
  "(principal \"$POOL_CANISTER_ID\")" >/dev/null
log_success "Treasury set and DEX registered"

SWAP_TICP_AMOUNT=50000000           # 0.5 tICP (in smallest units)
SWAP_ICG_AMOUNT=100000000000        # 1000 ICG (in smallest units)
FEE=10000
# Ledger charges the default fee on top of tokenInFee; allow a buffer of 2*FEE
SWAP_TICP_ALLOWANCE=$((SWAP_TICP_AMOUNT + FEE * 2))
SWAP_ICG_ALLOWANCE=$((SWAP_ICG_AMOUNT + FEE * 2))
TAX_PERCENT_TOLERANCE=$(echo "$TAX_RATE_PERCENT * $TAX_TOLERANCE" | bc -l)

log_step "Minting balances for user (${USER_IDENTITY})"
run_dfx "$ADMIN_IDENTITY" call "$TOKEN_CANISTER_ID" mint \
  "(record { to = record { owner = principal \"$USER_PRINCIPAL\"; subaccount = null }; amount = 500_000_000_000 : nat; memo = null; created_at_time = null })" >/dev/null
run_dfx "$ADMIN_IDENTITY" call "$TICP_CANISTER_ID" mint \
  "(record { to = record { owner = principal \"$USER_PRINCIPAL\"; subaccount = null }; amount = 100_000_000 : nat; memo = null; created_at_time = null })" >/dev/null
log_success "Mint complete"

log_step "Capturing baseline balances"
TREASURY_BAL_BEFORE=$(query_balance "$TOKEN_CANISTER_ID" "$INDEXER_CANISTER_ID")
USER_ICG_BEFORE=$(query_balance "$TOKEN_CANISTER_ID" "$USER_PRINCIPAL")
USER_TICP_BEFORE=$(query_balance "$TICP_CANISTER_ID" "$USER_PRINCIPAL")
log_info "Treasury ICG: ${TREASURY_BAL_BEFORE}"
log_info "User ICG    : ${USER_ICG_BEFORE}"
log_info "User tICP   : ${USER_TICP_BEFORE}"

dfx identity use "$USER_IDENTITY" >/dev/null

log_step "tICP -> ICG swap"

run_dfx "$USER_IDENTITY" call "$TICP_CANISTER_ID" icrc2_approve \
  "(record { spender = record { owner = principal \"$POOL_CANISTER_ID\"; subaccount = null }; amount = ${SWAP_TICP_ALLOWANCE} : nat; expires_at = null; expected_allowance = null; fee = null; memo = null; from_subaccount = null; created_at_time = opt $(timestamp_ns) : opt nat64 })" >/dev/null

SWAP1_RESULT=$(run_dfx "$USER_IDENTITY" call "$POOL_CANISTER_ID" depositFromAndSwap \
  "(record { tokenInFee = ${FEE} : nat; amountIn = \"${SWAP_TICP_AMOUNT}\"; zeroForOne = false; amountOutMinimum = \"0\"; tokenOutFee = ${FEE} : nat })")
log_info "Swap result: ${SWAP1_RESULT}"

sleep 1

TREASURY_BAL_AFTER_SWAP1=$(query_balance "$TOKEN_CANISTER_ID" "$INDEXER_CANISTER_ID")
USER_ICG_AFTER_SWAP1=$(query_balance "$TOKEN_CANISTER_ID" "$USER_PRINCIPAL")
USER_TICP_AFTER_SWAP1=$(query_balance "$TICP_CANISTER_ID" "$USER_PRINCIPAL")

log_info "Treasury ICG after swap1: ${TREASURY_BAL_AFTER_SWAP1}"
log_info "User ICG after swap1    : ${USER_ICG_AFTER_SWAP1}"
log_info "User tICP after swap1   : ${USER_TICP_AFTER_SWAP1}"

SWAP1_TREASURY_DELTA=$(calc_delta "$TREASURY_BAL_AFTER_SWAP1" "$TREASURY_BAL_BEFORE")
SWAP1_USER_ICG_GAIN=$(calc_delta "$USER_ICG_AFTER_SWAP1" "$USER_ICG_BEFORE")
SWAP1_GROSS=$((SWAP1_USER_ICG_GAIN + SWAP1_TREASURY_DELTA))
SWAP1_TAX_PERCENT="$(calc_percentage_delta "$SWAP1_TREASURY_DELTA" "$SWAP1_GROSS")"
log_info "Swap1 treasury delta: ${SWAP1_TREASURY_DELTA}"
log_info "Swap1 user ICG gain : ${SWAP1_USER_ICG_GAIN}"
log_info "Swap1 gross amount  : ${SWAP1_GROSS}"

assert_close "$SWAP1_TAX_PERCENT" "$TAX_RATE_PERCENT" "$TAX_PERCENT_TOLERANCE"

log_step "ICG -> tICP swap"

run_dfx "$USER_IDENTITY" call "$TOKEN_CANISTER_ID" icrc2_approve \
  "(record { spender = record { owner = principal \"$POOL_CANISTER_ID\"; subaccount = null }; amount = ${SWAP_ICG_ALLOWANCE} : nat; expires_at = null; expected_allowance = null; fee = null; memo = null; from_subaccount = null; created_at_time = opt $(timestamp_ns) : opt nat64 })" >/dev/null

SWAP2_RESULT=$(run_dfx "$USER_IDENTITY" call "$POOL_CANISTER_ID" depositFromAndSwap \
  "(record { tokenInFee = ${FEE} : nat; amountIn = \"${SWAP_ICG_AMOUNT}\"; zeroForOne = true; amountOutMinimum = \"0\"; tokenOutFee = ${FEE} : nat })")
log_info "Swap result: ${SWAP2_RESULT}"

sleep 1

TREASURY_BAL_AFTER_SWAP2=$(query_balance "$TOKEN_CANISTER_ID" "$INDEXER_CANISTER_ID")
USER_ICG_AFTER_SWAP2=$(query_balance "$TOKEN_CANISTER_ID" "$USER_PRINCIPAL")
USER_TICP_AFTER_SWAP2=$(query_balance "$TICP_CANISTER_ID" "$USER_PRINCIPAL")

log_info "Treasury ICG after swap2: ${TREASURY_BAL_AFTER_SWAP2}"
log_info "User ICG after swap2    : ${USER_ICG_AFTER_SWAP2}"
log_info "User tICP after swap2   : ${USER_TICP_AFTER_SWAP2}"

SWAP2_TREASURY_DELTA=$(calc_delta "$TREASURY_BAL_AFTER_SWAP2" "$TREASURY_BAL_AFTER_SWAP1")
SWAP2_USER_ICG_LOSS=$(python3 - <<'PY' "$USER_ICG_AFTER_SWAP1" "$USER_ICG_AFTER_SWAP2"
import sys
a=int(sys.argv[1]); b=int(sys.argv[2])
print(a-b)
PY
)
SWAP2_TAX_PERCENT="$(calc_percentage_delta "$SWAP2_TREASURY_DELTA" "$SWAP2_USER_ICG_LOSS")"
log_info "Swap2 treasury delta: ${SWAP2_TREASURY_DELTA}"
log_info "Swap2 user ICG loss : ${SWAP2_USER_ICG_LOSS}"
log_info "Swap2 loss base     : ${SWAP2_USER_ICG_LOSS}"

assert_close "$SWAP2_TAX_PERCENT" "$TAX_RATE_PERCENT" "$TAX_PERCENT_TOLERANCE"

TOTAL_TAX=$(calc_delta "$TREASURY_BAL_AFTER_SWAP2" "$TREASURY_BAL_BEFORE")
log_success "Swap1 tax percent: ${SWAP1_TAX_PERCENT}%"
log_success "Swap2 tax percent: ${SWAP2_TAX_PERCENT}%"
log_success "Tax collected this run: swap1=${SWAP1_TREASURY_DELTA}, swap2=${SWAP2_TREASURY_DELTA}, total=${TOTAL_TAX}"

log_success "Swap tax flow test completed successfully."

