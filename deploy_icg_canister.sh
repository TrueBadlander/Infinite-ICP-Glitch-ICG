#!/bin/bash

# ICG Canister Deployment Script
# Handles building, deploying, and initial testing

set -e

echo "🚀 Starting ICG Canister Deployment..."

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to check if dfx is installed
check_dfx() {
    echo -e "${YELLOW}🔍 Checking DFX installation...${NC}"
    if ! command -v dfx &> /dev/null; then
        echo -e "${RED}❌ DFX is not installed. Please install DFX first.${NC}"
        echo "Visit: https://internetcomputer.org/docs/current/developer-docs/setup/install/"
        exit 1
    fi
    echo -e "${GREEN}✅ DFX is installed${NC}"
}

# Function to start local replica
start_replica() {
    echo -e "${YELLOW}🔄 Starting local replica...${NC}"
    dfx start --background
    echo -e "${GREEN}✅ Local replica started${NC}"
}

# Function to build canister
build_canister() {
    echo -e "${YELLOW}🔨 Building ICG_backend canister...${NC}"
    dfx build ICG_backend
    echo -e "${GREEN}✅ Canister built successfully${NC}"
}

# Function to deploy canister
deploy_canister() {
    echo -e "${YELLOW}🚀 Deploying ICG_backend canister...${NC}"
    dfx deploy ICG_backend
    echo -e "${GREEN}✅ Canister deployed successfully${NC}"
}

# Function to run basic tests
run_basic_tests() {
    echo -e "${YELLOW}🧪 Running basic tests...${NC}"
    
    # Test basic functions
    echo "Testing basic functions..."
    dfx canister call ICG_backend getTaxRate
    dfx canister call ICG_backend getTreasury
    dfx canister call ICG_backend icrc1_name
    dfx canister call ICG_backend icrc1_symbol
    
    echo -e "${GREEN}✅ Basic tests passed${NC}"
}

# Function to show deployment info
show_deployment_info() {
    echo -e "${GREEN}🎉 Deployment Complete!${NC}"
    echo "================================================"
    echo -e "${BLUE}Canister ID:${NC}"
    dfx canister id ICG_backend
    
    echo -e "${BLUE}Candid Interface:${NC}"
    dfx canister call ICG_backend icrc1_metadata
    
    echo -e "${BLUE}Next Steps:${NC}"
    echo "1. Run comprehensive tests: ./test_icg_canister.sh"
    echo "2. Register DEX principals: dfx canister call ICG_backend addDex '(principal \"DEX_PRINCIPAL\")'"
    echo "3. Add pool liquidity: dfx canister call ICG_backend addPoolLiquidity '(principal \"POOL_PRINCIPAL\", 1000000)'"
    echo "4. Test swap transactions: dfx canister call ICG_backend notifySwap '(...)'"
}

# Main deployment function
main() {
    echo -e "${GREEN}🎯 ICG Canister Deployment Script${NC}"
    echo "================================================"
    
    # Check prerequisites
    check_dfx
    
    # Start replica
    start_replica
    
    # Build canister
    build_canister
    
    # Deploy canister
    deploy_canister
    
    # Run basic tests
    run_basic_tests
    
    # Show deployment info
    show_deployment_info
    
    echo -e "${GREEN}🎊 Deployment completed successfully!${NC}"
}

# Run main function
main "$@" 