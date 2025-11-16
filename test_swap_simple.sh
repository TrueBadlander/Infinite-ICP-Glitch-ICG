#!/bin/bash
# Simple swap tax test - runs commands one at a time

export NO_COLOR=1
export DFX_DISABLE_COLOR=1

TOKEN="ueasw-kyaaa-aaaap-qqgka-cai"
TICP="v3ibb-jaaaa-aaaap-qqgoq-cai"
INDEXER="udbuc-haaaa-aaaap-qqgkq-cai"
POOL="rm7cu-fiaaa-aaaar-qbyha-cai"
TEST_ID="utvbn-hhmsq-vxs5n-pg2kr-rhurv-jjeww-fiyhh-3exfb-tqjk7-lsk4b-3qe"

echo "Step 1: Set treasury"
dfx identity use default
dfx canister --network ic call $TOKEN admin_set_treasury "(record { owner = principal \"$INDEXER\"; subaccount = null })" 2>&1 | grep -E "(true|Ok|error)" || echo "Done"

echo "Step 2: Register pool as DEX"
dfx canister --network ic call $TOKEN admin_add_dex "(principal \"$POOL\")" 2>&1 | grep -E "(true|Ok|error)" || echo "Done"

echo "Step 3: Get baseline treasury balance"
TREASURY_BEFORE=$(dfx canister --network ic call $TOKEN icrc1_balance_of "(record { owner = principal \"$INDEXER\"; subaccount = null })" 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
echo "Treasury before: $TREASURY_BEFORE"

echo "Step 4: Mint tokens"
dfx canister --network ic call $TOKEN mint "(record { to = record { owner = principal \"$TEST_ID\"; subaccount = null }; amount = 500_000_000_000 : nat; memo = null; created_at_time = null })" 2>&1 | head -1
dfx canister --network ic call $TICP mint "(record { to = record { owner = principal \"$TEST_ID\"; subaccount = null }; amount = 100_000_000 : nat; memo = null; created_at_time = null })" 2>&1 | head -1

echo "Step 5: Switch to test identity"
dfx identity use testID

echo "Step 6: Get user balances"
USER_ICG_BEFORE=$(dfx canister --network ic call $TOKEN icrc1_balance_of "(record { owner = principal \"$TEST_ID\"; subaccount = null })" 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
USER_TICP_BEFORE=$(dfx canister --network ic call $TICP icrc1_balance_of "(record { owner = principal \"$TEST_ID\"; subaccount = null })" 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
echo "User ICG: $USER_ICG_BEFORE, tICP: $USER_TICP_BEFORE"

echo "Step 7: Approve and swap tICP->ICG"
dfx canister --network ic call $TICP icrc2_approve "(record { spender = record { owner = principal \"$POOL\"; subaccount = null }; amount = 50_000_000 : nat; expires_at = null; expected_allowance = null; fee = null; memo = null; from_subaccount = null; created_at_time = null })" 2>&1 | head -1
sleep 2
dfx canister --network ic call $POOL depositFromAndSwap "(record { tokenInFee = 10_000 : nat; amountIn = \"50000000\"; zeroForOne = false; amountOutMinimum = \"0\"; tokenOutFee = 10_000 : nat })" 2>&1 | head -3

echo "Step 8: Check balances after swap 1"
sleep 2
USER_ICG_AFTER1=$(dfx canister --network ic call $TOKEN icrc1_balance_of "(record { owner = principal \"$TEST_ID\"; subaccount = null })" 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
TREASURY_AFTER1=$(dfx canister --network ic call $TOKEN icrc1_balance_of "(record { owner = principal \"$INDEXER\"; subaccount = null })" 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
echo "User ICG after: $USER_ICG_AFTER1, Treasury: $TREASURY_AFTER1"

echo "Step 9: Approve and swap ICG->tICP"
dfx canister --network ic call $TOKEN icrc2_approve "(record { spender = record { owner = principal \"$POOL\"; subaccount = null }; amount = 100_000_000_000 : nat; expires_at = null; expected_allowance = null; fee = null; memo = null; from_subaccount = null; created_at_time = null })" 2>&1 | head -1
sleep 2
dfx canister --network ic call $POOL depositFromAndSwap "(record { tokenInFee = 10_000 : nat; amountIn = \"100000000000\"; zeroForOne = true; amountOutMinimum = \"0\"; tokenOutFee = 10_000 : nat })" 2>&1 | head -3

echo "Step 10: Final balances"
sleep 2
USER_ICG_FINAL=$(dfx canister --network ic call $TOKEN icrc1_balance_of "(record { owner = principal \"$TEST_ID\"; subaccount = null })" 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
TREASURY_FINAL=$(dfx canister --network ic call $TOKEN icrc1_balance_of "(record { owner = principal \"$INDEXER\"; subaccount = null })" 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")

echo ""
echo "=== REPORT ==="
echo "Treasury before: $TREASURY_BEFORE"
echo "Treasury after swap 1: $TREASURY_AFTER1"
echo "Treasury final: $TREASURY_FINAL"
echo "Tax collected: $((TREASURY_FINAL - TREASURY_BEFORE))"

