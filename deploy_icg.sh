#!/bin/bash

# ICG Token Complete Deployment Script
# Handles identity setup, deployment, and verification

set -e

echo "🚀 ICG Token Complete Deployment"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Step 1: Create identities
create_identities() {
    echo -e "${YELLOW}🔑 Creating identities...${NC}"
    
    # Create minting_wallet
    dfx identity new minting_wallet --disable-encryption
    dfx identity use minting_wallet
    MINTING_PRINCIPAL=$(dfx identity get-principal)
    echo "minting_wallet: $MINTING_PRINCIPAL"
    
    # Create reserve_wallet
    dfx identity new reserve_wallet --disable-encryption
    dfx identity use reserve_wallet
    RESERVE_PRINCIPAL=$(dfx identity get-principal)
    echo "reserve_wallet: $RESERVE_PRINCIPAL"
    
    # Create treasury_wallet
    dfx identity new treasury_wallet --disable-encryption
    dfx identity use treasury_wallet
    TREASURY_PRINCIPAL=$(dfx identity get-principal)
    echo "treasury_wallet: $TREASURY_PRINCIPAL"
    
    echo -e "${GREEN}✅ Identities created${NC}"
}

# Step 2: Deploy canister
deploy_canister() {
    echo -e "${YELLOW}🚀 Deploying ICG canister...${NC}"
    
    # Switch to minting_wallet
    dfx identity use minting_wallet
    
    # Deploy with proper parameters
    dfx deploy ICG_backend --argument "(
        record {
            decimals = 8 : nat8;
            token_symbol = \"ICG\";
            transfer_fee = 0 : nat;
            minting_account = record {
                owner = principal \"$MINTING_PRINCIPAL\";
                subaccount = null;
            };
            treasury_account = record {
                owner = principal \"$TREASURY_PRINCIPAL\";
                subaccount = null;
            };
            initial_mints = vec {
                record {
                    account = record {
                        owner = principal \"$RESERVE_PRINCIPAL\";
                        subaccount = null;
                    };
                    amount = 1_000_000_000_000_000_000 : nat;
                };
            };
            tax_rate = 5_000_000 : nat; // 5% in basis points
            token_name = \"ICG Token\";
        }
    )"
    
    echo -e "${GREEN}✅ Canister deployed${NC}"
}

# Step 3: Transfer control and revoke minting
secure_canister() {
    echo -e "${YELLOW}🔒 Securing canister...${NC}"
    
    # Transfer control to reserve_wallet
    dfx identity use minting_wallet
    dfx canister update-settings ICG_backend --controller $RESERVE_PRINCIPAL
    
    # Revoke minting rights
    dfx identity use reserve_wallet
    dfx canister call ICG_backend setMintingAccount "(
        record {
            owner = principal \"2vxsx-fae\";
            subaccount = null;
        }
    )"
    
    echo -e "${GREEN}✅ Canister secured${NC}"
}

# Step 4: Verify deployment
verify_deployment() {
    echo -e "${YELLOW}🔍 Verifying deployment...${NC}"
    
    echo "Total Supply:"
    dfx canister call ICG_backend icrc1_total_supply
    
    echo "Reserve Balance:"
    dfx canister call ICG_backend icrc1_balance_of "(record { owner = principal \"$RESERVE_PRINCIPAL\"; subaccount = null })"
    
    echo "Treasury Account:"
    dfx canister call ICG_backend getTreasury
    
    echo "Minting Account (should be anonymous):"
    dfx canister call ICG_backend getMintingAccount
    
    echo -e "${GREEN}✅ Verification complete${NC}"
}

# Main deployment
main() {
    echo -e "${GREEN}🎯 ICG Token Deployment${NC}"
    echo "================================================"
    
    create_identities
    deploy_canister
    secure_canister
    verify_deployment
    
    echo -e "${GREEN}🎉 Deployment Complete!${NC}"
    echo "Canister ID: $(dfx canister id ICG_backend)"
    echo "Ready for DEX integration!"
}

main "$@" 