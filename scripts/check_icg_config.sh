#!/bin/bash

# Script to check ICG token configuration and diagnose swap issues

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
echo -e "${BLUE}║   ICG Token Configuration Check                           ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[1/6] ICG Token Full Configuration:${NC}"
dfx canister --network "$NETWORK" call "$ICG_CANISTER" get_config
echo ""

echo -e "${YELLOW}[2/6] Tax Configuration:${NC}"
dfx canister --network "$NETWORK" call "$ICG_CANISTER" get_tax_config
echo ""

echo -e "${YELLOW}[3/6] Bot Blocking Status:${NC}"
dfx canister --network "$NETWORK" call "$ICG_CANISTER" get_bot_blocking_status
echo ""

echo -e "${YELLOW}[4/6] ICPSwap Pool Registration Status:${NC}"
IS_REGISTERED=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
  is_registered_dex_public "(principal \"$ICPSWAP_POOL\")")

if echo "$IS_REGISTERED" | grep -q "true"; then
    echo -e "${GREEN}✓ ICPSwap pool IS registered${NC}"
else
    echo -e "${RED}✗ ICPSwap pool is NOT registered${NC}"
    echo -e "${RED}  This is why your swaps are failing!${NC}"
fi
echo ""

echo -e "${YELLOW}[5/6] All Registered DEXes:${NC}"
dfx canister --network "$NETWORK" call "$ICG_CANISTER" get_registered_dexes
echo ""

echo -e "${YELLOW}[6/6] Sample Tax Calculation (for 1000 ICG):${NC}"
dfx canister --network "$NETWORK" call "$ICG_CANISTER" calculate_net_amount_after_tax "(1000_00000000)"
echo ""

# Diagnostic summary
echo -e "${BLUE}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   Diagnostic Summary                                      ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""

if echo "$IS_REGISTERED" | grep -q "false"; then
    echo -e "${RED}❌ ISSUE FOUND: Pool not registered${NC}"
    echo ""
    echo "The ICPSwap pool is not registered in the ICG token's DEX registry."
    echo "This causes tokens to get stuck during the withdraw step."
    echo ""
    echo -e "${YELLOW}Solution:${NC}"
    echo "  Run: ./scripts/fix_icpswap_registration.sh"
    echo ""
else
    echo -e "${GREEN}✓ Pool registration OK${NC}"
    echo ""
    echo "The pool is properly registered. If swaps are still failing,"
    echo "the issue might be:"
    echo "  1. Treasury not set (check get_tax_config above)"
    echo "  2. Insufficient balance for tax (check calculate_net_amount_after_tax)"
    echo "  3. Bot blocking enabled for specific operations"
    echo ""
fi
