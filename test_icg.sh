#!/bin/bash

# ICG Token Complete Test Script
# Tests all DEX integration features

set -e

echo "🧪 ICG Token Complete Testing"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Test counters
PASSED=0
FAILED=0

# Test function
test_function() {
    local name="$1"
    local command="$2"
    
    echo -e "${BLUE}🧪 Testing: $name${NC}"
    
    if eval "$command" >/dev/null 2>&1; then
        echo -e "${GREEN}✅ PASS: $name${NC}"
        ((PASSED++))
    else
        echo -e "${RED}❌ FAIL: $name${NC}"
        ((FAILED++))
    fi
}

# Get current identity
CURRENT_PRINCIPAL=$(dfx identity get-principal)

# Test basic functions
test_basic_functions() {
    echo -e "${YELLOW}📋 Testing basic functions...${NC}"
    
    test_function "Get Tax Rate" "dfx canister call ICG_backend getTaxRate"
    test_function "Get Treasury" "dfx canister call ICG_backend getTreasury"
    test_function "Get Token Name" "dfx canister call ICG_backend icrc1_name"
    test_function "Get Token Symbol" "dfx canister call ICG_backend icrc1_symbol"
    test_function "Get Total Supply" "dfx canister call ICG_backend icrc1_total_supply"
}

# Test DEX functions
test_dex_functions() {
    echo -e "${YELLOW}🏪 Testing DEX functions...${NC}"
    
    test_function "Add DEX" "dfx canister call ICG_backend addDex '(principal \"$CURRENT_PRINCIPAL\")'"
    test_function "Check DEX" "dfx canister call ICG_backend isDex '(principal \"$CURRENT_PRINCIPAL\")'"
    test_function "Add Pool Liquidity" "dfx canister call ICG_backend addPoolLiquidity '(principal \"$CURRENT_PRINCIPAL\", 1000000)'"
    test_function "Get Pool Liquidity" "dfx canister call ICG_backend getPoolLiquidity '(principal \"$CURRENT_PRINCIPAL\")'"
}

# Test swap functions
test_swap_functions() {
    echo -e "${YELLOW}💱 Testing swap functions...${NC}"
    
    test_function "Validate Swap" "dfx canister call ICG_backend validateSwap '(record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }, 10000, variant { Buy }, principal \"$CURRENT_PRINCIPAL\", 9900, null)'"
    test_function "Notify Swap Buy" "dfx canister call ICG_backend notifySwap '(record { swapper = record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }; amount = 10000; direction = variant { Buy }; pool = principal \"$CURRENT_PRINCIPAL\"; details = null })'"
    test_function "Notify Swap Sell" "dfx canister call ICG_backend notifySwap '(record { swapper = record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }; amount = 5000; direction = variant { Sell }; pool = principal \"$CURRENT_PRINCIPAL\"; details = null })'"
}

# Test emergency functions
test_emergency_functions() {
    echo -e "${YELLOW}🚨 Testing emergency functions...${NC}"
    
    test_function "Set Paused" "dfx canister call ICG_backend setPaused '(true)'"
    test_function "Get Paused" "dfx canister call ICG_backend getPaused"
    test_function "Set Unpaused" "dfx canister call ICG_backend setPaused '(false)'"
}

# Test transfer functions
test_transfer_functions() {
    echo -e "${YELLOW}💸 Testing transfer functions...${NC}"
    
    test_function "Transfer to DEX" "dfx canister call ICG_backend icrc1_transfer '(record { to = record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }; amount = 1000; fee = null; memo = null; created_at_time = null })'"
    test_function "Get Balance" "dfx canister call ICG_backend icrc1_balance_of '(record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null })'"
}

# Test analytics
test_analytics() {
    echo -e "${YELLOW}📊 Testing analytics...${NC}"
    
    test_function "Get Swap Analytics" "dfx canister call ICG_backend getSwapAnalytics '(principal \"$CURRENT_PRINCIPAL\")'"
}

# Main test execution
main() {
    echo -e "${GREEN}🎯 ICG Token Complete Test Suite${NC}"
    echo "================================================"
    
    test_basic_functions
    test_dex_functions
    test_swap_functions
    test_emergency_functions
    test_transfer_functions
    test_analytics
    
    echo -e "${GREEN}🎉 Test Summary:${NC}"
    echo "✅ Passed: $PASSED"
    echo "❌ Failed: $FAILED"
    echo "Total: $((PASSED + FAILED))"
    
    if [ $FAILED -eq 0 ]; then
        echo -e "${GREEN}🎊 All tests passed! ICG canister is ready for DEX integration.${NC}"
    else
        echo -e "${RED}⚠️ Some tests failed. Please check the deployment.${NC}"
    fi
}

main "$@" 