#!/bin/bash

# Test script to trace token flow through ICPSwap swap
# Tracks all balances at each step to identify where tokens go

set -euo pipefail

NETWORK="ic"
ICG_CANISTER="chgyj-pyaaa-aaaap-qruaa-cai"
POOL_CANISTER="e6j6y-maaaa-aaaar-qb3uq-cai"
ICP_CANISTER="ryjl3-tyaaa-aaaaa-aaaba-cai"
TREASURY="udbuc-haaaa-aaaap-qqgkq-cai"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

# Use testID
dfx identity use testID > /dev/null
TEST_PRINCIPAL=$(dfx identity get-principal)

echo -e "${BLUE}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   ICPSwap Token Flow Test                                 ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}Test Principal:${NC} $TEST_PRINCIPAL"
echo ""

# Function to get balance
get_icg_balance() {
    local principal=$1
    local label=$2
    local balance=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
        icrc1_balance_of "(record { owner = principal \"$principal\"; subaccount = null })" 2>&1 | \
        grep -oE '[0-9]+' | head -1)
    echo -e "${label}: ${GREEN}${balance}${NC} e8s ($(echo "scale=8; $balance / 100000000" | bc) ICG)"
}

get_icp_balance() {
    local principal=$1
    local label=$2
    local balance=$(dfx canister --network "$NETWORK" call "$ICP_CANISTER" \
        icrc1_balance_of "(record { owner = principal \"$principal\"; subaccount = null })" 2>&1 | \
        grep -oE '[0-9]+' | head -1)
    echo -e "${label}: ${GREEN}${balance}${NC} e8s ($(echo "scale=8; $balance / 100000000" | bc) ICP)"
}

get_pool_unused() {
    local principal=$1
    echo -e "${YELLOW}Pool Internal Balance:${NC}"
    dfx canister --network "$NETWORK" call "$POOL_CANISTER" \
        getUserUnusedBalance "(principal \"$principal\")"
}

# Step 0: Initial State
echo -e "${BLUE}═══ STEP 0: Initial State ═══${NC}"
get_icg_balance "$TEST_PRINCIPAL" "testID ICG wallet"
get_icp_balance "$TEST_PRINCIPAL" "testID ICP wallet"
get_icg_balance "$TREASURY" "Treasury ICG"
get_pool_unused "$TEST_PRINCIPAL"
echo ""

# Step 1: Mint ICG to testID
echo -e "${BLUE}═══ STEP 1: Minting 1000 ICG to testID ═══${NC}"
MINT_AMOUNT="100000000000"  # 1000 ICG (8 decimals)

dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
    icrc1_transfer "(record {
        to = record {
            owner = principal \"$TEST_PRINCIPAL\";
            subaccount = null;
        };
        amount = $MINT_AMOUNT : nat;
        fee = null;
        memo = null;
        from_subaccount = null;
        created_at_time = null;
    })"

echo ""
echo -e "${GREEN}✓ Minted 1000 ICG${NC}"
echo ""

# Step 2: Check balances after mint
echo -e "${BLUE}═══ STEP 2: Balances After Mint ═══${NC}"
get_icg_balance "$TEST_PRINCIPAL" "testID ICG wallet"
get_icg_balance "$TREASURY" "Treasury ICG"
echo ""

# Step 3: Check ICP balance (for swap)
echo -e "${BLUE}═══ STEP 3: Checking ICP for Swap ═══${NC}"
ICP_BALANCE=$(dfx canister --network "$NETWORK" call "$ICP_CANISTER" \
    icrc1_balance_of "(record { owner = principal \"$TEST_PRINCIPAL\"; subaccount = null })" 2>&1 | \
    grep -oE '[0-9]+' | head -1)

echo -e "testID ICP balance: ${GREEN}$ICP_BALANCE${NC} e8s"

if [ "$ICP_BALANCE" -lt "100000000" ]; then
    echo -e "${RED}⚠ Insufficient ICP for swap test. Need at least 1 ICP.${NC}"
    echo -e "${YELLOW}Please send some ICP to: $TEST_PRINCIPAL${NC}"
    echo ""
    echo -e "${CYAN}You can send ICP using:${NC}"
    echo "dfx canister --network ic call ryjl3-tyaaa-aaaaa-aaaba-cai icrc1_transfer \\"
    echo "  '(record { to = record { owner = principal \"$TEST_PRINCIPAL\"; subaccount = null }; amount = 100000000 : nat })'"
    exit 1
fi

SWAP_AMOUNT="10000000"  # 0.1 ICP
echo -e "${CYAN}Will swap:${NC} 0.1 ICP → ICG"
echo ""

# Step 4: Approve ICP for pool
echo -e "${BLUE}═══ STEP 4: Approving ICP for Pool ═══${NC}"
APPROVE_AMOUNT="11000000"  # 0.1 ICP + fees

dfx canister --network "$NETWORK" call "$ICP_CANISTER" \
    icrc2_approve "(record {
        spender = record {
            owner = principal \"$POOL_CANISTER\";
            subaccount = null;
        };
        amount = $APPROVE_AMOUNT : nat;
        fee = null;
        memo = null;
        from_subaccount = null;
        created_at_time = null;
        expected_allowance = null;
        expires_at = null;
    })"

echo -e "${GREEN}✓ ICP approved for pool${NC}"
echo ""

# Step 5: Execute Swap (ICP -> ICG)
echo -e "${BLUE}═══ STEP 5: Executing Swap (ICP → ICG) ═══${NC}"

# First check pool metadata to know token order
echo -e "${YELLOW}Checking pool token order...${NC}"
POOL_META=$(dfx canister --network "$NETWORK" call "$POOL_CANISTER" metadata 2>&1)
echo "$POOL_META"
echo ""

# Attempt depositFromAndSwap
echo -e "${YELLOW}Calling depositFromAndSwap...${NC}"
SWAP_RESULT=$(dfx canister --network "$NETWORK" call "$POOL_CANISTER" \
    depositFromAndSwap "(record {
        tokenInFee = 10000 : nat;
        amountIn = \"$SWAP_AMOUNT\";
        zeroForOne = true;
        amountOutMinimum = \"0\";
        tokenOutFee = 10000 : nat;
    })" 2>&1)

echo "$SWAP_RESULT"
echo ""

if echo "$SWAP_RESULT" | grep -q "ok"; then
    echo -e "${GREEN}✓ Swap executed successfully${NC}"
else
    echo -e "${RED}✗ Swap failed${NC}"
    echo "$SWAP_RESULT"
fi
echo ""

# Step 6: Check all balances after swap
echo -e "${BLUE}═══ STEP 6: Balances After Swap ═══${NC}"
get_icg_balance "$TEST_PRINCIPAL" "testID ICG wallet"
get_icp_balance "$TEST_PRINCIPAL" "testID ICP wallet"
get_icg_balance "$TREASURY" "Treasury ICG"
get_icg_balance "$POOL_CANISTER" "Pool ICG wallet"
get_pool_unused "$TEST_PRINCIPAL"
echo ""

# Step 7: Analysis
echo -e "${BLUE}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   Analysis                                                ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${CYAN}If you see:${NC}"
echo -e "  • ${GREEN}ICG in your wallet:${NC} Swap completed successfully, no tax issue"
echo -e "  • ${YELLOW}ICG in pool unused balance:${NC} Withdraw step failed (tokens stuck)"
echo -e "  • ${YELLOW}Extra ICG in treasury:${NC} Buy-side tax was applied (5%)"
echo -e "  • ${RED}No ICG anywhere:${NC} Swap or transfer failed completely"
echo ""
