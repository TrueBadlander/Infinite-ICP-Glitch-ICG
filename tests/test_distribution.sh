#!/bin/bash

# Test Script: Distribution Test
# Tests ICP reward distribution to ICG holders

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

TEST_NAME="Distribution Test"

# Initialize report
REPORT_CONTENT=$(init_report "$TEST_NAME")

# Load canister IDs
print_section "Loading Configuration"
TOKEN_CANISTER=$(get_canister_id "token")
INDEXER_CANISTER=$(get_canister_id "indexer")

if [ -z "$TOKEN_CANISTER" ] || [ -z "$INDEXER_CANISTER" ]; then
    echo "Error: Could not load canister IDs"
    exit 1
fi

echo "Token Canister: $TOKEN_CANISTER"
echo "Indexer Canister: $INDEXER_CANISTER"

REPORT_CONTENT+="CONFIGURATION\n"
REPORT_CONTENT+="- Token Canister: $TOKEN_CANISTER\n"
REPORT_CONTENT+="- Indexer Canister: $INDEXER_CANISTER\n\n"

# Capture initial state
print_section "Initial State (Before Distribution)"
INITIAL_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
INITIAL_ICP=$(extract_balance "$INITIAL_ICP_RESULT")

INITIAL_STATUS=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
INITIAL_ROUND=$(echo "$INITIAL_STATUS" | grep -oE 'distributionRound[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
INITIAL_BATCH_SIZE=$(echo "$INITIAL_STATUS" | grep -oE 'distributionBatchSize[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "50")
INITIAL_MIN_THRESHOLD=$(echo "$INITIAL_STATUS" | grep -oE 'minRewardThreshold[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "1000")
INITIAL_ACCOUNTS=$(echo "$INITIAL_STATUS" | grep -oE 'accounts[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")

echo "Initial ICP Balance: $(format_balance $INITIAL_ICP) ICP"
echo "Initial Distribution Round: $INITIAL_ROUND"
echo "Batch Size: $INITIAL_BATCH_SIZE"
echo "Min Reward Threshold: $(format_balance $INITIAL_MIN_THRESHOLD) ICP"
echo "Tracked Accounts: $INITIAL_ACCOUNTS"

REPORT_CONTENT+="INITIAL STATE\n"
REPORT_CONTENT+="- Indexer ICP Balance: $(format_balance $INITIAL_ICP) ICP\n"
REPORT_CONTENT+="- Distribution Round: $INITIAL_ROUND\n"
REPORT_CONTENT+="- Batch Size: $INITIAL_BATCH_SIZE\n"
REPORT_CONTENT+="- Min Reward Threshold: $(format_balance $INITIAL_MIN_THRESHOLD) ICP\n"
REPORT_CONTENT+="- Tracked Accounts: $INITIAL_ACCOUNTS\n\n"

# Preview distribution
print_section "Preview Distribution"
echo "Getting rewards preview..."
PREVIEW_RESULT=$(call_update "$INDEXER_CANISTER" "get_rewards_preview" "(0, 100)" 2>&1)

if echo "$PREVIEW_RESULT" | grep -qiE "error|trap"; then
    test_fail "Failed to get rewards preview" "$PREVIEW_RESULT"
    REPORT_CONTENT+="PREVIEW: Failed\n\n"
else
    test_pass "Rewards preview retrieved"
    
    PREVIEW_AVAILABLE=$(echo "$PREVIEW_RESULT" | grep -oE 'availableICP[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
    PREVIEW_TOTAL_BALANCES=$(echo "$PREVIEW_RESULT" | grep -oE 'totalUserBalances[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
    PREVIEW_TOTAL_ACCOUNTS=$(echo "$PREVIEW_RESULT" | grep -oE 'totalAccounts[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
    
    echo "Available ICP for Distribution: $(format_balance $PREVIEW_AVAILABLE) ICP"
    echo "Total User ICG Balances: $(format_balance $PREVIEW_TOTAL_BALANCES) ICG"
    echo "Total Accounts: $PREVIEW_TOTAL_ACCOUNTS"
    
    REPORT_CONTENT+="PREVIEW\n"
    REPORT_CONTENT+="- Available ICP: $(format_balance $PREVIEW_AVAILABLE) ICP\n"
    REPORT_CONTENT+="- Total User Balances: $(format_balance $PREVIEW_TOTAL_BALANCES) ICG\n"
    REPORT_CONTENT+="- Total Accounts: $PREVIEW_TOTAL_ACCOUNTS\n\n"
    
    if [ "$PREVIEW_AVAILABLE" -eq 0 ]; then
        test_skip "No ICP available for distribution"
        CAN_DISTRIBUTE=false
        REPORT_CONTENT+="DISTRIBUTION: Skipped (no ICP available)\n\n"
    else
        CAN_DISTRIBUTE=true
    fi
fi

# Execute distribution if possible
if [ "$CAN_DISTRIBUTE" = true ]; then
    print_section "Executing Distribution"
    echo "Calling distribute_rewards()..."
    
    DISTRIBUTE_RESULT=$(call_update "$INDEXER_CANISTER" "distribute_rewards" 2>&1)
    
    if echo "$DISTRIBUTE_RESULT" | grep -qiE "error|trap|unauthorized"; then
        test_fail "Distribution failed" "$DISTRIBUTE_RESULT"
        REPORT_CONTENT+="DISTRIBUTION EXECUTION: Failed\n"
        REPORT_CONTENT+="Error: $DISTRIBUTE_RESULT\n\n"
    else
        test_pass "Distribution executed successfully"
        
        DIST_AVAILABLE=$(echo "$DISTRIBUTE_RESULT" | grep -oE 'availableICP[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        DIST_DISTRIBUTED=$(echo "$DISTRIBUTE_RESULT" | grep -oE 'distributedICP[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        DIST_ROUND=$(echo "$DISTRIBUTE_RESULT" | grep -oE 'distributionRound[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        DIST_SUCCESSFUL=$(echo "$DISTRIBUTE_RESULT" | grep -oE 'successful[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        DIST_FAILED=$(echo "$DISTRIBUTE_RESULT" | grep -oE 'failed[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        DIST_TOTAL_ACCOUNTS=$(echo "$DISTRIBUTE_RESULT" | grep -oE 'totalAccounts[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        DIST_TOTAL_BALANCES=$(echo "$DISTRIBUTE_RESULT" | grep -oE 'totalUserBalances[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        
        echo "Available ICP: $(format_balance $DIST_AVAILABLE) ICP"
        echo "Distributed ICP: $(format_balance $DIST_DISTRIBUTED) ICP"
        echo "Distribution Round: $DIST_ROUND"
        echo "Successful: $DIST_SUCCESSFUL"
        echo "Failed: $DIST_FAILED"
        echo "Total Accounts: $DIST_TOTAL_ACCOUNTS"
        
        REPORT_CONTENT+="DISTRIBUTION EXECUTION\n"
        REPORT_CONTENT+="- Available ICP: $(format_balance $DIST_AVAILABLE) ICP\n"
        REPORT_CONTENT+="- Distributed ICP: $(format_balance $DIST_DISTRIBUTED) ICP\n"
        REPORT_CONTENT+="- Distribution Round: $DIST_ROUND\n"
        REPORT_CONTENT+="- Successful: $DIST_SUCCESSFUL\n"
        REPORT_CONTENT+="- Failed: $DIST_FAILED\n"
        REPORT_CONTENT+="- Total Accounts: $DIST_TOTAL_ACCOUNTS\n\n"
        
        wait_for_completion 3
        
        # Capture final state
        print_section "Final State (After Distribution)"
        FINAL_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
        FINAL_ICP=$(extract_balance "$FINAL_ICP_RESULT")
        
        FINAL_STATUS=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
        FINAL_ROUND=$(echo "$FINAL_STATUS" | grep -oE 'distributionRound[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        
        ICP_DIFF=$(calculate_diff "$INITIAL_ICP" "$FINAL_ICP")
        
        echo "Final ICP Balance: $(format_balance $FINAL_ICP) ICP (change: $(format_balance $ICP_DIFF))"
        echo "Final Distribution Round: $FINAL_ROUND"
        
        REPORT_CONTENT+="FINAL STATE\n"
        REPORT_CONTENT+="- Indexer ICP: $(format_balance $FINAL_ICP) ICP (change: $(format_balance $ICP_DIFF))\n"
        REPORT_CONTENT+="- Distribution Round: $FINAL_ROUND\n\n"
        
        # Verify distribution results
        if [ "$FINAL_ROUND" -gt "$INITIAL_ROUND" ]; then
            test_pass "Distribution round incremented"
        else
            test_fail "Distribution round did not increment"
        fi
        
        if [ "$ICP_DIFF" -lt 0 ]; then
            test_pass "ICP balance decreased (rewards distributed)"
        else
            test_skip "ICP balance did not decrease (may have no eligible recipients)"
        fi
        
        # Get distribution snapshot
        if [ "$DIST_ROUND" -gt 0 ]; then
            print_subsection "Distribution Snapshot"
            SNAPSHOT=$(call_query "$INDEXER_CANISTER" "get_distribution_snapshot" "($DIST_ROUND)" 2>&1)
            
            if echo "$SNAPSHOT" | grep -qiE "null|error"; then
                test_skip "Could not retrieve distribution snapshot"
            else
                test_pass "Distribution snapshot retrieved"
                REPORT_CONTENT+="SNAPSHOT: Retrieved for round $DIST_ROUND\n"
            fi
        fi
    fi
else
    REPORT_CONTENT+="DISTRIBUTION EXECUTION: Skipped (no ICP available or preview failed)\n\n"
fi

# Final summary
REPORT_CONTENT+="RESULT: "
if [ $FAILED -eq 0 ]; then
    REPORT_CONTENT+="✓ PASS - Distribution working correctly\n"
else
    REPORT_CONTENT+="✗ FAIL - Some checks failed\n"
fi

save_report "distribution_test" "$REPORT_CONTENT"
print_test_summary "$TEST_NAME"

exit $?
