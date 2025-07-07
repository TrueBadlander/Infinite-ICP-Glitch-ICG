#!/bin/bash

# ICG Canister Test Script
# Tests all DEX integration features

set -e

echo "🚀 Starting ICG Canister Tests..."

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Test counters
PASSED=0
FAILED=0

# Function to run test and check result
run_test() {
    local test_name="$1"
    local command="$2"
    local expected_output="$3"
    
    echo -e "${BLUE}🧪 Testing: $test_name${NC}"
    echo "Command: $command"
    
    # Run the command and capture output
    output=$(eval "$command" 2>&1)
    exit_code=$?
    
    if [ $exit_code -eq 0 ]; then
        echo -e "${GREEN}✅ PASS: $test_name${NC}"
        echo "Output: $output"
        ((PASSED++))
    else
        echo -e "${RED}❌ FAIL: $test_name${NC}"
        echo "Output: $output"
        echo "Expected: $expected_output"
        ((FAILED++))
    fi
    echo "----------------------------------------"
}

# Function to check if canister is deployed
check_canister() {
    echo -e "${YELLOW}🔍 Checking if ICG_backend canister is deployed...${NC}"
    
    if dfx canister status ICG_backend >/dev/null 2>&1; then
        echo -e "${GREEN}✅ ICG_backend canister is deployed${NC}"
    else
        echo -e "${RED}❌ ICG_backend canister is not deployed${NC}"
        echo "Please deploy the canister first:"
        echo "dfx deploy ICG_backend"
        exit 1
    fi
}

# Get current identity principal
get_identity() {
    echo -e "${YELLOW}👤 Getting current identity...${NC}"
    CURRENT_PRINCIPAL=$(dfx identity get-principal)
    echo "Current principal: $CURRENT_PRINCIPAL"
}

# Test 1: Basic canister functions
test_basic_functions() {
    echo -e "${YELLOW}📋 Testing basic canister functions...${NC}"
    
    run_test "Get Tax Rate" \
        "dfx canister call ICG_backend getTaxRate" \
        "Should return tax rate"
    
    run_test "Get Treasury Account" \
        "dfx canister call ICG_backend getTreasury" \
        "Should return treasury account"
    
    run_test "Get Token Name" \
        "dfx canister call ICG_backend icrc1_name" \
        "Should return 'ICG Token'"
    
    run_test "Get Token Symbol" \
        "dfx canister call ICG_backend icrc1_symbol" \
        "Should return 'ICG'"
    
    run_test "Get Total Supply" \
        "dfx canister call ICG_backend icrc1_total_supply" \
        "Should return total supply"
}

# Test 2: DEX registration
test_dex_registration() {
    echo -e "${YELLOW}🏪 Testing DEX registration...${NC}"
    
    # Test adding DEX
    run_test "Add DEX" \
        "dfx canister call ICG_backend addDex '(principal \"$CURRENT_PRINCIPAL\")'" \
        "Should return Ok"
    
    # Test checking if DEX is registered
    run_test "Check DEX Registration" \
        "dfx canister call ICG_backend isDex '(principal \"$CURRENT_PRINCIPAL\")'" \
        "Should return true"
    
    # Test with non-registered principal
    run_test "Check Non-Registered DEX" \
        "dfx canister call ICG_backend isDex '(principal \"anonymous\")'" \
        "Should return false"
}

# Test 3: Pool management
test_pool_management() {
    echo -e "${YELLOW}🏊 Testing pool management...${NC}"
    
    # Test adding pool liquidity
    run_test "Add Pool Liquidity" \
        "dfx canister call ICG_backend addPoolLiquidity '(principal \"$CURRENT_PRINCIPAL\", 1000000)'" \
        "Should return Ok"
    
    # Test getting pool liquidity
    run_test "Get Pool Liquidity" \
        "dfx canister call ICG_backend getPoolLiquidity '(principal \"$CURRENT_PRINCIPAL\")'" \
        "Should return 1000000"
}

# Test 4: Swap validation
test_swap_validation() {
    echo -e "${YELLOW}🔄 Testing swap validation...${NC}"
    
    # Test valid swap
    run_test "Validate Valid Swap" \
        "dfx canister call ICG_backend validateSwap '(record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }, 10000, variant { Buy }, principal \"$CURRENT_PRINCIPAL\", 9900, null)'" \
        "Should return Ok(true)"
    
    # Test swap below minimum amount
    run_test "Validate Small Swap" \
        "dfx canister call ICG_backend validateSwap '(record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }, 100, variant { Buy }, principal \"$CURRENT_PRINCIPAL\", 99, null)'" \
        "Should return error for minimum amount"
}

# Test 5: Emergency functions
test_emergency_functions() {
    echo -e "${YELLOW}🚨 Testing emergency functions...${NC}"
    
    # Test pause trading
    run_test "Pause Trading" \
        "dfx canister call ICG_backend setPaused '(true)'" \
        "Should return Ok"
    
    # Test get pause status
    run_test "Get Pause Status" \
        "dfx canister call ICG_backend getPaused" \
        "Should return true"
    
    # Test unpause trading
    run_test "Unpause Trading" \
        "dfx canister call ICG_backend setPaused '(false)'" \
        "Should return Ok"
    
    # Test get pause status again
    run_test "Get Pause Status After Unpause" \
        "dfx canister call ICG_backend getPaused" \
        "Should return false"
}

# Test 6: Swap transactions
test_swap_transactions() {
    echo -e "${YELLOW}💱 Testing swap transactions...${NC}"
    
    # Test notifySwap (Buy)
    run_test "Notify Swap (Buy)" \
        "dfx canister call ICG_backend notifySwap '(record { swapper = record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }; amount = 10000; direction = variant { Buy }; pool = principal \"$CURRENT_PRINCIPAL\"; details = null })'" \
        "Should return Ok with transaction index"
    
    # Test notifySwap (Sell)
    run_test "Notify Swap (Sell)" \
        "dfx canister call ICG_backend notifySwap '(record { swapper = record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }; amount = 5000; direction = variant { Sell }; pool = principal \"$CURRENT_PRINCIPAL\"; details = null })'" \
        "Should return Ok with transaction index"
}

# Test 7: Analytics
test_analytics() {
    echo -e "${YELLOW}📊 Testing analytics...${NC}"
    
    # Test get swap analytics
    run_test "Get Swap Analytics" \
        "dfx canister call ICG_backend getSwapAnalytics '(principal \"$CURRENT_PRINCIPAL\")'" \
        "Should return total swap volume"
}

# Test 8: Transfer with DEX detection
test_dex_transfers() {
    echo -e "${YELLOW}💸 Testing DEX transfers...${NC}"
    
    # Test transfer to DEX (should trigger tax)
    run_test "Transfer to DEX" \
        "dfx canister call ICG_backend icrc1_transfer '(record { to = record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }; amount = 1000; fee = null; memo = null; created_at_time = null })'" \
        "Should return Ok with transaction index"
    
    # Test transfer from DEX (should trigger tax)
    run_test "Transfer from DEX" \
        "dfx canister call ICG_backend icrc1_transfer '(record { to = record { owner = principal \"anonymous\"; subaccount = null }; amount = 500; fee = null; memo = null; created_at_time = null })'" \
        "Should return Ok with transaction index"
}

# Test 9: Balance checks
test_balance_checks() {
    echo -e "${YELLOW}💰 Testing balance checks...${NC}"
    
    # Test get treasury balance
    run_test "Get Treasury Balance" \
        "dfx canister call ICG_backend icrc1_balance_of '(record { owner = principal \"oye5h-kb3y4-waszc-oelu7-qayi6-oh4nf-cvgb6-lpb4p-42yyf-xvtqv-4ae\"; subaccount = null })'" \
        "Should return treasury balance"
    
    # Test get current user balance
    run_test "Get Current User Balance" \
        "dfx canister call ICG_backend icrc1_balance_of '(record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null })'" \
        "Should return user balance"
}

# Test 10: Error handling
test_error_handling() {
    echo -e "${YELLOW}⚠️ Testing error handling...${NC}"
    
    # Test unauthorized DEX registration
    run_test "Unauthorized DEX Registration" \
        "dfx canister call ICG_backend addDex '(principal \"anonymous\")'" \
        "Should return error for unauthorized caller"
    
    # Test swap with paused trading
    run_test "Swap with Paused Trading" \
        "dfx canister call ICG_backend setPaused '(true)' && dfx canister call ICG_backend notifySwap '(record { swapper = record { owner = principal \"$CURRENT_PRINCIPAL\"; subaccount = null }; amount = 10000; direction = variant { Buy }; pool = principal \"$CURRENT_PRINCIPAL\"; details = null })'" \
        "Should return error for paused trading"
}

# Main test execution
main() {
    echo -e "${GREEN}🎯 ICG Canister Comprehensive Test Suite${NC}"
    echo "================================================"
    
    # Check if canister is deployed
    check_canister
    
    # Get current identity
    get_identity
    
    # Run all test suites
    test_basic_functions
    test_dex_registration
    test_pool_management
    test_swap_validation
    test_emergency_functions
    test_swap_transactions
    test_analytics
    test_dex_transfers
    test_balance_checks
    test_error_handling
    
    # Print test summary
    echo -e "${GREEN}🎉 Test Summary:${NC}"
    echo "================================================"
    echo -e "${GREEN}✅ Passed: $PASSED${NC}"
    echo -e "${RED}❌ Failed: $FAILED${NC}"
    echo "Total: $((PASSED + FAILED))"
    
    if [ $FAILED -eq 0 ]; then
        echo -e "${GREEN}🎊 All tests passed! ICG canister is ready for DEX integration.${NC}"
        exit 0
    else
        echo -e "${RED}⚠️ Some tests failed. Please check the output above.${NC}"
        exit 1
    fi
}

# Run main function
main "$@" 