#!/bin/bash

# Phase 2: Mint ICG tokens to 200 test principals

set -e

# Configuration
TOKEN_CANISTER="ueasw-kyaaa-aaaap-qqgka-cai"
AMOUNT_PER_USER=100000000  # 1 ICG per user (in e8s)
NETWORK="--ic"
PRINCIPALS_FILE="test_principals.txt"

echo "======================================"
echo "Phase 2: Minting ICG to Test Users"
echo "======================================"
echo "Token Canister: $TOKEN_CANISTER"
echo "Amount per user: 1 ICG"
echo "Network: Mainnet (IC)"
echo ""

# Count total principals
total=$(wc -l < "$PRINCIPALS_FILE" | tr -d ' ')
echo "Found $total principals in $PRINCIPALS_FILE"
echo ""

successful=0
failed=0
counter=1

# Read principals line by line and mint to each
while IFS= read -r principal; do
  echo -n "[$counter/$total] Minting to $principal... "
  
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
    echo "✓"
    ((successful++))
  else
    echo "✗ Failed"
    echo "  Error: $result" | head -1
    ((failed++))
  fi
  
  # Add a small delay every 10 mints to avoid rate limiting
  if [ $((counter % 10)) -eq 0 ]; then
    echo "  [Checkpoint: $counter/$total minted, pausing 1s...]"
    sleep 1
  fi
  
  ((counter++))
done < "$PRINCIPALS_FILE"

echo ""
echo "======================================"
echo "Minting Complete!"
echo "======================================"
echo "✓ Successful: $successful"
echo "✗ Failed: $failed"
echo "Total minted: $((successful)) ICG"
echo ""
echo "Next steps:"
echo "  1. Reset indexer sync: dfx canister call indexer $NETWORK admin_reset_sync_index"
echo "  2. Sync balances (run multiple times):"
echo "     for i in {1..10}; do dfx canister call indexer $NETWORK admin_tick; done"
echo "  3. Check status: dfx canister call indexer $NETWORK status | grep accounts"
echo "  4. Mint TCG to indexer for distribution test"
echo "  5. Distribute: dfx canister call indexer $NETWORK distribute_rewards"
echo ""

