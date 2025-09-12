#!/bin/bash

# ICG Token Deployment Script
# This script deploys the ICG Token canister with proper initialization parameters

echo "🚀 Deploying ICG Token Backend..."

# Get the canister ID
CANISTER_ID=$(dfx canister id icg_backend)
echo "📦 Canister ID: $CANISTER_ID"

# Get the caller principal (deployer)
CALLER=$(dfx identity get-principal)
echo "👤 Deployer: $CALLER"

# Create a dummy principal for minting account (will be blackholed)
MINTING_ACCOUNT="2vxsx-fae"

# Deploy with initialization parameters
dfx deploy icg_backend --argument '(
  record {
    initial_mints = vec {
      record {
        account = record {
          owner = principal "'$CALLER'";
          subaccount = null;
        };
        amount = 1_000_000_000_000_000; // 1M ICG tokens
      };
    };
    minting_account = record {
      owner = principal "'$MINTING_ACCOUNT'";
      subaccount = null;
    };
    token_name = "Infinite ICP Glitch";
    token_symbol = "ICG";
    decimals = 8;
    total_supply = 1_000_000_000_000_000; // 1M ICG tokens
    transfer_fee = 10_000; // 0.0001 ICG
    tax_rate = 5; // 5% tax on DEX trades
    sell_icg_for_icp_frequency = 60; // 60 minutes
    distribution_frequency = 1440; // 24 hours
    dex_canister_id = principal "aaaaa-aa"; // Placeholder - will be updated later
    icp_canister_id = principal "ryjl3-tyaaa-aaaaa-aaaba-cai"; // ICP Ledger on local
  }
)'

echo "✅ ICG Token Backend deployed successfully!"
echo "🔗 Canister ID: $CANISTER_ID"
echo "🌐 Local URL: http://$CANISTER_ID.localhost:4943"