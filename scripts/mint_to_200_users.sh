#!/bin/bash

# Script to mint ICG tokens to 200 test principals for distribution testing
# This creates real dfx identities as mock user accounts

set -e

# Configuration
TOKEN_CANISTER="ueasw-kyaaa-aaaap-qqgka-cai"
AMOUNT_PER_USER=100000000  # 1 ICG per user (in e8s)
NUM_USERS=200
NETWORK="--ic"
IDENTITY_PREFIX="icg-test-user"

echo "======================================"
echo "Creating 200 Test Users & Minting ICG"
echo "======================================"
echo "Token Canister: $TOKEN_CANISTER"
echo "Amount per user: 1 ICG"
echo "Total users: $NUM_USERS"
echo "Network: Mainnet (IC)"
echo ""

# Check if we should create identities or use existing ones
if [ -f "test_principals.txt" ]; then
  echo "Found existing test_principals.txt file"
  read -p "Use existing principals? (y/n): " use_existing
  
  if [ "$use_existing" == "y" ]; then
    echo "Using existing principals from test_principals.txt"
    mapfile -t TEST_PRINCIPALS < test_principals.txt
    NUM_USERS=${#TEST_PRINCIPALS[@]}
    echo "Loaded $NUM_USERS principals"
    SKIP_IDENTITY_CREATION=true
  else
    SKIP_IDENTITY_CREATION=false
    rm -f test_principals.txt
  fi
else
  SKIP_IDENTITY_CREATION=false
fi

# Phase 1: Create test identities (if needed)
if [ "$SKIP_IDENTITY_CREATION" != "true" ]; then
  echo "Phase 1: Creating $NUM_USERS test identities..."
  echo "This may take a few minutes..."
  echo ""

  > test_principals.txt  # Clear file

  for i in $(seq 1 $NUM_USERS); do
    identity_name="${IDENTITY_PREFIX}-${i}"
    
    # Check if identity already exists
    if dfx identity list 2>/dev/null | grep -q "^${identity_name}$"; then
      echo -n "[$i/$NUM_USERS] Identity $identity_name already exists, getting principal... "
    else
      echo -n "[$i/$NUM_USERS] Creating identity $identity_name... "
      dfx identity new "$identity_name" --storage-mode plaintext > /dev/null 2>&1 || true
    fi
    
    principal=$(dfx identity get-principal --identity "$identity_name")
    echo "$principal" >> test_principals.txt
    echo "✓ $principal"
    
    # Progress checkpoint every 20 identities
    if [ $((i % 20)) -eq 0 ]; then
      echo "  [Checkpoint: $i/$NUM_USERS identities created]"
    fi
  done

  echo ""
  echo "✓ Phase 1 Complete: $NUM_USERS identities created"
  echo "  Principals saved to: test_principals.txt"
  echo ""
  
  # Load principals into array
  mapfile -t TEST_PRINCIPALS < test_principals.txt
else
  echo "✓ Skipping identity creation (using existing principals)"
  echo ""
fi

# Phase 2: Mint tokens to each test principal
echo "Phase 2: Minting 1 ICG to each test user..."
echo ""

successful=0
failed=0

for i in "${!TEST_PRINCIPALS[@]}"; do
  principal="${TEST_PRINCIPALS[$i]}"
  index=$((i + 1))
  
  echo -n "[$index/$NUM_USERS] Minting to $principal... "
  
  result=$(TERM=xterm-256color dfx canister call token $NETWORK admin_mint "(record { 
    to = record { 
      owner = principal \"$principal\"; 
      subaccount = null 
    }; 
    amount = $AMOUNT_PER_USER : nat; 
    memo = null 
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
  if [ $((index % 10)) -eq 0 ]; then
    echo "  [Checkpoint: $index/$NUM_USERS minted, pausing 1s...]"
    sleep 1
  fi
done

echo ""
echo "======================================"
echo "Minting Complete!"
echo "======================================"
echo "✓ Successful: $successful"
echo "✗ Failed: $failed"
echo "Total minted: $((successful * AMOUNT_PER_USER / 100000000)) ICG"
echo "Test principals saved in: test_principals.txt"
echo ""
echo "Next steps:"
echo "  1. Sync indexer: dfx canister call indexer $NETWORK admin_reset_sync_index"
echo "  2. Run sync ticks to load balances"
echo "  3. Mint TCG to indexer for distribution"
echo "  4. Run distribution: dfx canister call indexer $NETWORK distribute_rewards"
echo ""
