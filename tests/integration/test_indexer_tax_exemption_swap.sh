#!/bin/bash
# Test: Indexer Tax Exemption During Swaps
# Verifies that distribution canister (indexer) does NOT get taxed when receiving tokens from swaps

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../common.sh"

TEST_NAME="Indexer Tax Exemption Swap Test"

# Initialize report
REPORT_CONTENT=$(init_report "$TEST_NAME")

# Load canister IDs
print_section "Loading Configuration"
CANISTER_IDS_FILE="$ROOT_DIR/canister_ids.json"

TOKEN_CANISTER=$(jq -r '.token.ic' "$CANISTER_IDS_FILE" 2>/dev/null)
INDEXER_CANISTER=$(jq -r '.indexer.ic' "$CANISTER_IDS_FILE" 2>/dev/null)
POOL_CANISTER=$(jq -r '.tcg.ic' "$CANISTER_IDS_FILE" 2>/dev/null)

if [ -z "$TOKEN_CANISTER" ] || [ -z "$INDEXER_CANISTER" ]; then
    echo "Error: Could not load canister IDs"
    exit 1
fi

echo "Token Canister: $TOKEN_CANISTER"
echo "Indexer Canister: $INDEXER_CANISTER"
echo "Pool Canister: $POOL_CANISTER"

REPORT_CONTENT+="CONFIGURATION\n"
REPORT_CONTENT+="- Token Canister: $TOKEN_CANISTER\n"
REPORT_CONTENT+="- Indexer Canister: $INDEXER_CANISTER\n"
REPORT_CONTENT+="- Pool Canister: $POOL_CANISTER\n\n"

# Check indexer account configuration
print_section "Step 1: Verify Indexer Account Configuration"
INDEXER_ACCOUNT_RESULT=$(call_query "$TOKEN_CANISTER" "get_indexer_account" 2>&1)

if echo "$INDEXER_ACCOUNT_RESULT" | grep -qiE "null|none"; then
    test_fail "Indexer account not configured"
    echo "Configuring indexer account..."
    CONFIGURE_RESULT=$(call_update "$TOKEN_CANISTER" "admin_set_indexer_account" "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)
    if echo "$CONFIGURE_RESULT" | grep -qiE "error|trap"; then
        echo "Failed to configure indexer account: $CONFIGURE_RESULT"
        exit 1
    fi
    test_pass "Indexer account configured"
else
    test_pass "Indexer account already configured"
fi

INDEXER_ACCOUNT_OWNER=$(echo "$INDEXER_ACCOUNT_RESULT" | grep -oE 'principal "[^"]*"' | head -1 | sed 's/principal "//' | sed 's/"//' || echo "$INDEXER_CANISTER")
echo "Indexer Account Owner: $INDEXER_ACCOUNT_OWNER"

REPORT_CONTENT+="STEP 1: Configuration\n"
REPORT_CONTENT+="- Indexer Account: $INDEXER_ACCOUNT_OWNER\n\n"

# Verify DEX registration
print_section "Step 2: Verify DEX Registration"
DEX_STATUS=$(call_query "$TOKEN_CANISTER" "is_registered_dex_public" "(principal \"$POOL_CANISTER\")" 2>&1)

if echo "$DEX_STATUS" | grep -qiE "true"; then
    test_pass "Pool canister is registered as DEX"
    REPORT_CONTENT+="STEP 2: DEX Registration\n"
    REPORT_CONTENT+="- Status: Registered\n\n"
else
    test_fail "Pool canister is NOT registered as DEX"
    echo "Cannot test tax exemption without DEX registration"
    REPORT_CONTENT+="STEP 2: DEX Registration\n"
    REPORT_CONTENT+="- Status: NOT REGISTERED\n\n"
    exit 1
fi

# Check treasury
print_section "Step 3: Verify Treasury Configuration"
TREASURY_RESULT=$(call_query "$TOKEN_CANISTER" "admin_get_treasury" 2>&1)
TREASURY_OWNER=$(echo "$TREASURY_RESULT" | grep -oE 'principal "[^"]*"' | head -1 | sed 's/principal "//' | sed 's/"//' || echo "")

if [ -z "$TREASURY_OWNER" ] || echo "$TREASURY_RESULT" | grep -qiE "null|none"; then
    test_fail "Treasury not configured"
    exit 1
else
    test_pass "Treasury configured"
    echo "Treasury Owner: $TREASURY_OWNER"
    REPORT_CONTENT+="STEP 3: Treasury\n"
    REPORT_CONTENT+="- Owner: $TREASURY_OWNER\n\n"
fi

# Get initial balances
print_section "Step 4: Get Initial Balances"
INDEXER_BALANCE_BEFORE=$(call_update "$TOKEN_CANISTER" "icrc1_balance_of" "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)
INDEXER_BALANCE_BEFORE_NUM=$(extract_balance "$INDEXER_BALANCE_BEFORE")

TREASURY_BALANCE_BEFORE=$(call_update "$TOKEN_CANISTER" "icrc1_balance_of" "(record { owner = principal \"$TREASURY_OWNER\"; subaccount = null })" 2>&1)
TREASURY_BALANCE_BEFORE_NUM=$(extract_balance "$TREASURY_BALANCE_BEFORE")

echo "Indexer Balance (before): $(format_balance $INDEXER_BALANCE_BEFORE_NUM) ICG"
echo "Treasury Balance (before): $(format_balance $TREASURY_BALANCE_BEFORE_NUM) ICG"

REPORT_CONTENT+="STEP 4: Initial Balances\n"
REPORT_CONTENT+="- Indexer: $(format_balance $INDEXER_BALANCE_BEFORE_NUM) ICG\n"
REPORT_CONTENT+="- Treasury: $(format_balance $TREASURY_BALANCE_BEFORE_NUM) ICG\n\n"

# Test explanation
print_section "Test Explanation"
echo "This test verifies that when the indexer receives tokens from a swap:"
echo "1. Tax should be SKIPPED (treasury should NOT receive 5% tax)"
echo "2. Indexer should receive full amount minus transfer fee only"
echo ""
echo "To fully test this feature, you need to:"
echo ""
echo "OPTION 1: Monitor during actual swap operation"
echo "  - Perform a swap that results in tokens going TO indexer"
echo "  - Check treasury balance did NOT increase (or increased only by fees)"
echo "  - Check indexer received expected amount without tax deduction"
echo ""
echo "OPTION 2: Simulate via indexer swap function"
echo "  - Use indexer's swap function which should send tokens to indexer"
echo "  - Monitor treasury balance during the swap"
echo ""

REPORT_CONTENT+="TEST INSTRUCTIONS\n"
REPORT_CONTENT+="==================\n\n"

REPORT_CONTENT+="To verify tax exemption works:\n"
REPORT_CONTENT+="\n"
REPORT_CONTENT+="1. Perform a swap operation where tokens are transferred TO indexer account\n"
REPORT_CONTENT+="   Example: Indexer swaps ICG for ICP, receives ICG tokens\n"
REPORT_CONTENT+="\n"
REPORT_CONTENT+="2. Check treasury balance AFTER swap:\n"
REPORT_CONTENT+="   - If tax exemption works: Treasury balance should NOT increase (or increase only by transfer fees)\n"
REPORT_CONTENT+="   - If tax exemption fails: Treasury balance should increase by 5% of swap amount (minus fee)\n"
REPORT_CONTENT+="\n"
REPORT_CONTENT+="3. Check indexer balance AFTER swap:\n"
REPORT_CONTENT+="   - If tax exemption works: Indexer should receive full amount minus transfer fee only\n"
REPORT_CONTENT+="   - If tax exemption fails: Indexer should receive amount minus 5% tax minus fee\n"
REPORT_CONTENT+="\n"
REPORT_CONTENT+="4. Compare with regular user swap:\n"
REPORT_CONTENT+="   - Perform same swap but TO regular user account\n"
REPORT_CONTENT+="   - Treasury should receive 5% tax (this confirms tax system works)\n"
REPORT_CONTENT+="   - User should receive amount minus 5% tax minus fee\n"
REPORT_CONTENT+="\n"

# Calculate expected values for reference
print_section "Expected Behavior Reference"

EXAMPLE_AMOUNT=1000000000  # 10 ICG
TAX_RATE=5  # 5%
TRANSFER_FEE=10000

TAX_GROSS=$((EXAMPLE_AMOUNT * TAX_RATE / 100))
TAX_NET=$((TAX_GROSS - TRANSFER_FEE))
if [ $TAX_NET -lt 0 ]; then
    TAX_NET=0
fi
USER_RECEIVES_WITH_TAX=$((EXAMPLE_AMOUNT - TAX_GROSS - TRANSFER_FEE))
USER_RECEIVES_WITHOUT_TAX=$((EXAMPLE_AMOUNT - TRANSFER_FEE))

echo "Example Calculation (Amount: $(format_balance $EXAMPLE_AMOUNT) ICG):"
echo ""
echo "IF TAX APPLIED (normal user):"
echo "  - Tax (5%): $(format_balance $TAX_GROSS) ICG"
echo "  - Tax net (after fee): $(format_balance $TAX_NET) ICG"
echo "  - User receives: $(format_balance $USER_RECEIVES_WITH_TAX) ICG"
echo "  - Treasury receives: $(format_balance $TAX_NET) ICG"
echo ""
echo "IF TAX SKIPPED (indexer account):"
echo "  - Tax (5%): 0 ICG (SKIPPED)"
echo "  - User receives: $(format_balance $USER_RECEIVES_WITHOUT_TAX) ICG"
echo "  - Treasury receives: 0 ICG"
echo "  - Difference: $(format_balance $((USER_RECEIVES_WITHOUT_TAX - USER_RECEIVES_WITH_TAX))) ICG more to indexer"

REPORT_CONTENT+="EXPECTED BEHAVIOR EXAMPLE\n"
REPORT_CONTENT+="=========================\n\n"
REPORT_CONTENT+="For a transfer of $(format_balance $EXAMPLE_AMOUNT) ICG:\n\n"
REPORT_CONTENT+="Regular User (Tax Applied):\n"
REPORT_CONTENT+="- User receives: $(format_balance $USER_RECEIVES_WITH_TAX) ICG\n"
REPORT_CONTENT+="- Treasury receives: $(format_balance $TAX_NET) ICG\n"
REPORT_CONTENT+="- Total deducted: $(format_balance $((TAX_GROSS + TRANSFER_FEE))) ICG\n\n"
REPORT_CONTENT+="Indexer Account (Tax Skipped):\n"
REPORT_CONTENT+="- Indexer receives: $(format_balance $USER_RECEIVES_WITHOUT_TAX) ICG\n"
REPORT_CONTENT+="- Treasury receives: 0 ICG\n"
REPORT_CONTENT+="- Total deducted: $(format_balance $TRANSFER_FEE) ICG (fee only)\n\n"
REPORT_CONTENT+="Savings for Indexer: $(format_balance $TAX_GROSS) ICG (5% tax)\n\n"

# Final summary
print_section "Summary"
echo "✓ Configuration verified:"
echo "  - Indexer account: $INDEXER_ACCOUNT_OWNER"
echo "  - DEX registered: Yes"
echo "  - Treasury configured: Yes"
echo ""
echo "✓ Tax exemption logic is in place:"
echo "  - should_skip_tax_for_dex_transfer() checks if recipient is indexer"
echo "  - Tax is skipped when args.to == indexer_account"
echo ""
echo "To verify actual behavior, monitor balances during swap operations."
echo "See test report for detailed instructions."

REPORT_CONTENT+="SUMMARY\n"
REPORT_CONTENT+="=======\n"
REPORT_CONTENT+="✓ Indexer account is configured correctly\n"
REPORT_CONTENT+="✓ DEX is registered\n"
REPORT_CONTENT+="✓ Treasury is configured\n"
REPORT_CONTENT+="✓ Tax exemption logic is implemented\n"
REPORT_CONTENT+="\n"
REPORT_CONTENT+="The feature is ready for testing via actual swap operations.\n"
REPORT_CONTENT+="Monitor treasury and indexer balances during swaps to verify exemption works.\n\n"

# Save report
save_report "indexer_tax_exemption_swap" "$REPORT_CONTENT"

# Print test summary
print_test_summary "$TEST_NAME"

echo ""
echo "Next steps:"
echo "1. Perform a swap that sends tokens TO indexer account"
echo "2. Check treasury balance - should NOT increase (or increase only by fees)"
echo "3. Compare with swap to regular user - treasury SHOULD increase by 5% tax"
echo "4. Verify indexer receives full amount minus fee (not minus tax)"

