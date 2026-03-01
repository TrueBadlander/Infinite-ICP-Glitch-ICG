#!/bin/bash

# Simplified swap test - mints to alice, traces token flow

set -euo pipefail

NETWORK="ic"
ICG_CANISTER="chgyj-pyaaa-aaaap-qruaa-cai"
POOL_CANISTER="e6j6y-maaaa-aaaar-qb3uq-cai"
ICP_CANISTER="ryjl3-tyaaa-aaaaa-aaaba-cai"
TREASURY="udbuc-haaaa-aaaap-qqgkq-cai"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

# Use alice for testing
dfx identity use alice > /dev/null
ALICE=$(dfx identity get-principal)

echo -e "${BLUE}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   ICPSwap Swap Test (Alice)                               ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}Test account (alice):${NC} $ALICE"
echo ""

# Function to show balance
show_balance() {
    local canister=$1
    local principal=$2
    local label=$3
    local decimals=${4:-8}
    
    local balance=$(dfx canister --network "$NETWORK" call "$canister" \
        icrc1_balance_of "(record { owner = principal \"$principal\"; subaccount = null })" 2>&1 | \
        grep -oE '[0-9]+' | head -1 || echo "0")
    
    local divisor=$((10**decimals))
    local human=$(echo "scale=$decimals; $balance / $divisor" | bc -l)
    
    echo -e "${label}: ${GREEN}${balance}${NC} e8s (${human})"
}

# STEP 1: Check initial state
echo -e "${BLUE}═══ Initial Balances ═══${NC}"
show_balance "$ICG_CANISTER" "$ALICE" "Alice ICG" 8
show_balance "$ICP_CANISTER" "$ALICE" "Alice ICP" 8
show_balance "$ICG_CANISTER" "$TREASURY" "Treasury ICG" 8
echo ""

POOL_BALANCE=$(dfx canister --network "$NETWORK" call "$POOL_CANISTER" \
    getUserUnusedBalance "(principal \"$ALICE\")" 2>&1)
echo -e "${YELLOW}Pool unused balance:${NC} $POOL_BALANCE"
echo ""

# STEP 2: Mint ICG to alice (using testID which is minting account)
echo -e "${BLUE}═══ Minting 1000 ICG to Alice ═══${NC}"

dfx identity use testID > /dev/null
MINT_RESULT=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
    icrc1_transfer "(record {
        to = record { owner = principal \"$ALICE\"; subaccount = null };
        amount = 100000000000 : nat;
        fee = null;
        memo = null;
        from_subaccount = null;
        created_at_time = null;
    })" 2>&1)

echo "$MINT_RESULT"

if echo "$MINT_RESULT" | grep -q "Ok"; then
    echo -e "${GREEN}✓ Minted 1000 ICG to alice${NC}"
else
    echo -e "${RED}✗ Mint failed${NC}"
    exit 1
fi
echo ""

dfx identity use alice > /dev/null

# STEP 3: Check balances after mint
echo -e "${BLUE}═══ After Mint ═══${NC}"
show_balance "$ICG_CANISTER" "$ALICE" "Alice ICG" 8
show_balance "$ICG_CANISTER" "$TREASURY" "Treasury ICG" 8
echo ""

# STEP 4: Now do a SELL (ICG -> ICP) test
echo -e "${BLUE}═══ Test: SELL ICG for ICP ═══${NC}"
echo -e "${CYAN}This tests: Alice transfers ICG to pool${NC}"
echo ""

# Transfer 100 ICG to pool subaccount
SELL_AMOUNT="10000000000"  # 100 ICG

# Calculate pool subaccount for alice
echo -e "${YELLOW}Step 1: Transfer ICG to pool subaccount${NC}"

# Note: ICPSwap uses principal-based subaccounts
# First byte = principal length, rest = principal bytes, padded to 32
# For simplicity, we'll just try the transfer and see what happens

# Actually, let's use a simpler approach - try depositFromAndSwap in reverse
echo -e "${YELLOW}Attempting to sell ICG via pool (if pool supports it)${NC}"
echo -e "${RED}Note: ICPSwap pools typically don't have icrc2_approve on custom tokens${NC}"
echo -e "${CYAN}So we'll test the manual 4-step process instead${NC}"
echo ""

# Manual process:
# 1. Transfer ICG to pool's subaccount for alice
# 2. Call pool.deposit()
# 3. Call pool.swap()
# 4. Call pool.withdraw() for ICP

echo -e "${BLUE}═══ Testing Token Stuck Issue ═══${NC}"
echo -e "${CYAN}We'll trace if tokens get stuck in pool internal balance${NC}"
echo ""

# For now, let's just test a simple transfer to see the tax
echo -e "${YELLOW}Test 1: Direct transfer to another user (should work)${NC}"

dfx identity use bob > /dev/null
BOB=$(dfx identity get-principal)
dfx identity use alice > /dev/null

TRANSFER_RESULT=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
    icrc1_transfer "(record {
        to = record { owner = principal \"$BOB\"; subaccount = null };
        amount = 10000000000 : nat;
        fee = null;
        memo = null;
        from_subaccount = null;
        created_at_time = null;
    })" 2>&1)

echo "$TRANSFER_RESULT"

if echo "$TRANSFER_RESULT" | grep -q "Ok"; then
    echo -e "${GREEN}✓ Transfer to Bob succeeded${NC}"
else
    echo -e "${RED}✗ Transfer failed${NC}"
fi
echo ""

echo -e "${BLUE}═══ Final Balances ═══${NC}"
show_balance "$ICG_CANISTER" "$ALICE" "Alice ICG" 8
show_balance "$ICG_CANISTER" "$BOB" "Bob ICG" 8
show_balance "$ICG_CANISTER" "$TREASURY" "Treasury ICG" 8
echo ""

echo -e "${YELLOW}To test pool swap, you'll need:${NC}"
echo "1. ICP in alice's account"
echo "2. Approve ICP to pool"
echo "3. Call depositFromAndSwap"
echo "4. Monitor where ICG ends up"
echo ""
echo -e "${CYAN}Try this manually in ICPSwap UI with alice's wallet${NC}"
