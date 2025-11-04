#!/bin/bash

# Test Script: Balance Sync & Swap
# Tests balance synchronization and ICG→ICP swapping functionality

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

TEST_NAME="Balance Sync & Swap Test"

# Initialize report
REPORT_CONTENT=$(init_report "$TEST_NAME")

# Load canister IDs
print_section "Loading Configuration"
TOKEN_CANISTER=$(get_canister_id "token")
INDEXER_CANISTER=$(get_canister_id "indexer")
POOL_CANISTER="${POOL_CANISTER:-$DEFAULT_POOL_CANISTER}"

if [ -z "$TOKEN_CANISTER" ] || [ -z "$INDEXER_CANISTER" ]; then
    echo "Error: Could not load canister IDs"
    exit 1
fi

echo "Token Canister: $TOKEN_CANISTER"
echo "Indexer Canister: $INDEXER_CANISTER"
echo "Pool Canister: $POOL_CANISTER"

REPORT_CONTENT+="CONFIGURATION\n"
REPORT_CONTENT+="- Token Canister: $TOKEN_CANISTER\n"
REPORT_CONTENT+="- Indexer Canister: $INDEXER_CANISTER\n"
REPORT_CONTENT+="- Pool Canister: $POOL_CANISTER\n\n"

# Capture initial state (before sync)
print_section "Initial State (Before Sync)"
INITIAL_ICG_RESULT=$(call_query "$TOKEN_CANISTER" "icrc1_balance_of" "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)
INITIAL_ICG=$(extract_balance "$INITIAL_ICG_RESULT")

INITIAL_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
INITIAL_ICP=$(extract_balance "$INITIAL_ICP_RESULT")

INITIAL_STATUS=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
INITIAL_LAST_INDEX=$(echo "$INITIAL_STATUS" | grep -oE 'lastIndex[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
INITIAL_ACCOUNTS=$(echo "$INITIAL_STATUS" | grep -oE 'accounts[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")

echo "Initial ICG Balance: $(format_balance $INITIAL_ICG) ICG"
echo "Initial ICP Balance: $(format_balance $INITIAL_ICP) ICP"
echo "Initial Last Index: $INITIAL_LAST_INDEX"
echo "Initial Account Count: $INITIAL_ACCOUNTS"

REPORT_CONTENT+="INITIAL STATE\n"
REPORT_CONTENT+="- Indexer ICG: $(format_balance $INITIAL_ICG) ICG\n"
REPORT_CONTENT+="- Indexer ICP: $(format_balance $INITIAL_ICP) ICP\n"
REPORT_CONTENT+="- Last Processed Index: $INITIAL_LAST_INDEX\n"
REPORT_CONTENT+="- Tracked Accounts: $INITIAL_ACCOUNTS\n\n"

# Execute balance sync
print_section "Executing Balance Sync"
echo "Calling admin_tick() to sync balances..."
SYNC_RESULT=$(call_update "$INDEXER_CANISTER" "admin_tick" 2>&1)

if echo "$SYNC_RESULT" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Balance sync failed" "$SYNC_RESULT"
    REPORT_CONTENT+="SYNC RESULT: Failed\n"
    REPORT_CONTENT+="Error: $SYNC_RESULT\n\n"
else
    test_pass "Balance sync executed"
    REPORT_CONTENT+="SYNC RESULT: Success\n\n"
    wait_for_completion 3
fi

# Capture after sync state
print_section "State After Sync"
AFTER_SYNC_ICG_RESULT=$(call_query "$TOKEN_CANISTER" "icrc1_balance_of" "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)
AFTER_SYNC_ICG=$(extract_balance "$AFTER_SYNC_ICG_RESULT")

AFTER_SYNC_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
AFTER_SYNC_ICP=$(extract_balance "$AFTER_SYNC_ICP_RESULT")

AFTER_SYNC_STATUS=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
AFTER_SYNC_LAST_INDEX=$(echo "$AFTER_SYNC_STATUS" | grep -oE 'lastIndex[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
AFTER_SYNC_ACCOUNTS=$(echo "$AFTER_SYNC_STATUS" | grep -oE 'accounts[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")

echo "After Sync ICG Balance: $(format_balance $AFTER_SYNC_ICG) ICG"
echo "After Sync ICP Balance: $(format_balance $AFTER_SYNC_ICP) ICP"
echo "After Sync Last Index: $AFTER_SYNC_LAST_INDEX"
echo "After Sync Account Count: $AFTER_SYNC_ACCOUNTS"

REPORT_CONTENT+="AFTER SYNC STATE\n"
REPORT_CONTENT+="- Indexer ICG: $(format_balance $AFTER_SYNC_ICG) ICG\n"
REPORT_CONTENT+="- Indexer ICP: $(format_balance $AFTER_SYNC_ICP) ICP\n"
REPORT_CONTENT+="- Last Processed Index: $AFTER_SYNC_LAST_INDEX\n"
REPORT_CONTENT+="- Tracked Accounts: $AFTER_SYNC_ACCOUNTS\n\n"

# Check swap threshold
print_section "Checking Swap Threshold"
SWAP_THRESHOLD=$(echo "$AFTER_SYNC_STATUS" | grep -oE 'swapThreshold[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "10000000000")
echo "Swap Threshold: $(format_balance $SWAP_THRESHOLD) ICG"
echo "Current ICG Balance: $(format_balance $AFTER_SYNC_ICG) ICG"

if [ "$AFTER_SYNC_ICG" -ge "$SWAP_THRESHOLD" ]; then
    test_pass "ICG balance is above swap threshold"
    CAN_SWAP=true
    REPORT_CONTENT+="SWAP CHECK: ICG balance above threshold - can swap\n\n"
else
    test_skip "ICG balance below swap threshold - cannot swap"
    CAN_SWAP=false
    REPORT_CONTENT+="SWAP CHECK: ICG balance below threshold - cannot swap\n\n"
fi

# Execute ICG→ICP swap if possible
if [ "$CAN_SWAP" = true ]; then
    print_section "Executing ICG→ICP Swap"
    echo "Swapping ICG to ICP (amount: 0 means swap all above threshold)..."
    
    SWAP_RESULT=$(call_update "$INDEXER_CANISTER" "swap" "(variant { ICGToICP }, 0)" 2>&1)
    
    if echo "$SWAP_RESULT" | grep -q "err"; then
        test_fail "Swap failed" "$SWAP_RESULT"
        REPORT_CONTENT+="SWAP EXECUTION: Failed\n"
        REPORT_CONTENT+="Error: $SWAP_RESULT\n\n"
    else
        test_pass "Swap executed successfully"
        
        ICG_SWAPPED=$(echo "$SWAP_RESULT" | grep -oE 'icgAmount[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        ICP_RECEIVED=$(echo "$SWAP_RESULT" | grep -oE 'icpReceived[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        TX_ID=$(echo "$SWAP_RESULT" | grep -oE 'transactionId[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        
        echo "ICG Swapped: $(format_balance $ICG_SWAPPED) ICG"
        echo "ICP Received: $(format_balance $ICP_RECEIVED) ICP"
        echo "Transaction ID: $TX_ID"
        
        REPORT_CONTENT+="SWAP EXECUTION\n"
        REPORT_CONTENT+="- ICG Swapped: $(format_balance $ICG_SWAPPED) ICG\n"
        REPORT_CONTENT+="- ICP Received: $(format_balance $ICP_RECEIVED) ICP\n"
        REPORT_CONTENT+="- Transaction ID: $TX_ID\n\n"
        
        wait_for_completion 3
        
        # Capture final state
        print_section "Final State (After Swap)"
        FINAL_ICG_RESULT=$(call_query "$TOKEN_CANISTER" "icrc1_balance_of" "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)
        FINAL_ICG=$(extract_balance "$FINAL_ICG_RESULT")
        
        FINAL_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
        FINAL_ICP=$(extract_balance "$FINAL_ICP_RESULT")
        
        ICG_DIFF=$(calculate_diff "$AFTER_SYNC_ICG" "$FINAL_ICG")
        ICP_DIFF=$(calculate_diff "$AFTER_SYNC_ICP" "$FINAL_ICP")
        
        echo "Final ICG Balance: $(format_balance $FINAL_ICG) ICG (change: $(format_balance $ICG_DIFF))"
        echo "Final ICP Balance: $(format_balance $FINAL_ICP) ICP (change: $(format_balance $ICP_DIFF))"
        
        REPORT_CONTENT+="FINAL STATE\n"
        REPORT_CONTENT+="- Indexer ICG: $(format_balance $FINAL_ICG) ICG (change: $(format_balance $ICG_DIFF))\n"
        REPORT_CONTENT+="- Indexer ICP: $(format_balance $FINAL_ICP) ICP (change: $(format_balance $ICP_DIFF))\n\n"
        
        # Verify swap results
        if [ "$ICG_DIFF" -lt 0 ] && [ "$ICP_DIFF" -gt 0 ]; then
            test_pass "ICG decreased and ICP increased as expected"
        else
            test_fail "Unexpected balance changes" "ICG diff: $ICG_DIFF, ICP diff: $ICP_DIFF"
        fi
    fi
else
    REPORT_CONTENT+="SWAP EXECUTION: Skipped (balance below threshold)\n\n"
fi

# Final summary
REPORT_CONTENT+="RESULT: "
if [ $FAILED -eq 0 ]; then
    REPORT_CONTENT+="✓ PASS - Balance sync and swap working correctly\n"
else
    REPORT_CONTENT+="✗ FAIL - Some checks failed\n"
fi

save_report "balance_sync_swap_test" "$REPORT_CONTENT"
print_test_summary "$TEST_NAME"

exit $?
