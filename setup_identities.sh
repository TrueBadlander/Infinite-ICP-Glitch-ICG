#!/bin/bash

# ICG Token Identity Setup Script
# Creates 3 identities for proper token deployment

set -e

echo "🔐 Setting up ICG Token Identities..."

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to create identity
create_identity() {
    local identity_name="$1"
    local description="$2"
    
    echo -e "${YELLOW}🔑 Creating identity: $identity_name ($description)${NC}"
    
    # Create identity
    dfx identity new "$identity_name" --disable-encryption
    
    # Get principal
    dfx identity use "$identity_name"
    local principal=$(dfx identity get-principal)
    
    echo -e "${GREEN}✅ Created $identity_name: $principal${NC}"
    
    # Save to file for reference
    echo "$identity_name: $principal" >> icg_identities.txt
    
    return 0
}

# Function to show identity info
show_identity_info() {
    local identity_name="$1"
    dfx identity use "$identity_name"
    local principal=$(dfx identity get-principal)
    echo -e "${BLUE}$identity_name Principal: $principal${NC}"
}

# Main setup function
main() {
    echo -e "${GREEN}🎯 ICG Token Identity Setup${NC}"
    echo "================================================"
    
    # Check if identities already exist
    if [ -f "icg_identities.txt" ]; then
        echo -e "${YELLOW}⚠️ Identities already exist. Checking...${NC}"
        cat icg_identities.txt
        echo ""
        read -p "Do you want to recreate identities? (y/N): " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            rm icg_identities.txt
        else
            echo -e "${GREEN}Using existing identities.${NC}"
            return 0
        fi
    fi
    
    # Create minting_wallet (for minting only once)
    create_identity "minting_wallet" "For initial minting only"
    
    # Create reserve_wallet (will own and control the canister)
    create_identity "reserve_wallet" "Will own and control the canister"
    
    # Create treasury_wallet (will receive tax rewards)
    create_identity "treasury_wallet" "Will receive tax rewards"
    
    echo -e "${GREEN}🎉 Identity Setup Complete!${NC}"
    echo "================================================"
    echo -e "${BLUE}Identity Summary:${NC}"
    cat icg_identities.txt
    
    echo ""
    echo -e "${YELLOW}📋 Next Steps:${NC}"
    echo "1. Deploy canister with minting_wallet"
    echo "2. Mint 1B tokens to reserve_wallet"
    echo "3. Set treasury_wallet as treasury account"
    echo "4. Revoke minting rights"
    echo "5. Transfer canister control to reserve_wallet"
    
    echo ""
    echo -e "${GREEN}✅ All identities created successfully!${NC}"
}

# Run main function
main "$@" 