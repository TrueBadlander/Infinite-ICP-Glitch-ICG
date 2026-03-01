#!/bin/bash

# Script to register ICPSwap pool in ICG token's DEX registry
# This allows the pool to withdraw ICG tokens to users after swaps

set -euo pipefail

# Configuration
NETWORK="${NETWORK:-ic}"
ICG_CANISTER="chgyj-pyaaa-aaaap-qruaa-cai"
ICPSWAP_POOL="e6j6y-maaaa-aaaar-qb3uq-cai"

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${BLUE}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   ICPSwap Pool Registration for ICG Token                ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}Configuration:${NC}"
echo "  Network: $NETWORK"
echo "  ICG Token: $ICG_CANISTER"
echo "  ICPSwap Pool: $ICPSWAP_POOL"
echo ""

# Step 1: Check current registration status
echo -e "${YELLOW}[1/4] Checking current registration status...${NC}"
IS_REGISTERED=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
  is_registered_dex_public "(principal \"$ICPSWAP_POOL\")" 2>&1 || true)

if echo "$IS_REGISTERED" | grep -q "true"; then
    echo -e "${GREEN}✓ Pool is already registered${NC}"
    echo ""
    echo -e "${GREEN}The pool is registered. The issue might be elsewhere.${NC}"
    echo "Checking full configuration..."
    dfx canister --network "$NETWORK" call "$ICG_CANISTER" get_config
    exit 0
else
    echo -e "${RED}✗ Pool is NOT registered${NC}"
    echo ""
fi

# Step 2: Show current registered DEXes
echo -e "${YELLOW}[2/4] Current registered DEXes:${NC}"
dfx canister --network "$NETWORK" call "$ICG_CANISTER" get_registered_dexes
echo ""

# Step 3: Register the pool
echo -e "${YELLOW}[3/4] Registering ICPSwap pool...${NC}"
REGISTER_RESULT=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
  admin_add_dex "(principal \"$ICPSWAP_POOL\")" 2>&1)

if echo "$REGISTER_RESULT" | grep -q "true"; then
    echo -e "${GREEN}✓ Pool registered successfully${NC}"
else
    echo -e "${RED}✗ Registration failed${NC}"
    echo "Response: $REGISTER_RESULT"
    exit 1
fi
echo ""

# Step 4: Verify registration
echo -e "${YELLOW}[4/4] Verifying registration...${NC}"
IS_REGISTERED_NOW=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
  is_registered_dex_public "(principal \"$ICPSWAP_POOL\")")

if echo "$IS_REGISTERED_NOW" | grep -q "true"; then
    echo -e "${GREEN}✓ Verification successful - pool is now registered${NC}"
else
    echo -e "${RED}✗ Verification failed - pool still not registered${NC}"
    exit 1
fi
echo ""

# Step 5: Show updated configuration
echo -e "${YELLOW}Updated configuration:${NC}"
dfx canister --network "$NETWORK" call "$ICG_CANISTER" get_config
echo ""

echo -e "${GREEN}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║   ✓ Registration Complete                                ║${NC}"
echo -e "${GREEN}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${BLUE}Next steps:${NC}"
echo "1. The pool can now withdraw ICG tokens to users"
echo "2. Try your swap again - it should complete successfully"
echo "3. If you have stuck tokens, you can now withdraw them"
echo ""
echo -e "${YELLOW}To check pool balance:${NC}"
echo "  dfx canister --network ic call e6j6y-maaaa-aaaar-qb3uq-cai getUserUnusedBalance '(principal \"YOUR_PRINCIPAL\")'"
echo ""
