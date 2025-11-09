#!/bin/bash

# Setup Script: Canister Configuration Setup
# This script verifies and configures the token and indexer canisters for testing/production
# It registers DEX, sets treasury, and configures swap settings

# Source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# Configuration
TEST_NAME="Canister Configuration Setup"
SWAP_THRESHOLD="${SWAP_THRESHOLD:-1000000000}"  # 10 ICG default
SWAP_INTERVAL="${SWAP_INTERVAL:-3}"  # 3 minutes default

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
REPORT_CONTENT+="- ICP Ledger: $ICP_LEDGER\n"
REPORT_CONTENT+="- Swap Threshold: $(format_balance $SWAP_THRESHOLD) ICG\n"
REPORT_CONTENT+="- Swap Interval: $SWAP_INTERVAL minutes\n\n"

# Verify canisters are accessible
print_section "Verifying Canister Accessibility"

TOKEN_CHECK=$(call_query "$TOKEN_CANISTER" "icrc1_name" 2>&1)
if echo "$TOKEN_CHECK" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Token canister not accessible" "$TOKEN_CHECK"
    REPORT_CONTENT+="Token Canister: Not accessible\n"
else
    test_pass "Token canister is accessible"
    REPORT_CONTENT+="✓ Token Canister: Configured\n"
fi

INDEXER_CHECK=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
if echo "$INDEXER_CHECK" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Indexer canister not accessible" "$INDEXER_CHECK"
    REPORT_CONTENT+="Indexer Canister: Not accessible\n"
else
    test_pass "Indexer canister is accessible"
    REPORT_CONTENT+="✓ Indexer Canister: Configured\n"
fi

REPORT_CONTENT+="\n"

# Configure Indexer Canister
print_section "Configuring Indexer Canister"

echo "Setting token canister on indexer..."
SET_TOKEN_RESULT=$(call_update "$INDEXER_CANISTER" "admin_set_token" "(principal \"$TOKEN_CANISTER\")" 2>&1)
if echo "$SET_TOKEN_RESULT" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Failed to set token canister" "$SET_TOKEN_RESULT"
    REPORT_CONTENT+="✗ Token Canister: Failed to set\n"
else
    test_pass "Token canister set on indexer"
    REPORT_CONTENT+="✓ Indexer Token: Verified\n"
fi

echo "Setting pool canister on indexer..."
SET_POOL_RESULT=$(call_update "$INDEXER_CANISTER" "admin_set_pool_canister" "(principal \"$POOL_CANISTER\")" 2>&1)
if echo "$SET_POOL_RESULT" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Failed to set pool canister" "$SET_POOL_RESULT"
    REPORT_CONTENT+="✗ Pool Canister: Failed to set\n"
else
    test_pass "Pool canister set on indexer"
    REPORT_CONTENT+="✓ Pool Canister: Configured\n"
fi

echo "Setting ICP canister on indexer..."
SET_ICP_RESULT=$(call_update "$INDEXER_CANISTER" "admin_set_icp_canister" "(principal \"$ICP_LEDGER\")" 2>&1)
if echo "$SET_ICP_RESULT" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Failed to set ICP canister" "$SET_ICP_RESULT"
    REPORT_CONTENT+="✗ ICP Canister: Failed to set\n"
else
    test_pass "ICP canister set on indexer"
    REPORT_CONTENT+="✓ ICP Canister: Configured\n"
fi

echo "Configuring swap settings..."
CONFIGURE_SWAP_RESULT=$(call_update "$INDEXER_CANISTER" "admin_configure_swap" "(
    principal \"$POOL_CANISTER\",
    principal \"$ICP_LEDGER\",
    $SWAP_THRESHOLD,
    $SWAP_INTERVAL
)" 2>&1)
if echo "$CONFIGURE_SWAP_RESULT" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Failed to configure swap settings" "$CONFIGURE_SWAP_RESULT"
    REPORT_CONTENT+="✗ Swap Configuration: Failed\n"
else
    test_pass "Swap settings configured"
    REPORT_CONTENT+="✓ Swap Configuration: Updated\n"
fi

REPORT_CONTENT+="\n"

# Configure Token Canister
print_section "Configuring Token Canister"

echo "Registering pool as DEX..."
REGISTER_DEX_RESULT=$(call_update "$TOKEN_CANISTER" "admin_add_dex" "(principal \"$POOL_CANISTER\")" 2>&1)
if echo "$REGISTER_DEX_RESULT" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Failed to register DEX" "$REGISTER_DEX_RESULT"
    REPORT_CONTENT+="✗ DEX Registration: Failed\n"
else
    test_pass "Pool registered as DEX"
    REPORT_CONTENT+="✓ DEX Registration: Success\n"
fi

echo "Setting treasury to indexer account..."
SET_TREASURY_RESULT=$(call_update "$TOKEN_CANISTER" "admin_set_treasury" "(record {
    owner = principal \"$INDEXER_CANISTER\";
    subaccount = null;
})" 2>&1)


if echo "$SET_TREASURY_RESULT" | grep -qiE "error|trap|unauthorized"; then
    test_fail "Failed to set treasury" "$SET_TREASURY_RESULT"
    REPORT_CONTENT+="✗ Treasury: Failed to set\n"
else
    test_pass "Treasury set to indexer account"
    REPORT_CONTENT+="✓ Treasury: Set to indexer account\n"
fi

REPORT_CONTENT+="\n"

# Verification
print_section "Verification"

echo "Verifying DEX registration..."
DEX_CHECK=$(call_query "$TOKEN_CANISTER" "is_registered_dex_public" "(principal \"$POOL_CANISTER\")" 2>&1)
if echo "$DEX_CHECK" | grep -q "true"; then
    test_pass "DEX registration verified"
    REPORT_CONTENT+="✓ DEX Verification: Confirmed\n"
else
    test_fail "DEX not registered" "$DEX_CHECK"
    REPORT_CONTENT+="✗ DEX Verification: Failed\n"
fi

echo "Verifying treasury configuration..."
TREASURY_CHECK=$(call_query "$TOKEN_CANISTER" "get_treasury" 2>&1)
if echo "$TREASURY_CHECK" | grep -q "$INDEXER_CANISTER"; then
    test_pass "Treasury configuration verified"
    REPORT_CONTENT+="✓ Treasury Verification: Confirmed\n"
else
    test_fail "Treasury not set correctly" "$TREASURY_CHECK"
    REPORT_CONTENT+="✗ Treasury Verification: Failed\n"
fi

echo "Verifying indexer status..."
INDEXER_STATUS=$(call_query "$INDEXER_CANISTER" "status" 2>&1)
if echo "$INDEXER_STATUS" | grep -q "$TOKEN_CANISTER"; then
    test_pass "Indexer token configuration verified"
    REPORT_CONTENT+="✓ Indexer Token: Verified\n"
else
    test_fail "Indexer token not configured" "$INDEXER_STATUS"
    REPORT_CONTENT+="✗ Indexer Token: Failed\n"
fi

REPORT_CONTENT+="\n"

# Final summary
REPORT_CONTENT+="RESULT: "
if [ $FAILED -eq 0 ]; then
    REPORT_CONTENT+="✓ PASS - Setup completed successfully\n"
else
    REPORT_CONTENT+="✗ FAIL - Some configurations failed\n"
fi

# Save report
save_report "setup_canisters" "$REPORT_CONTENT"

# Print summary
print_test_summary "$TEST_NAME"

exit $?





