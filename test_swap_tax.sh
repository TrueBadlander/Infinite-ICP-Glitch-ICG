#!/bin/bash

# Swap Tax Test Script
# Tests ICG/tICP swaps via pool and tracks tax collection

set -e

# Disable color output (leave TERM unchanged to avoid dfx panic)
export NO_COLOR=1
export DFX_DISABLE_COLOR=1

# Canister IDs
TOKEN_CANISTER="ueasw-kyaaa-aaaap-qqgka-cai"
TICP_CANISTER="v3ibb-jaaaa-aaaap-qqgoq-cai"
INDEXER_CANISTER="udbuc-haaaa-aaaap-qqgkq-cai"
POOL_CANISTER="rm7cu-fiaaa-aaaar-qbyha-cai"

# Identities
ADMIN_IDENTITY="testID"
USER_IDENTITY="alice"

# Test identity principal (matches USER_IDENTITY)
TEST_IDENTITY="eiv3a-p7fkw-kbcoq-u7w7b-fnex2-eu56z-mehpb-wv5ba-hnws3-pvxx6-kqe"

# Helper to parse numeric output from dfx calls
parse_balance() {
  python3 <<'PY'
import re, sys
data = sys.stdin.read()
m = re.search(r'(\d[\d_]*)', data)
print(m.group(1).replace('_', '') if m else "0")
PY
}

# Indexer account (treasury)
INDEXER_ACCOUNT='(record { owner = principal "'$INDEXER_CANISTER'"; subaccount = null })'

# Test identity account
TEST_ACCOUNT='(record { owner = principal "'$TEST_IDENTITY'"; subaccount = null })'

echo "=== Swap Tax Test Script ==="
echo ""

# Switch to default identity for admin operations
echo "1. Switching to admin identity ($ADMIN_IDENTITY) for admin operations..."
dfx identity use "$ADMIN_IDENTITY" > /dev/null 2>&1

# Set treasury to indexer canister
echo "2. Setting treasury to indexer canister..."
dfx canister --network ic call $TOKEN_CANISTER admin_set_treasury "$INDEXER_ACCOUNT" 2>/dev/null | grep -v "thread\|panic\|note:" || true

# Register pool as DEX to enable tax collection
echo "2a. Registering pool as DEX..."
dfx canister --network ic call $TOKEN_CANISTER admin_add_dex "(principal \"$POOL_CANISTER\")" 2>/dev/null | grep -v "thread\|panic\|note:" || true

# Get baseline treasury balance
echo "3. Getting baseline balances..."
TREASURY_ICG_BEFORE=$(dfx canister --network ic call $TOKEN_CANISTER icrc1_balance_of "$INDEXER_ACCOUNT" 2>&1 | parse_balance || echo "0")
echo "   Treasury ICG before: $TREASURY_ICG_BEFORE"

# Mint tokens to test identity if needed
echo "4. Minting tokens to test identity..."
dfx canister --network ic call $TOKEN_CANISTER mint "(record { to = $TEST_ACCOUNT; amount = 500_000_000_000 : nat; memo = null; created_at_time = null })" 2>/dev/null | grep -v "thread\|panic\|note:" || true
dfx canister --network ic call $TICP_CANISTER mint "(record { to = $TEST_ACCOUNT; amount = 100_000_000 : nat; memo = null; created_at_time = null })" 2>/dev/null | grep -v "thread\|panic\|note:" || true

# Switch to test identity
echo "5. Switching to user identity ($USER_IDENTITY)..."
dfx identity use "$USER_IDENTITY" > /dev/null 2>&1

# Get baseline user balances
USER_ICG_BEFORE=$(dfx canister --network ic call $TOKEN_CANISTER icrc1_balance_of "$TEST_ACCOUNT" 2>&1 | parse_balance || echo "0")
USER_TICP_BEFORE=$(dfx canister --network ic call $TICP_CANISTER icrc1_balance_of "$TEST_ACCOUNT" 2>&1 | parse_balance || echo "0")
echo "   User ICG before: $USER_ICG_BEFORE"
echo "   User tICP before: $USER_TICP_BEFORE"

# Approve pool to spend tICP
echo "6. Approving pool to spend tICP..."
SWAP_AMOUNT="50_000_000"  # 0.5 tICP
POOL_ACCOUNT='(record { owner = principal "'$POOL_CANISTER'"; subaccount = null })'
TICP_FEE="10_000"
dfx canister --network ic call $TICP_CANISTER icrc2_approve "(record { spender = $POOL_ACCOUNT; amount = $SWAP_AMOUNT : nat; expires_at = null; expected_allowance = null; fee = null; memo = null; from_subaccount = null; created_at_time = null })" 2>/dev/null | grep -v "thread\|panic\|note:" || true
sleep 1

# Execute tICP -> ICG swap via pool directly
echo "7. Executing tICP -> ICG swap via pool canister..."
# For tICP -> ICG: zeroForOne = false (tICP is token1, ICG is token0)
ICG_FEE="10_000"
AMOUNT_OUT_MIN="0"
SWAP_RESULT1=$(dfx canister --network ic call $POOL_CANISTER depositFromAndSwap "(record { tokenInFee = $TICP_FEE : nat; amountIn = \"$SWAP_AMOUNT\"; zeroForOne = false; amountOutMinimum = \"$AMOUNT_OUT_MIN\"; tokenOutFee = $ICG_FEE : nat })" 2>/dev/null | grep -v "thread\|panic\|note:" || echo "error")
echo "   Swap result: $SWAP_RESULT1"

sleep 2

# Get balances after first swap
USER_ICG_AFTER1=$(dfx canister --network ic call $TOKEN_CANISTER icrc1_balance_of "$TEST_ACCOUNT" 2>&1 | parse_balance || echo "0")
USER_TICP_AFTER1=$(dfx canister --network ic call $TICP_CANISTER icrc1_balance_of "$TEST_ACCOUNT" 2>&1 | parse_balance || echo "0")
TREASURY_ICG_AFTER1=$(dfx canister --network ic call $TOKEN_CANISTER icrc1_balance_of "$INDEXER_ACCOUNT" 2>&1 | parse_balance || echo "0")

echo "   User ICG after swap 1: $USER_ICG_AFTER1"
echo "   User tICP after swap 1: $USER_TICP_AFTER1"
echo "   Treasury ICG after swap 1: $TREASURY_ICG_AFTER1"

# Calculate tax from first swap
TREASURY_DELTA1=$((TREASURY_ICG_AFTER1 - TREASURY_ICG_BEFORE))
echo "   Treasury ICG increase (tax): $TREASURY_DELTA1"

# Approve pool to spend ICG
echo "8. Approving pool to spend ICG..."
SWAP_AMOUNT2="100_000_000_000"  # 1000 ICG
dfx canister --network ic call $TOKEN_CANISTER icrc2_approve "(record { spender = $POOL_ACCOUNT; amount = $SWAP_AMOUNT2 : nat; expires_at = null; expected_allowance = null; fee = null; memo = null; from_subaccount = null; created_at_time = null })" 2>/dev/null | grep -v "thread\|panic\|note:" || true
sleep 1

# Execute reverse swap: ICG -> tICP via pool directly
echo "9. Executing ICG -> tICP swap via pool canister..."
# For ICG -> tICP: zeroForOne = true (ICG is token0, tICP is token1)
SWAP_RESULT2=$(dfx canister --network ic call $POOL_CANISTER depositFromAndSwap "(record { tokenInFee = $ICG_FEE : nat; amountIn = \"$SWAP_AMOUNT2\"; zeroForOne = true; amountOutMinimum = \"$AMOUNT_OUT_MIN\"; tokenOutFee = $TICP_FEE : nat })" 2>/dev/null | grep -v "thread\|panic\|note:" || echo "error")
echo "   Swap result: $SWAP_RESULT2"

sleep 2

# Get final balances
USER_ICG_AFTER2=$(dfx canister --network ic call $TOKEN_CANISTER icrc1_balance_of "$TEST_ACCOUNT" 2>&1 | parse_balance || echo "0")
USER_TICP_AFTER2=$(dfx canister --network ic call $TICP_CANISTER icrc1_balance_of "$TEST_ACCOUNT" 2>&1 | parse_balance || echo "0")
TREASURY_ICG_AFTER2=$(dfx canister --network ic call $TOKEN_CANISTER icrc1_balance_of "$INDEXER_ACCOUNT" 2>&1 | parse_balance || echo "0")

echo "   User ICG after swap 2: $USER_ICG_AFTER2"
echo "   User tICP after swap 2: $USER_TICP_AFTER2"
echo "   Treasury ICG after swap 2: $TREASURY_ICG_AFTER2"

# Calculate tax from second swap
TREASURY_DELTA2=$((TREASURY_ICG_AFTER2 - TREASURY_ICG_AFTER1))
echo "   Treasury ICG increase (tax): $TREASURY_DELTA2"

# Generate report
echo ""
echo "=== TAX TEST REPORT ==="
echo ""
echo "BASELINE BALANCES:"
echo "  User ICG:     $USER_ICG_BEFORE"
echo "  User tICP:    $USER_TICP_BEFORE"
echo "  Treasury ICG: $TREASURY_ICG_BEFORE"
echo ""
echo "AFTER SWAP 1 (tICP -> ICG):"
echo "  User ICG:     $USER_ICG_AFTER1"
echo "  User tICP:    $USER_TICP_AFTER1"
echo "  Treasury ICG: $TREASURY_ICG_AFTER1"
echo "  Tax Collected: $TREASURY_DELTA1"
echo ""
echo "AFTER SWAP 2 (ICG -> tICP):"
echo "  User ICG:     $USER_ICG_AFTER2"
echo "  User tICP:    $USER_TICP_AFTER2"
echo "  Treasury ICG: $TREASURY_ICG_AFTER2"
echo "  Tax Collected: $TREASURY_DELTA2"
echo ""
echo "TOTAL TAX COLLECTED: $((TREASURY_DELTA1 + TREASURY_DELTA2))"
echo ""
echo "=== END REPORT ==="

