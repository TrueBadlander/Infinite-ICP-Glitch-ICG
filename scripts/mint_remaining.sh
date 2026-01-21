#!/bin/bash

# Phase 2: Mint ICG tokens to 200 test principals IN PARALLEL

set -e

# Configuration
TOKEN_CANISTER="ueasw-kyaaa-aaaap-qqgka-cai"
AMOUNT_PER_USER=100000000  # 1 ICG per user (in e8s)
NETWORK="--ic"
PRINCIPALS_FILE="remaining_principals.txt"
BATCH_SIZE=20  # Number of parallel mints per batch
RESULTS_FILE="mint_results.txt"

echo "======================================"
echo "Phase 2: Parallel Minting ICG to Test Users"
echo "======================================"
echo "Token Canister: $TOKEN_CANISTER"
echo "Amount per user: 1 ICG"
echo "Batch size: $BATCH_SIZE parallel mints"
echo "Network: Mainnet (IC)"
echo ""

# Count total principals
total=$(wc -l < "$PRINCIPALS_FILE" | tr -d ' ')
echo "Found $total principals in $PRINCIPALS_FILE"
echo ""

# Clear results file
> "$RESULTS_FILE"

# Function to mint to a single principal (runs in background)
mint_one() {
  local principal=$1
  local index=$2
  
  result=$(TERM=xterm-256color dfx canister call token $NETWORK mint "(record { 
    to = record { 
      owner = principal \"$principal\"; 
      subaccount = null 
    }; 
    amount = $AMOUNT_PER_USER : nat; 
    memo = null;
    created_at_time = null
  })" 2>&1)
  
  if [ $? -eq 0 ]; then
    echo "$index:SUCCESS:$principal" >> "$RESULTS_FILE"
    echo "[$index/$total] ✓ $principal"
  else
    echo "$index:FAILED:$principal:$result" >> "$RESULTS_FILE"
    echo "[$index/$total] ✗ $principal - FAILED"
  fi
}

counter=1
batch_num=1

# Read principals and process in batches
while IFS= read -r principal; do
  # Fire off mint in background
  mint_one "$principal" "$counter" &
  
  # Check if we've reached batch size or end of file
  if [ $((counter % BATCH_SIZE)) -eq 0 ] || [ $counter -eq $total ]; then
    echo ""
    echo "=== Batch $batch_num: Waiting for $BATCH_SIZE parallel mints to complete ==="
    # Wait for all background jobs to finish
    wait
    echo "✓ Batch $batch_num complete ($counter/$total total)"
    echo ""
    ((batch_num++))
    sleep 1  # Small pause between batches
  fi
  
  ((counter++))
done < "$PRINCIPALS_FILE"

# Wait for any remaining jobs
wait

echo ""
echo "======================================"
echo "Parallel Minting Complete!"
echo "======================================"

# Count successes and failures from results file
successful=$(grep -c "SUCCESS" "$RESULTS_FILE" || echo 0)
failed=$(grep -c "FAILED" "$RESULTS_FILE" || echo 0)

echo "✓ Successful: $successful"
echo "✗ Failed: $failed"
echo "Total minted: $successful ICG"
echo "Results saved to: $RESULTS_FILE"
echo ""
echo "Next steps:"
echo "  1. Reset indexer sync: dfx canister call indexer $NETWORK admin_reset_sync_index"
echo "  2. Sync balances (run multiple times):"
echo "     for i in {1..10}; do dfx canister call indexer $NETWORK admin_tick; sleep 2; done"
echo "  3. Check status: dfx canister call indexer $NETWORK status | grep accounts"
echo "  4. Mint TCG to indexer for distribution test"
echo "  5. Distribute: dfx canister call indexer $NETWORK distribute_rewards"
echo ""

