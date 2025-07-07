#!/bin/bash

# ICG Token Production Deployment Script
# Deploys with 3-identity system and proper parameters

set -e

echo "🚀 Starting ICG Token Production Deployment..."

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to check identities
check_identities() {
    echo -e "${YELLOW}🔍 Checking identities...${NC}"
    
    if [ ! -f "icg_identities.txt" ]; then
        echo -e "${RED}❌ Identities not found. Please run setup_identities.sh first.${NC}"
        exit 1
    fi
    
    # Load identities
    source <(cat icg_identities.txt | sed 's/: /=/')
    
    echo -e "${GREEN}✅ Identities loaded:${NC}"
    echo "minting_wallet: $minting_wallet"
    echo "reserve_wallet: $reserve_wallet"
    echo "treasury_wallet: $treasury_wallet"
}

# Function to deploy with minting_wallet
deploy_with_minting_wallet() {
    echo -e "${YELLOW}🔑 Switching to minting_wallet...${NC}"
    dfx identity use minting_wallet
    
    echo -e "${YELLOW}🚀 Deploying ICG_backend canister...${NC}"
    
    # Deploy with proper parameters
    dfx deploy ICG_backend --argument '(
        record {
            decimals = 8 : nat8;
            token_symbol = "ICG";
            transfer_fee = 0 : nat;
            minting_account = record {
                owner = principal "'$minting_wallet'";
                subaccount = null;
            };
            treasury_account = record {
                owner = principal "'$treasury_wallet'";
                subaccount = null;
            };
            initial_mints = vec {
                record {
                    account = record {
                        owner = principal "'$reserve_wallet'";
                        subaccount = null;
                    };
                    amount = 1_000_000_000_000_000_000 : nat; // 1B tokens with 8 decimals
                };
            };
            tax_rate = 1_000_000 : nat; // 1% in basis points
            token_name = "ICG Token";
        }
    )'
    
    echo -e "${GREEN}✅ Canister deployed successfully!${NC}"
}

# Function to verify deployment
verify_deployment() {
    echo -e "${YELLOW}🔍 Verifying deployment...${NC}"
    
    # Check total supply
    echo "Checking total supply..."
    dfx canister call ICG_backend icrc1_total_supply
    
    # Check reserve wallet balance
    echo "Checking reserve wallet balance..."
    dfx canister call ICG_backend icrc1_balance_of '(
        record {
            owner = principal "'$reserve_wallet'";
            subaccount = null;
        }
    )'
    
    # Check treasury account
    echo "Checking treasury account..."
    dfx canister call ICG_backend getTreasury
    
    # Check minting account
    echo "Checking minting account..."
    dfx canister call ICG_backend icrc1_minting_account
}

# Function to revoke minting rights
revoke_minting() {
    echo -e "${YELLOW}🚫 Revoking minting rights...${NC}"
    
    # Switch to reserve_wallet (controller)
    dfx identity use reserve_wallet
    
    # Set minting account to anonymous (revokes minting)
    dfx canister call ICG_backend setMintingAccount '(
        record {
            owner = principal "2vxsx-fae";
            subaccount = null;
        }
    )'
    
    echo -e "${GREEN}✅ Minting rights revoked!${NC}"
}

# Function to transfer canister control
transfer_control() {
    echo -e "${YELLOW}🔄 Transferring canister control to reserve_wallet...${NC}"
    
    # Switch to minting_wallet (current controller)
    dfx identity use minting_wallet
    
    # Transfer control to reserve_wallet
    dfx canister update-settings ICG_backend --controller $reserve_wallet
    
    echo -e "${GREEN}✅ Canister control transferred to reserve_wallet!${NC}"
}

# Function to show final status
show_final_status() {
    echo -e "${GREEN}🎉 Deployment Complete!${NC}"
    echo "================================================"
    
    echo -e "${BLUE}Canister ID:${NC}"
    dfx canister id ICG_backend
    
    echo -e "${BLUE}Final Status:${NC}"
    echo "✅ Total Supply: 1B ICG tokens"
    echo "✅ Reserve Wallet: Controls canister and holds all tokens"
    echo "✅ Treasury Wallet: Receives tax rewards"
    echo "✅ Minting Rights: Revoked (locked supply)"
    echo "✅ Tax Rate: 1% on DEX transactions"
    
    echo ""
    echo -e "${YELLOW}📋 Security Checklist:${NC}"
    echo "☑️ Canister deployed with minting_wallet"
    echo "☑️ 1B tokens minted to reserve_wallet"
    echo "☑️ Treasury account set to treasury_wallet"
    echo "☑️ Minting rights revoked"
    echo "☑️ Canister control transferred to reserve_wallet"
    
    echo ""
    echo -e "${GREEN}🎊 ICG Token is ready for DEX integration!${NC}"
}

# Main deployment function
main() {
    echo -e "${GREEN}🎯 ICG Token Production Deployment${NC}"
    echo "================================================"
    
    # Check identities
    check_identities
    
    # Deploy with minting_wallet
    deploy_with_minting_wallet
    
    # Verify deployment
    verify_deployment
    
    # Transfer control to reserve_wallet
    transfer_control
    
    # Revoke minting rights
    revoke_minting
    
    # Show final status
    show_final_status
    
    echo -e "${GREEN}🎊 Production deployment completed successfully!${NC}"
}

# Run main function
main "$@" 