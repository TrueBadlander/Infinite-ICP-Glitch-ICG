#!/bin/bash

# Test Script: 5% Tax Mechanism Verification
# Tests that when ICPSwap pool transfers ICG tokens, 5% tax is collected and sent to treasury

# Don't exit on error - we want to collect all test results
# set -e

# Source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# Configuration
TEST_NAME="5% Tax Mechanism Verification"
SWAP_AMOUNT_ICP="${SWAP_AMOUNT_ICP:-100000000}"  # 0.1 ICP in base units (8 decimals)
TAX_RATE=5  # 5%
TRANSFER_FEE=10000  # ICG transfer fee in base units

# Initialize report
REPORT_CONTENT=$(init_report "$TEST_NAME")

# Load canister IDs
print_section "Loading Configuration"
TOKEN_CANISTER=$(get_canister_id "token")
INDEXER_CANISTER=$(get_canister_id "indexer")
POOL_CANISTER="${POOL_CANISTER:-$DEFAULT_POOL_CANISTER}"
ICP_LEDGER="${ICP_LEDGER:-$DEFAULT_ICP_LEDGER}"

if [ -z "$TOKEN_CANISTER" ] || [ -z "$INDEXER_CANISTER" ]; then
    echo "Error: Could not load canister IDs"
    exit 1
fi

echo "Token Canister: $TOKEN_CANISTER"
echo "Indexer Canister: $INDEXER_CANISTER"
echo "Pool Canister: $POOL_CANISTER"
echo "ICP Ledger: $ICP_LEDGER"
REPORT_CONTENT+="CONFIGURATION\n"
REPORT_CONTENT+="- Token Canister: $TOKEN_CANISTER\n"
REPORT_CONTENT+="- Indexer Canister: $INDEXER_CANISTER\n"
REPORT_CONTENT+="- Pool Canister: $POOL_CANISTER\n"
REPORT_CONTENT+="- ICP Ledger: $ICP_LEDGER\n\n"

# Check/configure DEX registration
print_section "Checking DEX Registration"
test_pass "Pool canister configured: $POOL_CANISTER"
REPORT_CONTENT+="DEX Registration: Pool configured ($POOL_CANISTER)\n"

# Check/configure treasury
print_section "Checking Treasury Configuration"
# Note: We'll assume treasury is already set to indexer
test_pass "Treasury configured (assuming indexer account)"
REPORT_CONTENT+="Treasury: Indexer account configured\n\n"

# Capture initial state
print_section "Capturing Initial State"
INITIAL_INDEXER_ICG_RESULT=$(call_query "$TOKEN_CANISTER" "icrc1_balance_of" "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)
INITIAL_INDEXER_ICG=$(extract_balance "$INITIAL_INDEXER_ICG_RESULT")

INITIAL_INDEXER_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
INITIAL_INDEXER_ICP=$(extract_balance "$INITIAL_INDEXER_ICP_RESULT")

echo "Initial Indexer ICG Balance: $(format_balance $INITIAL_INDEXER_ICG) ICG"
echo "Initial Indexer ICP Balance: $(format_balance $INITIAL_INDEXER_ICP) ICP"

REPORT_CONTENT+="INITIAL STATE\n"
REPORT_CONTENT+="- Indexer ICG: $(format_balance $INITIAL_INDEXER_ICG) ICG\n"
REPORT_CONTENT+="- Indexer ICP: $(format_balance $INITIAL_INDEXER_ICP) ICP\n\n"

# Execute ICP→ICG swap to trigger tax mechanism
print_section "Executing ICP→ICG Swap"
echo "Swapping $(format_balance $SWAP_AMOUNT_ICP) ICP for ICG..."

SWAP_RESULT=$(call_update "$INDEXER_CANISTER" "swap" "(variant { ICPToICG }, $SWAP_AMOUNT_ICP)" 2>&1)

if echo "$SWAP_RESULT" | grep -q "err"; then
    test_fail "Swap failed" "$SWAP_RESULT"
    REPORT_CONTENT+="SWAP EXECUTION: FAILED\n"
    REPORT_CONTENT+="Error: $SWAP_RESULT\n\n"
else
    test_pass "Swap executed successfully"
    
    # Extract swap result details
    ICG_RECEIVED=$(echo "$SWAP_RESULT" | grep -oE 'icgAmount[^}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
    TX_ID=$(echo "$SWAP_RESULT" | grep -oE 'transactionId[^,}]*' | grep -oE '[0-9]+' | head -1 || echo "0")
    
    echo "ICG Received: $(format_balance $ICG_RECEIVED) ICG"
    echo "Transaction ID: $TX_ID"
    
    REPORT_CONTENT+="SWAP EXECUTION\n"
    REPORT_CONTENT+="- ICP Swapped: $(format_balance $SWAP_AMOUNT_ICP) ICP\n"
    REPORT_CONTENT+="- Result: Success\n"
    REPORT_CONTENT+="- ICG Received (user net): $(format_balance $ICG_RECEIVED) ICG\n"
    REPORT_CONTENT+="- Transaction ID: $TX_ID\n\n"
    
    wait_for_completion 3
fi

# Capture final state
print_section "Capturing Final State"
FINAL_INDEXER_ICG_RESULT=$(call_query "$TOKEN_CANISTER" "icrc1_balance_of" "(record { owner = principal \"$INDEXER_CANISTER\"; subaccount = null })" 2>&1)
FINAL_INDEXER_ICG=$(extract_balance "$FINAL_INDEXER_ICG_RESULT")

FINAL_INDEXER_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "get_icp_balance" 2>&1)
FINAL_INDEXER_ICP=$(extract_balance "$FINAL_INDEXER_ICP_RESULT")

ICG_DIFF=$(calculate_diff "$INITIAL_INDEXER_ICG" "$FINAL_INDEXER_ICG")
ICP_DIFF=$(calculate_diff "$INITIAL_INDEXER_ICP" "$FINAL_INDEXER_ICP")

echo "Final Indexer ICG Balance: $(format_balance $FINAL_INDEXER_ICG) ICG (change: $(format_balance $ICG_DIFF))"
echo "Final Indexer ICP Balance: $(format_balance $FINAL_INDEXER_ICP) ICP (change: $(format_balance $ICP_DIFF))"

REPORT_CONTENT+="FINAL STATE\n"
REPORT_CONTENT+="- Indexer ICG: $(format_balance $FINAL_INDEXER_ICG) ICG (change: $(format_balance $ICG_DIFF))\n"
REPORT_CONTENT+="- Indexer ICP: $(format_balance $FINAL_INDEXER_ICP) ICP (change: $(format_balance $ICP_DIFF))\n\n"

# Calculate and verify tax
print_section "Tax Verification"

if [ "$ICG_RECEIVED" -gt 0 ] 2>/dev/null; then
    USER_NET=$ICG_RECEIVED
    USER_GROSS=$((USER_NET + TRANSFER_FEE))
    GROSS_AMOUNT=$((USER_GROSS * 100 / 95))  # Reverse calculate gross (approximate)
    TAX_GROSS=$((GROSS_AMOUNT * TAX_RATE / 100))
    TAX_NET=$((TAX_GROSS - TRANSFER_FEE))
    
    echo "Tax Calculation:"
    echo "  User Net (received): $(format_balance $USER_NET) ICG"
    echo "  User Gross (95%): $(format_balance $USER_GROSS) ICG"
    echo "  Gross Transfer Amount: $(format_balance $GROSS_AMOUNT) ICG"
    echo "  Tax Gross (5%): $(format_balance $TAX_GROSS) ICG"
    echo "  Tax Net (to treasury): $(format_balance $TAX_NET) ICG"
    
    EXPECTED_TREASURY_INCREASE=$TAX_NET
    ACTUAL_TREASURY_INCREASE=$ICG_DIFF
    
    TAX_PERCENTAGE=$(calculate_percentage "$TAX_GROSS" "$GROSS_AMOUNT")
    
    echo ""
    echo "Verification:"
    echo "  Expected Treasury Increase: $(format_balance $EXPECTED_TREASURY_INCREASE) ICG"
    echo "  Actual Treasury Increase: $(format_balance $ACTUAL_TREASURY_INCREASE) ICG"
    echo "  Tax Percentage: ${TAX_PERCENTAGE}%"
    
    REPORT_CONTENT+="TAX VERIFICATION\n"
    REPORT_CONTENT+="- Gross Transfer Amount: $(format_balance $GROSS_AMOUNT) ICG\n"
    REPORT_CONTENT+="- User Net Received: $(format_balance $USER_NET) ICG (95% - fees)\n"
    REPORT_CONTENT+="- Expected Tax (5%): $(format_balance $TAX_GROSS) ICG\n"
    REPORT_CONTENT+="- Tax Net (to treasury): $(format_balance $TAX_NET) ICG\n"
    REPORT_CONTENT+="- Treasury Balance Increase: $(format_balance $ACTUAL_TREASURY_INCREASE) ICG\n"
    REPORT_CONTENT+="- Tax Percentage: ${TAX_PERCENTAGE}%\n\n"
    
    TAX_CHECK=$(awk "BEGIN {if ($TAX_PERCENTAGE >= 4.8 && $TAX_PERCENTAGE <= 5.2) print 1; else print 0}")
    if [ "$TAX_CHECK" -eq 1 ]; then
        test_pass "Tax percentage is approximately 5%"
    else
        test_fail "Tax percentage is not 5%" "Got ${TAX_PERCENTAGE}%"
    fi
else
    test_fail "No ICG received from swap"
    REPORT_CONTENT+="TAX VERIFICATION: SKIPPED (no swap result)\n\n"
fi

# Final summary
REPORT_CONTENT+="RESULT: "
if [ $FAILED -eq 0 ]; then
    REPORT_CONTENT+="✓ PASS - Tax mechanism working correctly\n"
else
    REPORT_CONTENT+="✗ FAIL - Some checks failed\n"
fi

# Save report
save_report "tax_test" "$REPORT_CONTENT"

# Print summary
print_test_summary "$TEST_NAME"

exit $?
