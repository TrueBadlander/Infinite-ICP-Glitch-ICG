#!/bin/bash

# Quick diagnostic to check for stuck tokens and verify tax collection

set -euo pipefail

NETWORK="${NETWORK:-ic}"
ICG_CANISTER="chgyj-pyaaa-aaaap-qruaa-cai"
POOL_CANISTER="e6j6y-maaaa-aaaar-qb3uq-cai"
INDEXER_CANISTER="udbuc-haaaa-aaaap-qqgkq-cai"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

echo -e "${BLUE}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   ICPSwap Tax & Balance Diagnostic                       ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""

# Get user's principal
if [ $# -eq 0 ]; then
    echo -e "${YELLOW}Usage: $0 <your-principal>${NC}"
    echo ""
    echo "Example:"
    echo "  $0 \$(dfx identity get-principal)"
    echo ""
    echo "Or provide a specific principal:"
    echo "  $0 abc12-defgh-ijklm-nopqr-stuvw-xyzab-cdefg-hijkl-mnopq-rstuv-wae"
    exit 1
fi

USER_PRINCIPAL="$1"

echo -e "${BLUE}Checking for principal:${NC} $USER_PRINCIPAL"
echo ""

# Check pool unused balance
echo -e "${YELLOW}[1/4] Checking pool unused balance...${NC}"
UNUSED=$(dfx canister --network "$NETWORK" call "$POOL_CANISTER" \
  getUserUnusedBalance "(principal \"$USER_PRINCIPAL\")" 2>&1 || echo "Error")

echo "$UNUSED"

if echo "$UNUSED" | grep -q "balance0.*0.*balance1.*0"; then
    echo -e "${GREEN}✓ No tokens stuck in pool${NC}"
elif echo "$UNUSED" | grep -q "balance1"; then
    echo -e "${RED}⚠ You have ICG tokens in the pool's internal balance!${NC}"
    echo -e "${YELLOW}  You can withdraw these using pool.withdraw()${NC}"
fi
echo ""

# Check user's ICG balance
echo -e "${YELLOW}[2/4] Checking your ICG wallet balance...${NC}"
USER_BALANCE=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
  icrc1_balance_of "(record { owner = principal \"$USER_PRINCIPAL\"; subaccount = null })" 2>&1)

echo "Balance: $USER_BALANCE"
echo ""

# Check treasury balance (where the 5% tax goes)
echo -e "${YELLOW}[3/4] Checking treasury (indexer) balance...${NC}"
TREASURY_BALANCE=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
  icrc1_balance_of "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)

echo "Treasury balance: $TREASURY_BALANCE"
echo -e "${BLUE}Note: This is where the 5% buy-side tax is collected${NC}"
echo ""

# Check tax configuration
echo -e "${YELLOW}[4/4] Tax configuration:${NC}"
TAX_INFO=$(dfx canister --network "$NETWORK" call "$ICG_CANISTER" \
  calculate_net_amount_after_tax "(100_00000000)" 2>&1)

echo "$TAX_INFO"
echo ""

# Analysis
echo -e "${BLUE}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   Analysis                                                ║${NC}"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""

if echo "$UNUSED" | grep -q "balance1.*[1-9]"; then
    echo -e "${RED}❌ ISSUE: Tokens stuck in pool${NC}"
    echo ""
    echo "You have ICG tokens in the pool's internal balance."
    echo "This suggests a failed withdraw operation."
    echo ""
    echo -e "${YELLOW}To recover:${NC}"
    echo "  1. Make sure the pool is registered (should be already)"
    echo "  2. Call pool.withdraw() to retrieve your ICG"
    echo ""
else
    echo -e "${GREEN}✓ No stuck tokens detected${NC}"
    echo ""
    echo -e "${YELLOW}If you swapped but received less ICG than expected:${NC}"
    echo ""
    echo "This is likely due to the 5% BUY-SIDE TAX:"
    echo "  • Pool sends: 100 ICG"
    echo "  • You receive: 95 ICG (95%)"
    echo "  • Treasury gets: 5 ICG (5% tax)"
    echo ""
    echo "The 'missing' tokens are not lost - they were sent to the"
    echo "treasury as part of the tax collection system."
    echo ""
    echo -e "${BLUE}Solutions:${NC}"
    echo "  1. Disable tax: dfx canister call $ICG_CANISTER admin_remove_treasury"
    echo "  2. Modify token contract to exclude pool→user transfers from tax"
    echo "  3. Update ICPSwap UI to show post-tax amounts in quotes"
    echo ""
fi

echo -e "${BLUE}For more details, see:${NC}"
echo "  - ICPSWAP_TAX_MISMATCH_ANALYSIS.md"
echo "  - ICPSWAP_STUCK_TOKENS_FIX.md"
echo ""
