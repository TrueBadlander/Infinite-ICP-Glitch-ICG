#!/bin/bash
# MASA Token Deployment Script

set -e

# Token Configuration
TOKEN_NAME="Internet Computer Glitch"
TOKEN_SYMBOL="ICG"
TOKEN_LOGO="data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9InJlZCIvPjwvc3ZnPg=="
TOKEN_DECIMALS=8
TOKEN_FEE=0
MAX_SUPPLY=null
MIN_BURN_AMOUNT=10000
MAX_MEMO=64
MAX_ACCOUNTS=100000000
SETTLE_TO_ACCOUNTS=99999000

# ICRC3 Archive Configuration
ARCHIVE_CYCLES=20_000_000_000_000  # 20T cycles for archive
MAX_ACTIVE_RECORDS=3000
SETTLE_TO_RECORDS=2000
MAX_RECORDS_IN_ARCHIVE_INSTANCE=100000000
MAX_ARCHIVE_PAGES=62500
MAX_RECORDS_TO_ARCHIVE=8000

# Production identity
PRODUCTION_IDENTITY="testID"

echo "================================================"
echo "Deploying MASA Token Canister as ICG"
echo "================================================"
echo ""
echo "Token Name: $TOKEN_NAME"
echo "Token Symbol: $TOKEN_SYMBOL"
echo ""

# Switch to testID identity
echo "Switching to $PRODUCTION_IDENTITY identity..."
dfx identity use $PRODUCTION_IDENTITY
ADMIN_PRINCIPAL=$(dfx identity get-principal)
echo "Principal: $ADMIN_PRINCIPAL"
echo ""

# Deploy canister (will build and create automatically)
echo "Deploying canister to mainnet..."
dfx deploy --network ic masa --argument "(opt record {icrc1 = opt record {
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
  max_accounts = opt $MAX_ACCOUNTS;
  settle_to_accounts = opt $SETTLE_TO_ACCOUNTS;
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
};})" --mode=reinstall --yes
echo ""

# Get canister ID
MASA_CANISTER=$(dfx canister id masa --network ic)
echo "================================================"
echo "Deployment Complete!"
echo "================================================"
echo "Canister ID: $MASA_CANISTER"
echo ""

# Initialize canister
echo "Initializing canister..."
dfx canister call masa --network ic admin_init
echo ""

# Verify deployment
echo "Verifying token metadata..."
echo ""
echo "Name:"
dfx canister call masa --network ic icrc1_name --query
echo ""
echo "Symbol:"
dfx canister call masa --network ic icrc1_symbol --query
echo ""
echo "Decimals:"
dfx canister call masa --network ic icrc1_decimals --query
echo ""
echo "Fee:"
dfx canister call masa --network ic icrc1_fee --query
echo ""
echo "Total Supply:"
dfx canister call masa --network ic icrc1_total_supply --query
echo ""

echo "================================================"
echo "MASA Token Deployed Successfully as ICG!"
echo "================================================"
echo "Canister ID: $MASA_CANISTER"
echo "Dashboard: https://dashboard.internetcomputer.org/canister/$MASA_CANISTER"
echo ""
echo "Done!"
