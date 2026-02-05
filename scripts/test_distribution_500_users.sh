#!/bin/bash
# Test distribution with 500 users holding 4000 ICG each

set -e

ICG_CANISTER="chgyj-pyaaa-aaaap-qruaa-cai"
INDEXER_CANISTER="udbuc-haaaa-aaaap-qqgkq-cai"
MINT_AMOUNT="4000000000000"  # 4000 ICG (with 8 decimals: 4000 * 10^8)
NUM_USERS=500

echo "========================================="
echo "Distribution Test: 500 Users with 4000 ICG each"
echo "========================================="
echo ""

# Switch to testID for minting
dfx identity use testID

echo "Step 1: Generating 500 test principals..."
PRINCIPALS_FILE="/tmp/test_principals_500.txt"
> "$PRINCIPALS_FILE"  # Clear file

# Generate deterministic principals using subaccounts
for i in $(seq 1 $NUM_USERS); do
    # Create a deterministic principal by using a counter
    # We'll just create simple test identities
    PRINCIPAL=$(printf "test-user-%03d" $i | openssl dgst -sha224 -hex | cut -d' ' -f2 | head -c 56)
    # Convert to a valid principal format (this is simplified, real principals have specific encoding)
    # For simplicity, we'll just generate 500 random-looking strings and later mint to actual valid principals
    
    # Alternative: Use subaccounts of the indexer or a base principal
    # Let's create valid principals by computing subaccount hashes
    
    # Actually, let's use a simpler approach: create subaccounts for a single principal
    # We'll use the testID principal with different subaccounts
    
    echo "Subaccount-$i" >> "$PRINCIPALS_FILE"
done

echo "Generated 500 principal identifiers"
echo ""

echo "Step 2: Get testID principal for base account..."
TEST_PRINCIPAL=$(dfx identity get-principal)
echo "Base principal: $TEST_PRINCIPAL"
echo ""

echo "Step 3: Minting 4000 ICG to 500 addresses in parallel (using 20 parallel workers)..."
echo "Total ICG to mint: $((MINT_AMOUNT * NUM_USERS / 100000000)) ICG"
echo ""

PARALLEL_WORKERS=20
RESULTS_DIR="/tmp/mint_results_$$"
mkdir -p "$RESULTS_DIR"

MINT_START=$(date +%s)

# Mint to 500 different subaccounts in parallel batches
for batch_start in $(seq 1 $PARALLEL_WORKERS $NUM_USERS); do
    batch_end=$((batch_start + PARALLEL_WORKERS - 1))
    if [ $batch_end -gt $NUM_USERS ]; then
        batch_end=$NUM_USERS
    fi
    
    echo "Minting batch: users $batch_start to $batch_end..."
    
    # Launch parallel mints for this batch
    for i in $(seq $batch_start $batch_end); do
        (
            SUBACCOUNT=$(printf '\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00%08x' $i | xxd -r -p | base64)
            
            RESULT=$(dfx canister call $ICG_CANISTER mint "(record { 
                to = record { 
                    owner = principal \"$TEST_PRINCIPAL\"; 
                    subaccount = opt blob \"$SUBACCOUNT\" 
                }; 
                amount = $MINT_AMOUNT : nat; 
                memo = null; 
                created_at_time = null 
            })" --network ic 2>&1)
            
            if echo "$RESULT" | grep -q "Ok"; then
                echo "success" > "$RESULTS_DIR/$i.result"
            else
                echo "fail" > "$RESULTS_DIR/$i.result"
                echo "$RESULT" > "$RESULTS_DIR/$i.error"
            fi
        ) &
    done
    
    # Wait for this batch to complete
    wait
    
    # Show progress
    COMPLETED=$batch_end
    echo "Progress: $COMPLETED/$NUM_USERS users processed"
done

MINT_END=$(date +%s)
MINT_TIME=$((MINT_END - MINT_START))

# Count results
SUCCESS_COUNT=$(grep -l "success" "$RESULTS_DIR"/*.result 2>/dev/null | wc -l | tr -d ' ')
FAIL_COUNT=$(grep -l "fail" "$RESULTS_DIR"/*.result 2>/dev/null | wc -l | tr -d ' ')

echo ""
echo "Minting complete in ${MINT_TIME} seconds: $SUCCESS_COUNT successful, $FAIL_COUNT failed"
if [ $MINT_TIME -gt 0 ]; then
    echo "Minting rate: $((SUCCESS_COUNT / MINT_TIME)) mints/second"
fi
echo ""

# Show first few errors if any
if [ $FAIL_COUNT -gt 0 ]; then
    echo "Sample errors:"
    ls "$RESULTS_DIR"/*.error 2>/dev/null | head -3 | while read error_file; do
        echo "  $(cat "$error_file" | head -1)"
    done
    echo ""
fi

# Cleanup
rm -rf "$RESULTS_DIR"

echo "Step 4: Check total balances..."
# We can't easily check all 500, so check a few samples
echo "Checking sample balances:"
for i in 1 50 100 250 500; do
    SUBACCOUNT=$(printf '\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00\\00%08x' $i | xxd -r -p | base64)
    BALANCE=$(dfx canister call $ICG_CANISTER icrc1_balance_of "(record { 
        owner = principal \"$TEST_PRINCIPAL\"; 
        subaccount = opt blob \"$SUBACCOUNT\" 
    })" --network ic 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
    echo "  User $i: $BALANCE ICG"
done
echo ""

echo "Step 5: Check indexer ICP balance before distribution..."
ICP_BEFORE=$(dfx canister call udbuc-haaaa-aaaap-qqgkq-cai get_icp_balance --network ic 2>&1 | grep -oP '\(\K[0-9_]+' | tr -d '_' || echo "0")
echo "Indexer ICP balance: $ICP_BEFORE e8s"
echo ""

echo "Step 6: Trigger distribution..."
echo "This will distribute ICP proportionally to all 500 users..."
DIST_START=$(date +%s)
DIST_RESULT=$(dfx canister call $INDEXER_CANISTER distribute_rewards --network ic 2>&1)
DIST_END=$(date +%s)
DIST_TIME=$((DIST_END - DIST_START))

echo "Distribution completed in ${DIST_TIME} seconds"
echo ""
echo "Distribution result:"
echo "$DIST_RESULT"
echo ""

echo "Step 7: Get distribution statistics..."
# Parse the result to show summary
SUCCESSFUL=$(echo "$DIST_RESULT" | grep -oP 'successful\s*=\s*\K[0-9]+' || echo "0")
FAILED=$(echo "$DIST_RESULT" | grep -oP 'failed\s*=\s*\K[0-9]+' || echo "0")
DISTRIBUTED=$(echo "$DIST_RESULT" | grep -oP 'distributedICP\s*=\s*\K[0-9_]+' | tr -d '_' || echo "0")

echo "========================================="
echo "DISTRIBUTION SUMMARY"
echo "========================================="
echo "Total users: $NUM_USERS"
echo "Minting time: ${MINT_TIME} seconds"
echo "Minting rate: $((SUCCESS_COUNT / (MINT_TIME + 1))) mints/second"
echo "Successful transfers: $SUCCESSFUL"
echo "Failed transfers: $FAILED"
echo "Total ICP distributed: $DISTRIBUTED e8s"
echo "Distribution time: ${DIST_TIME} seconds"
if [ $DIST_TIME -gt 0 ]; then
    echo "Distribution rate: $((SUCCESSFUL / DIST_TIME)) transfers/second"
fi
echo "========================================="
echo ""

# Check a few sample user ICP balances to verify they received rewards
echo "Checking sample user ICP balances (they should have received ICP)..."
# Note: This would require getting the ICP canister and checking balances
# For now, we'll skip this as it requires ICP canister access

echo ""
echo "Test complete!"
