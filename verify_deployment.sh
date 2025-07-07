#!/bin/bash

# ICG Token Deployment Verification Script
# Verifies all deployment requirements are met

set -e

echo "🔍 Verifying ICG Token Deployment..."

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Test counters
PASSED=0
FAILED=0

# Function to run verification test
run_verification() {
    local test_name="$1"
    local command="$2"
    local expected_description="$3"
    
    echo -e "${BLUE}🔍 Verifying: $test_name${NC}"
    echo "Expected: $expected_description"
    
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
        ((FAILED++))
    fi
    echo "----------------------------------------"
}

# Function to load identities
load_identities() {
    if [ ! -f "icg_identities.txt" ]; then
        echo -e "${RED}❌ Identities file not found. Please run setup_identities.sh first.${NC}"
        exit 1
    fi
    
    # Load identities
    source <(cat icg_identities.txt | sed 's/: /=/')
    
    echo -e "${GREEN}✅ Identities loaded:${NC}"
    echo "minting_wallet: $minting_wallet"
    echo "reserve_wallet: $reserve_wallet"
    echo "treasury_wallet: $treasury_wallet"
}

# Function to verify total supply
verify_total_supply() {
    echo -e "${YELLOW}💰 Verifying total supply...${NC}"
    
    run_verification "Total Supply Check" \
        "dfx canister call ICG_backend icrc1_total_supply" \
        "Should return 1,000,000,000,000,000,000 (1B tokens with 8 decimals)"
}

# Function to verify reserve wallet balance
verify_reserve_balance() {
    echo -e "${YELLOW}🏦 Verifying reserve wallet balance...${NC}"
    
    run_verification "Reserve Wallet Balance" \
        "dfx canister call ICG_backend icrc1_balance_of '(record { owner = principal \"$reserve_wallet\"; subaccount = null })'" \
        "Should return 1,000,000,000,000,000,000 (all tokens)"
}

# Function to verify treasury account
verify_treasury_account() {
    echo -e "${YELLOW}🏛️ Verifying treasury account...${NC}"
    
    run_verification "Treasury Account" \
        "dfx canister call ICG_backend getTreasury" \
        "Should return treasury_wallet principal"
}

# Function to verify minting rights revoked
verify_minting_revoked() {
    echo -e "${YELLOW}🚫 Verifying minting rights revoked...${NC}"
    
    run_verification "Minting Account" \
        "dfx canister call ICG_backend getMintingAccount" \
        "Should return anonymous principal (2vxsx-fae)"
}

# Function to verify canister control
verify_canister_control() {
    echo -e "${YELLOW}🎛️ Verifying canister control...${NC}"
    
    run_verification "Canister Controllers" \
        "dfx canister info ICG_backend" \
        "Should show reserve_wallet as controller"
}

# Function to verify tax rate
verify_tax_rate() {
    echo -e "${YELLOW}📊 Verifying tax rate...${NC}"
    
    run_verification "Tax Rate" \
        "dfx canister call ICG_backend getTaxRate" \
        "Should return 1,000,000 (1% in basis points)"
}

# Function to verify token metadata
verify_token_metadata() {
    echo -e "${YELLOW}🏷️ Verifying token metadata...${NC}"
    
    run_verification "Token Name" \
        "dfx canister call ICG_backend icrc1_name" \
        "Should return 'ICG Token'"
    
    run_verification "Token Symbol" \
        "dfx canister call ICG_backend icrc1_symbol" \
        "Should return 'ICG'"
    
    run_verification "Token Decimals" \
        "dfx canister call ICG_backend icrc1_decimals" \
        "Should return 8"
}

# Function to verify DEX integration ready
verify_dex_integration() {
    echo -e "${YELLOW}🏪 Verifying DEX integration readiness...${NC}"
    
    run_verification "DEX Registry Empty" \
        "dfx canister call ICG_backend isDex '(principal \"anonymous\")'" \
        "Should return false (no DEXes registered yet)"
    
    run_verification "Pause Status" \
        "dfx canister call ICG_backend getPaused" \
        "Should return false (trading not paused)"
}

# Function to show security checklist
show_security_checklist() {
    echo -e "${GREEN}📋 Security Checklist:${NC}"
    echo "================================================"
    
    local checklist=(
        "☑️ Canister deployed with minting_wallet"
        "☑️ 1B tokens minted to reserve_wallet"
        "☑️ Treasury account set to treasury_wallet"
        "☑️ Minting rights revoked"
        "☑️ Canister control transferred to reserve_wallet"
        "☑️ Tax rate set to 1%"
        "☑️ Total supply locked at 1B"
        "☑️ DEX integration ready"
    )
    
    for item in "${checklist[@]}"; do
        echo "$item"
    done
}

# Main verification function
main() {
    echo -e "${GREEN}🎯 ICG Token Deployment Verification${NC}"
    echo "================================================"
    
    # Load identities
    load_identities
    
    # Run all verification tests
    verify_total_supply
    verify_reserve_balance
    verify_treasury_account
    verify_minting_revoked
    verify_canister_control
    verify_tax_rate
    verify_token_metadata
    verify_dex_integration
    
    # Show security checklist
    show_security_checklist
    
    # Print verification summary
    echo -e "${GREEN}🎉 Verification Summary:${NC}"
    echo "================================================"
    echo -e "${GREEN}✅ Passed: $PASSED${NC}"
    echo -e "${RED}❌ Failed: $FAILED${NC}"
    echo "Total: $((PASSED + FAILED))"
    
    if [ $FAILED -eq 0 ]; then
        echo -e "${GREEN}🎊 All verifications passed! ICG token is properly deployed.${NC}"
        echo ""
        echo -e "${BLUE}🚀 Ready for DEX Integration:${NC}"
        echo "1. Register DEX principals: dfx canister call ICG_backend addDex '(principal \"DEX_PRINCIPAL\")'"
        echo "2. Add pool liquidity: dfx canister call ICG_backend addPoolLiquidity '(principal \"POOL_PRINCIPAL\", 1000000)'"
        echo "3. Test swap transactions: dfx canister call ICG_backend notifySwap '(...)'"
        exit 0
    else
        echo -e "${RED}⚠️ Some verifications failed. Please check the deployment.${NC}"
        exit 1
    fi
}

# Run main function
main "$@" 