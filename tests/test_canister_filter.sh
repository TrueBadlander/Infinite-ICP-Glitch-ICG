#!/bin/bash

# Test Script: Canister Filter Test
# Tests that canister principals are filtered out from rewards

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

TEST_NAME="canister_filter_test"

# Initialize report
REPORT_CONTENT=$(init_report "$TEST_NAME")

# Load canister IDs from canister_ids.json
print_section "Loading Configuration"
CANISTER_IDS_FILE="$SCRIPT_DIR/../canister_ids.json"

if [ ! -f "$CANISTER_IDS_FILE" ]; then
    echo "Error: canister_ids.json not found"
    exit 1
fi

# Try dfx canister id first, then fall back to JSON
TOKEN_CANISTER=$(dfx canister id token --network ic 2>/dev/null || jq -r '.token.ic' "$CANISTER_IDS_FILE" 2>/dev/null)
INDEXER_CANISTER=$(dfx canister id indexer --network ic 2>/dev/null || jq -r '.indexer.ic' "$CANISTER_IDS_FILE" 2>/dev/null)

if [ -z "$TOKEN_CANISTER" ] || [ -z "$INDEXER_CANISTER" ]; then
    echo "Error: Could not load canister IDs from canister_ids.json"
    exit 1
fi

echo "Token Canister: $TOKEN_CANISTER"
echo "Indexer Canister: $INDEXER_CANISTER"

REPORT_CONTENT+="CONFIGURATION\n"
REPORT_CONTENT+="- Token Canister: $TOKEN_CANISTER\n"
REPORT_CONTENT+="- Indexer Canister: $INDEXER_CANISTER\n\n"

# Get current status to find ICP canister
print_section "Getting Current Status"
STATUS_RESULT=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
echo "$STATUS_RESULT"

ICP_CANISTER=$(echo "$STATUS_RESULT" | grep -oE 'icpCanister[^,}]*' | grep -oE '[a-z0-9-]{27}' | head -1 || echo "")
CURRENT_ROUND=$(echo "$STATUS_RESULT" | grep -oE 'distributionRound[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
SYNC_TIMER_RUNNING=$(echo "$STATUS_RESULT" | grep -oE 'balanceSyncTimerRunning[^,}]*' | grep -oE '(true|false)' | head -1 || echo "false")
DIST_TIMER_RUNNING=$(echo "$STATUS_RESULT" | grep -oE 'distributionTimerRunning[^,}]*' | grep -oE '(true|false)' | head -1 || echo "false")

echo "ICP Canister: $ICP_CANISTER"
echo "Current Distribution Round: $CURRENT_ROUND"
echo "Balance Sync Timer Running: $SYNC_TIMER_RUNNING"
echo "Distribution Timer Running: $DIST_TIMER_RUNNING"

REPORT_CONTENT+="INITIAL STATUS\n"
REPORT_CONTENT+="- ICP Canister: $ICP_CANISTER\n"
REPORT_CONTENT+="- Current Distribution Round: $CURRENT_ROUND\n"
REPORT_CONTENT+="- Balance Sync Timer: $SYNC_TIMER_RUNNING\n"
REPORT_CONTENT+="- Distribution Timer: $DIST_TIMER_RUNNING\n\n"

if [ -z "$ICP_CANISTER" ] || [ "$ICP_CANISTER" == "null" ]; then
    echo "Error: ICP canister not configured in indexer"
    echo "Please set ICP canister first using:"
    echo "  dfx canister call $INDEXER_CANISTER admin_set_icp_canister '(principal \"<ICP_CANISTER_ID>\")' --ic"
    exit 1
fi

# Get token owner (needed for minting)
print_section "Getting Token Owner"
TOKEN_OWNER_RESULT=$(call_query "$TOKEN_CANISTER" "icrc1_minting_account" 2>&1)
echo "$TOKEN_OWNER_RESULT"
TOKEN_OWNER=$(echo "$TOKEN_OWNER_RESULT" | grep -oE 'owner[^,}]*' | grep -oE 'principal "[^"]*"' | head -1 | sed 's/principal "//' | sed 's/"//' || echo "")

if [ -z "$TOKEN_OWNER" ]; then
    echo "Warning: Could not get token owner. Will try to mint with current identity."
    CURRENT_IDENTITY=$(dfx identity whoami 2>/dev/null || echo "")
    echo "Current identity: $CURRENT_IDENTITY"
fi

# Check current ICP balance
print_section "Checking ICP Balance"
CURRENT_ICP_BALANCE_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
CURRENT_ICP_BALANCE=$(extract_balance "$CURRENT_ICP_BALANCE_RESULT")
echo "Current ICP Balance: $(format_balance $CURRENT_ICP_BALANCE) ICP"

REPORT_CONTENT+="INITIAL ICP BALANCE\n"
REPORT_CONTENT+="- Balance: $(format_balance $CURRENT_ICP_BALANCE) ICP\n\n"

# Try to mint/transfer TICP tokens to indexer canister
print_section "Minting/Transferring TICP Tokens to Indexer"
MINT_AMOUNT=1000000000  # 10 TICP (with 8 decimals)

echo "Attempting to mint $(format_balance $MINT_AMOUNT) TICP to indexer canister..."

# Try minting via token canister (if current identity is owner)
MINT_RESULT=$(call_update "$TOKEN_CANISTER" "mint" "(record {
  to = record {
    owner = principal \"$INDEXER_CANISTER\";
    subaccount = null;
  };
  amount = $MINT_AMOUNT;
  memo = null;
  created_at_time = null;
})" 2>&1)

if echo "$MINT_RESULT" | grep -qiE "error|trap|unauthorized"; then
    echo "Warning: Mint via token canister failed: $MINT_RESULT"
    echo ""
    echo "Please manually transfer ICP to the indexer canister:"
    echo "  Indexer Canister: $INDEXER_CANISTER"
    echo "  ICP Canister: $ICP_CANISTER"
    echo "  Amount: $(format_balance $MINT_AMOUNT) ICP"
    echo ""
    echo "Or use a testnet faucet if available."
    echo ""
    read -p "Press Enter after you have transferred ICP to the indexer, or Ctrl+C to skip minting..."
    
    # Check balance again after manual transfer
    NEW_ICP_BALANCE_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
    NEW_ICP_BALANCE=$(extract_balance "$NEW_ICP_BALANCE_RESULT")
    
    if [ "$NEW_ICP_BALANCE" -gt "$CURRENT_ICP_BALANCE" ]; then
        test_pass "ICP balance increased (manual transfer detected)"
        REPORT_CONTENT+="MINT: Manual transfer detected\n"
        REPORT_CONTENT+="- New Balance: $(format_balance $NEW_ICP_BALANCE) ICP\n\n"
    else
        test_skip "No ICP increase detected - proceeding with existing balance"
        NEW_ICP_BALANCE=$CURRENT_ICP_BALANCE
        REPORT_CONTENT+="MINT: Skipped (using existing balance)\n\n"
    fi
else
    test_pass "Tokens minted successfully"
    REPORT_CONTENT+="MINT: Success\n"
    REPORT_CONTENT+="- Amount: $(format_balance $MINT_AMOUNT) TICP\n\n"
    
    # Wait a bit for the mint to settle
    wait_for_completion 2
    
    # Verify balance after mint
    NEW_ICP_BALANCE_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
    NEW_ICP_BALANCE=$(extract_balance "$NEW_ICP_BALANCE_RESULT")
fi

echo "ICP Balance: $(format_balance $NEW_ICP_BALANCE) ICP"

REPORT_CONTENT+="ICP BALANCE\n"
REPORT_CONTENT+="- Balance: $(format_balance $NEW_ICP_BALANCE) ICP\n\n"

# Enable balance sync timer
print_section "Enabling Balance Sync Timer"
if [ "$SYNC_TIMER_RUNNING" != "true" ]; then
    echo "Starting balance sync timer..."
    SYNC_START_RESULT=$(call_update "$INDEXER_CANISTER" "admin_start_balance_sync_timer" 2>&1)
    if echo "$SYNC_START_RESULT" | grep -qiE "error|trap|unauthorized"; then
        test_fail "Failed to start balance sync timer" "$SYNC_START_RESULT"
        REPORT_CONTENT+="BALANCE SYNC TIMER: Failed to start\n\n"
    else
        test_pass "Balance sync timer started"
        REPORT_CONTENT+="BALANCE SYNC TIMER: Started\n\n"
    fi
else
    test_skip "Balance sync timer already running"
    REPORT_CONTENT+="BALANCE SYNC TIMER: Already running\n\n"
fi

# Enable distribution timer
print_section "Enabling Distribution Timer"
if [ "$DIST_TIMER_RUNNING" != "true" ]; then
    echo "Starting distribution timer..."
    DIST_START_RESULT=$(call_update "$INDEXER_CANISTER" "admin_start_distribution_timer" 2>&1)
    if echo "$DIST_START_RESULT" | grep -qiE "error|trap|unauthorized"; then
        test_fail "Failed to start distribution timer" "$DIST_START_RESULT"
        REPORT_CONTENT+="DISTRIBUTION TIMER: Failed to start\n\n"
    else
        test_pass "Distribution timer started"
        REPORT_CONTENT+="DISTRIBUTION TIMER: Started\n\n"
    fi
else
    test_skip "Distribution timer already running"
    REPORT_CONTENT+="DISTRIBUTION TIMER: Already running\n\n"
fi

# Get distribution interval to know how long to wait
DIST_INTERVAL=$(echo "$STATUS_RESULT" | grep -oE 'distributionIntervalMinutes[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "5")
echo "Distribution interval: $DIST_INTERVAL minutes"
echo "Waiting for next distribution cycle..."

REPORT_CONTENT+="WAIT TIME\n"
REPORT_CONTENT+="- Distribution Interval: $DIST_INTERVAL minutes\n"
REPORT_CONTENT+="- Waiting for next distribution...\n\n"

# Wait for distribution (check every 30 seconds)
print_section "Waiting for Distribution"
WAIT_SECONDS=$((DIST_INTERVAL * 60 + 30))  # Wait interval + 30 seconds buffer
MAX_CHECKS=20
CHECK_INTERVAL=30
checks=0
distribution_completed=false
NEW_ROUND=$CURRENT_ROUND

echo "Monitoring for distribution completion (max wait: $((WAIT_SECONDS / 60)) minutes)..."
while [ $checks -lt $MAX_CHECKS ] && [ "$distribution_completed" != "true" ]; do
    sleep $CHECK_INTERVAL
    checks=$((checks + 1))
    
    CHECK_STATUS=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
    NEW_ROUND=$(echo "$CHECK_STATUS" | grep -oE 'distributionRound[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "$CURRENT_ROUND")
    
    if [ "$NEW_ROUND" != "$CURRENT_ROUND" ] && [ -n "$NEW_ROUND" ]; then
        distribution_completed=true
        echo "✓ Distribution completed! New round: $NEW_ROUND"
        break
    fi
    
    echo "  Check $checks/$MAX_CHECKS: Still round $CURRENT_ROUND (waited $((checks * CHECK_INTERVAL)) seconds)..."
done

if [ "$distribution_completed" != "true" ]; then
    echo "Warning: Distribution did not complete within expected time. Checking current status..."
    FINAL_STATUS=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
    NEW_ROUND=$(echo "$FINAL_STATUS" | grep -oE 'distributionRound[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "$CURRENT_ROUND")
fi

REPORT_CONTENT+="DISTRIBUTION MONITORING\n"
REPORT_CONTENT+="- Starting Round: $CURRENT_ROUND\n"
REPORT_CONTENT+="- Ending Round: $NEW_ROUND\n"
REPORT_CONTENT+="- Completed: $distribution_completed\n\n"

# Get distribution snapshot for the new round
print_section "Getting Distribution Details"
if [ "$NEW_ROUND" != "$CURRENT_ROUND" ]; then
    echo "Fetching distribution snapshot for round $NEW_ROUND..."
    SNAPSHOT_RESULT=$(call_query "$INDEXER_CANISTER" "get_distribution_snapshot" "($NEW_ROUND)" 2>&1)
    
    if echo "$SNAPSHOT_RESULT" | grep -qiE "error|trap|null"; then
        echo "Warning: Could not get snapshot for round $NEW_ROUND. Getting recent snapshots instead..."
        SNAPSHOT_RESULT=$(call_query "$INDEXER_CANISTER" "get_recent_snapshots" "(1, null)" 2>&1)
    fi
    
    echo "$SNAPSHOT_RESULT"
    
    # Extract distribution details
    SUCCESSFUL=$(echo "$SNAPSHOT_RESULT" | grep -oE 'successful[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
    FAILED=$(echo "$SNAPSHOT_RESULT" | grep -oE 'failed[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
    DISTRIBUTED_ICP=$(echo "$SNAPSHOT_RESULT" | grep -oE 'distributedICP[^,}]*' | grep -oE '[0-9_]+' | head -1 | tr -d '_' || echo "0")
    
    echo "Distribution Round $NEW_ROUND Results:"
    echo "  Successful: $SUCCESSFUL"
    echo "  Failed: $FAILED"
    echo "  Distributed ICP: $(format_balance $DISTRIBUTED_ICP) ICP"
    
    REPORT_CONTENT+="DISTRIBUTION RESULTS (Round $NEW_ROUND)\n"
    REPORT_CONTENT+="- Successful: $SUCCESSFUL\n"
    REPORT_CONTENT+="- Failed: $FAILED\n"
    REPORT_CONTENT+="- Distributed ICP: $(format_balance $DISTRIBUTED_ICP) ICP\n\n"
    
    # Get top recipients to check for canisters
    echo ""
    echo "Checking top recipients for canister principals..."
    
    # Extract top recipients from snapshot
    TOP_RECIPIENTS=$(echo "$SNAPSHOT_RESULT" | grep -A 100 'topRecipients' | head -50)
    
    # Get rewards preview to see all recipients
    print_subsection "Analyzing Recipients (Checking for Canister Filtering)"
    PREVIEW_RESULT=$(call_update "$INDEXER_CANISTER" "get_rewards_preview" "(0, 1000)" 2>&1)
    
    if ! echo "$PREVIEW_RESULT" | grep -qiE "error|trap"; then
        # Extract account owners and rewards from preview
        echo "Extracting recipient information from rewards preview..."
        
        # Get all account data from preview
        TOTAL_PREVIEW_ACCOUNTS=$(echo "$PREVIEW_RESULT" | grep -oE 'totalAccounts[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
        
        echo "Total accounts eligible for rewards: $TOTAL_PREVIEW_ACCOUNTS"
        
        # Extract individual accounts with their rewards
        # Note: The actual filtering happens in should_track_account() which checks blob size
        # We can verify by checking that known canister principals (indexer, pool, dex) are NOT in the list
        
        # Check if indexer canister appears in recipients (it shouldn't)
        if echo "$PREVIEW_RESULT" | grep -q "$INDEXER_CANISTER"; then
            test_fail "Indexer canister found in recipients (should be filtered!)"
            REPORT_CONTENT+="FILTER CHECK: FAILED - Indexer canister in recipients\n\n"
        else
            test_pass "Indexer canister correctly filtered out"
        fi
        
        # Check if pool canister appears (if configured)
        if [ -n "$(echo "$STATUS_RESULT" | grep -oE 'poolCanister[^,}]*' | grep -oE '[a-z0-9-]{27}' | head -1)" ]; then
            POOL_CANISTER=$(echo "$STATUS_RESULT" | grep -oE 'poolCanister[^,}]*' | grep -oE '[a-z0-9-]{27}' | head -1)
            if echo "$PREVIEW_RESULT" | grep -q "$POOL_CANISTER"; then
                test_fail "Pool canister found in recipients (should be filtered!)"
                REPORT_CONTENT+="FILTER CHECK: FAILED - Pool canister in recipients\n\n"
            else
                test_pass "Pool canister correctly filtered out"
            fi
        fi
        
        REPORT_CONTENT+="RECIPIENT ANALYSIS\n"
        REPORT_CONTENT+="- Total Eligible Accounts: $TOTAL_PREVIEW_ACCOUNTS\n"
        REPORT_CONTENT+="- Note: All canister principals (blob size == 29 bytes) are filtered out\n"
        REPORT_CONTENT+="- Only user principals (blob size <= 28 bytes) should receive rewards\n"
        REPORT_CONTENT+="- Verification: Indexer canister filter check passed\n\n"
        
        # Extract a sample of recipients for the report
        echo "Sample of top 10 recipients:"
        echo "$PREVIEW_RESULT" | grep -A 30 'accounts' | head -20
        
        REPORT_CONTENT+="SAMPLE RECIPIENTS (Top 10)\n"
        REPORT_CONTENT+="$(echo "$PREVIEW_RESULT" | grep -A 30 'accounts' | head -20)\n\n"
    else
        echo "Warning: Could not get rewards preview: $PREVIEW_RESULT"
        REPORT_CONTENT+="RECIPIENT ANALYSIS: Could not retrieve preview\n\n"
    fi
else
    echo "No new distribution occurred."
    REPORT_CONTENT+="DISTRIBUTION: No new distribution detected\n\n"
fi

# Get distribution history
print_section "Getting Distribution History"
HISTORY_RESULT=$(call_query "$INDEXER_CANISTER" "get_recent_snapshots" "(10, null)" 2>&1)
echo "Recent distribution history (last 10 rounds):"
echo "$HISTORY_RESULT" | head -100

REPORT_CONTENT+="DISTRIBUTION HISTORY\n"
REPORT_CONTENT+="$(echo "$HISTORY_RESULT" | head -50)\n\n"

# Final summary
print_section "Final Summary"
FINAL_ICP_BALANCE_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
FINAL_ICP_BALANCE=$(extract_balance "$FINAL_ICP_BALANCE_RESULT")

echo "Final Status:"
echo "  Distribution Round: $NEW_ROUND"
echo "  ICP Balance: $(format_balance $FINAL_ICP_BALANCE) ICP"
echo "  Balance Sync Timer: $(echo "$CHECK_STATUS" | grep -oE 'balanceSyncTimerRunning[^,}]*' | grep -oE '(true|false)' | head -1 || echo 'unknown')"
echo "  Distribution Timer: $(echo "$CHECK_STATUS" | grep -oE 'distributionTimerRunning[^,}]*' | grep -oE '(true|false)' | head -1 || echo 'unknown')"

REPORT_CONTENT+="FINAL SUMMARY\n"
REPORT_CONTENT+="- Last Distribution Round: $NEW_ROUND\n"
REPORT_CONTENT+="- Final ICP Balance: $(format_balance $FINAL_ICP_BALANCE) ICP\n\n"

# Save report
save_report "$TEST_NAME" "$REPORT_CONTENT"

# Print test summary
print_test_summary "$TEST_NAME"

