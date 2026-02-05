#!/bin/bash
# Test distribution using existing principal addresses
# Mints 4000 ICG to each principal and tests distribution

set -e

ICG_CANISTER="chgyj-pyaaa-aaaap-qruaa-cai"
INDEXER_CANISTER="udbuc-haaaa-aaaap-qqgkq-cai"
ICP_CANISTER="v3ibb-jaaaa-aaaap-qqgoq-cai"
MINT_AMOUNT="4000000000000"  # 4000 ICG (4000 * 10^8)

# Use existing principal files
PRINCIPALS_FILE1="/Users/samthetutor/My-Work/Projects/ICG/test_principals.txt"
PRINCIPALS_FILE2="/Users/samthetutor/My-Work/Projects/ICG/remaining_principals.txt"

echo "========================================="
echo "Distribution Test with Existing Principals"
echo "========================================="
echo ""

# Combine both files and count
TOTAL_PRINCIPALS=$(cat "$PRINCIPALS_FILE1" "$PRINCIPALS_FILE2" 2>/dev/null | wc -l | tr -d ' ')
echo "Found $TOTAL_PRINCIPALS principals from existing files"
echo ""

# Switch to testID for minting
dfx identity use testID

echo "Step 1: Parallel minting to $TOTAL_PRINCIPALS principals..."
echo "Amount per principal: 4000 ICG"
echo "Total to mint: $((MINT_AMOUNT * TOTAL_PRINCIPALS / 100000000)) ICG"
echo ""

PARALLEL_WORKERS=20
RESULTS_DIR="/tmp/mint_results_$$"
mkdir -p "$RESULTS_DIR"

MINT_START=$(date +%s)
BATCH_NUM=0

# Read principals and mint in parallel batches
cat "$PRINCIPALS_FILE1" "$PRINCIPALS_FILE2" | while IFS= read -r PRINCIPAL; do
    [ -z "$PRINCIPAL" ] && continue
    
    BATCH_NUM=$((BATCH_NUM + 1))
    
    # Launch mint in background
    (
        RESULT=$(dfx canister call $ICG_CANISTER mint "(record { 
            to = record { 
                owner = principal \"$PRINCIPAL\"; 
                subaccount = null 
            }; 
            amount = $MINT_AMOUNT : nat; 
            memo = null; 
            created_at_time = null 
        })" --network ic 2>&1)
        
        if echo "$RESULT" | grep -q "Ok"; then
            echo "success" > "$RESULTS_DIR/$BATCH_NUM.result"
        else
            echo "fail" > "$RESULTS_DIR/$BATCH_NUM.result"
        fi
    ) &
    
    # Wait after every batch of parallel workers
    if [ $((BATCH_NUM % PARALLEL_WORKERS)) -eq 0 ]; then
        wait
        echo "Progress: $BATCH_NUM/$TOTAL_PRINCIPALS principals processed"
    fi
done

# Wait for remaining
wait

MINT_END=$(date +%s)
MINT_TIME=$((MINT_END - MINT_START))

# Count results
SUCCESS_COUNT=$(find "$RESULTS_DIR" -name "*.result" 2>/dev/null | xargs grep -l "success" 2>/dev/null | wc -l | tr -d ' ')
TOTAL_FILES=$(find "$RESULTS_DIR" -name "*.result" 2>/dev/null | wc -l | tr -d ' ')
FAIL_COUNT=$((TOTAL_FILES - SUCCESS_COUNT))

echo ""
echo "Minting complete in ${MINT_TIME} seconds"
echo "Successful: $SUCCESS_COUNT"
echo "Failed: $FAIL_COUNT"
if [ $MINT_TIME -gt 0 ]; then
    echo "Minting rate: $((SUCCESS_COUNT / MINT_TIME)) mints/second"
fi
echo ""

# Cleanup
rm -rf "$RESULTS_DIR"

echo "Step 2: Check sample balances..."
SAMPLE_PRINCIPALS=$(cat "$PRINCIPALS_FILE1" | head -3)
for PRINCIPAL in $SAMPLE_PRINCIPALS; do
    BALANCE=$(dfx canister call $ICG_CANISTER icrc1_balance_of "(record { 
        owner = principal \"$PRINCIPAL\"; 
        subaccount = null 
    })" --network ic 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
    echo "  $(echo $PRINCIPAL | cut -c1-20)...: $BALANCE ICG"
done
echo ""

echo "Step 3: Get indexer stats before distribution..."
INDEXER_ICG=$(dfx canister call $ICG_CANISTER icrc1_balance_of "(record { 
    owner = principal \"$INDEXER_CANISTER\"; 
    subaccount = null 
})" --network ic 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")

INDEXER_ICP=$(dfx canister call $ICP_CANISTER icrc1_balance_of "(record { 
    owner = principal \"$INDEXER_CANISTER\"; 
    subaccount = null 
})" --network ic 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")

echo "Indexer ICG balance: $INDEXER_ICG"
echo "Indexer ICP balance: $INDEXER_ICP e8s"
echo ""

if [ "$INDEXER_ICP" -eq 0 ]; then
    echo "WARNING: Indexer has no ICP to distribute!"
    echo "You may want to add some ICP to the indexer first"
    echo ""
fi

echo "Step 4: Trigger distribution..."
DIST_START=$(date +%s)
DIST_RESULT=$(dfx canister call $INDEXER_CANISTER distribute_rewards --network ic 2>&1)
DIST_END=$(date +%s)
DIST_TIME=$((DIST_END - DIST_START))

echo "Distribution completed in ${DIST_TIME} seconds"
echo ""

# Parse results
SUCCESSFUL=$(echo "$DIST_RESULT" | grep -oP 'successful\s*=\s*\K[0-9]+' || echo "0")
FAILED=$(echo "$DIST_RESULT" | grep -oP 'failed\s*=\s*\K[0-9]+' || echo "0")
DISTRIBUTED=$(echo "$DIST_RESULT" | grep -oP 'distributedICP\s*=\s*\K[0-9_]+' | tr -d '_' || echo "0")
TOTAL_ACCOUNTS=$(echo "$DIST_RESULT" | grep -oP 'totalAccounts\s*=\s*\K[0-9]+' || echo "0")

echo "Distribution result:"
echo "$DIST_RESULT" | head -20
echo ""

echo "========================================="
echo "FINAL SUMMARY"
echo "========================================="
echo "Total principals: $TOTAL_PRINCIPALS"
echo "Successfully minted: $SUCCESS_COUNT"
echo "Failed mints: $FAIL_COUNT"
echo "Minting time: ${MINT_TIME} seconds"
if [ $MINT_TIME -gt 0 ]; then
    echo "Minting rate: $((SUCCESS_COUNT / MINT_TIME)) mints/second"
fi
echo ""
echo "Accounts eligible for rewards: $TOTAL_ACCOUNTS"
echo "Successful reward transfers: $SUCCESSFUL"
echo "Failed reward transfers: $FAILED"
echo "Total ICP distributed: $DISTRIBUTED e8s ($((DISTRIBUTED / 100000000)) ICP)"
echo "Distribution time: ${DIST_TIME} seconds"
if [ $DIST_TIME -gt 0 ] && [ $SUCCESSFUL -gt 0 ]; then
    echo "Distribution rate: $((SUCCESSFUL / DIST_TIME)) transfers/second"
fi
echo "========================================="
echo ""

echo "Test complete!"
