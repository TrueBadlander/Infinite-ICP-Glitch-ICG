#!/bin/bash
# Mainnet Deployment Script for ICRC Token
# This script deploys your token canister to the Internet Computer mainnet

set -e

# Disable dfx color output to prevent ColorOutOfRange errors
export DFX_NO_COLOR=1
export TERM=xterm-256color
export NO_COLOR=1  
export FORCE_COLOR=0

# --- Configuration Section ---
# IMPORTANT: Update these values for your production token

# 1. Set your production identity name
PRODUCTION_IDENTITY="testID"

# 2. Token Configuration - UPDATE THESE VALUES
TOKEN_NAME="Crypto Capital Coin"
TOKEN_SYMBOL="CCC"
TOKEN_LOGO="data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9InJlZCIvPjwvc3ZnPg=="
TOKEN_DECIMALS=8
TOKEN_FEE=10000
MAX_SUPPLY=null
MIN_BURN_AMOUNT=10000
MAX_MEMO=64
MAX_ACCOUNTS=100000000
SETTLE_TO_ACCOUNTS=99999000

# 3. ICRC3 Archive Configuration
ARCHIVE_CYCLES=20_000_000_000_000  # 20T cycles for archive
MAX_ACTIVE_RECORDS=3000
SETTLE_TO_RECORDS=2000
MAX_RECORDS_IN_ARCHIVE_INSTANCE=100000000
MAX_ARCHIVE_PAGES=62500
MAX_RECORDS_TO_ARCHIVE=8000

# --- Pre-flight Checks ---

echo "Checking prerequisites..."

# Switch to production identity
dfx identity use $PRODUCTION_IDENTITY
ADMIN_PRINCIPAL=$(dfx identity get-principal)
echo "Using identity: $PRODUCTION_IDENTITY"
echo "   Principal: $ADMIN_PRINCIPAL"

# Build the canister
echo ""
echo "Building canister..."
dfx build --network ic token

# --- Deployment Section ---

echo ""
echo "Deploying canister to mainnet..."

dfx deploy --network ic token --argument "(opt record {icrc1 = opt record {
  name = opt \"$TOKEN_NAME\";
  symbol = opt \"$TOKEN_SYMBOL\";
  logo = opt \"$TOKEN_LOGO\";
  decimals = $TOKEN_DECIMALS;
  fee = opt variant { Fixed = $TOKEN_FEE};
  minting_account = opt record{
    owner = principal \"$ADMIN_PRINCIPAL\";
    subaccount = null;
  };
  max_supply = $MAX_SUPPLY;
  min_burn_amount = opt $MIN_BURN_AMOUNT;
  max_memo = opt $MAX_MEMO;
  advanced_settings = null;
  metadata = null;
  fee_collector = null;
  transaction_window = null;
  permitted_drift = null;
  max_accounts = opt 100000000;
  settle_to_accounts = opt 99999000;
}; 
icrc2 = opt record{
  max_approvals_per_account = opt 10000;
  max_allowance = opt variant { TotalSupply = null};
  fee = opt variant { ICRC1 = null};
  advanced_settings = null;
  max_approvals = opt 10000000;
  settle_to_approvals = opt 9990000;
}; 
icrc3 = record {
  maxActiveRecords = $MAX_ACTIVE_RECORDS;
  settleToRecords = $SETTLE_TO_RECORDS;
  maxRecordsInArchiveInstance = $MAX_RECORDS_IN_ARCHIVE_INSTANCE;
  maxArchivePages = $MAX_ARCHIVE_PAGES;
  archiveIndexType = variant {Stable = null};
  maxRecordsToArchive = $MAX_RECORDS_TO_ARCHIVE;
  archiveCycles = $ARCHIVE_CYCLES;
  supportedBlocks = vec {};
  archiveControllers = null;
};
icrc4 = opt record {
  max_balances = opt 200;
  max_transfers = opt 200;
  fee = opt variant { ICRC1 = null};
};})" --mode=reinstall -y

# Get canister ID
ICRC_CANISTER=$(dfx canister id token --network ic)
echo ""
echo "Canister deployed successfully!"
echo "   Canister ID: $ICRC_CANISTER"

# --- Initialization ---

echo ""
echo "Initializing canister..."
dfx canister call token --network ic admin_init

# --- Verification ---

echo ""
echo "Verifying deployment..."

echo "   Token Name:"
dfx canister call token --network ic icrc1_name --query

echo "   Token Symbol:"
dfx canister call token --network ic icrc1_symbol --query

echo "   Decimals:"
dfx canister call token --network ic icrc1_decimals --query

echo "   Fee:"
dfx canister call token --network ic icrc1_fee --query

echo "   Total Supply:"
dfx canister call token --network ic icrc1_total_supply --query

echo ""
echo "Deployment complete!"
echo ""

