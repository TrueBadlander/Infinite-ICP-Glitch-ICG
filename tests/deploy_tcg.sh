#!/bin/bash
# Mainnet Deployment Script for tCG Token (No Tax Version)
# This script deploys the tCG token canister to the Internet Computer mainnet
# 
# PREREQUISITES:
# 1. Install dfx: https://internetcomputer.org/docs/current/developer-docs/setup/install
# 2. Create a production identity: dfx identity new production
# 3. Ensure you have ICP in your wallet for cycles:
#    - Option A: Use wallet proxy (recommended)
#    - Option B: Convert ICP to cycles: dfx cycles convert --amount=0.5 --network ic
# 4. Recommended: Fund with at least 80T cycles (4x archiveCycles = 20T * 4)

set -e  # Use -e instead of -ex to reduce verbose output

# Disable dfx color output to prevent ColorOutOfRange errors
export DFX_NO_COLOR=1
export TERM=xterm-256color
export NO_COLOR=1  
export FORCE_COLOR=0

# --- Configuration Section ---

# 1. Set your production identity name
PRODUCTION_IDENTITY="${PRODUCTION_IDENTITY:-testID}"  # Change this to your production identity name

# 2. Token Configuration for tICP
TOKEN_NAME="Test ICP"
TOKEN_SYMBOL="tICP"
TOKEN_LOGO="data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9InJlZCIvPjwvc3ZnPg=="
TOKEN_DECIMALS=8
TOKEN_FEE=10000
MAX_SUPPLY=null
MIN_BURN_AMOUNT=10000
MAX_MEMO=64
MAX_ACCOUNTS=100000000
SETTLE_TO_ACCOUNTS=99999000

# 3. Initial Mint Configuration
INITIAL_MINT_AMOUNT=100000000000000  # 1,000,000 tokens with 8 decimals = 1,000,000 * 10^8
INITIAL_RECIPIENT="3rumk-veqtb-kedsc-waoth-3ifnc-vyhxi-bsi7d-7r2ls-xk5zu-sszuv-cqe"

# 4. ICRC3 Archive Configuration
ARCHIVE_CYCLES=20_000_000_000_000  # 20T cycles for archive
MAX_ACTIVE_RECORDS=3000
SETTLE_TO_RECORDS=2000
MAX_RECORDS_IN_ARCHIVE_INSTANCE=100000000
MAX_ARCHIVE_PAGES=62500
MAX_RECORDS_TO_ARCHIVE=8000

# --- Pre-flight Checks ---

echo "=========================================="
echo "tCG Token Deployment Script"
echo "=========================================="
echo ""

echo "Checking prerequisites..."

# Check if identity exists
if ! dfx identity list 2>/dev/null | grep -q "$PRODUCTION_IDENTITY"; then
    echo "ERROR: Identity '$PRODUCTION_IDENTITY' not found!"
    echo "   Create it with: dfx identity new $PRODUCTION_IDENTITY"
    exit 1
fi

# Switch to production identity
dfx identity use $PRODUCTION_IDENTITY
ADMIN_PRINCIPAL=$(dfx identity get-principal)
echo "Using identity: $PRODUCTION_IDENTITY"
echo "   Principal: $ADMIN_PRINCIPAL"
echo "   Initial Recipient: $INITIAL_RECIPIENT"
echo "   Initial Mint Amount: 1,000,000 tCG tokens"
echo ""

# Check cycles balance (if using wallet proxy)
WALLET_ID=$(dfx identity get-wallet --network ic 2>/dev/null || echo "")
if [ -n "$WALLET_ID" ]; then
    echo "Wallet detected: $WALLET_ID"
    WALLET_BALANCE=$(dfx wallet --network ic balance 2>/dev/null || echo "Unable to check")
    echo "   Wallet balance: $WALLET_BALANCE"
    echo "WARNING: Ensure wallet has sufficient cycles (recommended: 80T+ cycles)"
else
    echo "WARNING: No wallet proxy detected. Using identity directly."
    echo "   Make sure you have cycles on your identity:"
    echo "   dfx cycles convert --amount=0.5 --network ic"
fi
echo ""

# Check if canister already exists
if dfx canister id tcg --network ic 2>/dev/null; then
    EXISTING_CANISTER=$(dfx canister id tcg --network ic 2>/dev/null)
    echo "WARNING: Canister 'tcg' already exists: $EXISTING_CANISTER"
    echo "   This script will deploy a NEW canister. To update existing canister, use upgrade mode."
    read -p "   Continue with new deployment? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "Deployment cancelled."
        exit 1
    fi
fi

# --- Build the canister ---

echo ""
echo "Building tcg canister..."
dfx build --network ic tcg --check

# --- Deployment Section ---

echo ""
echo "Deploying tcg canister to mainnet..."

# Deploy using wallet proxy (recommended for mainnet)
if [ -n "$WALLET_ID" ]; then
    dfx deploy --network ic tcg --argument "(opt record {icrc1 = opt record {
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
else
    # Fallback: deploy without wallet (requires cycles on identity)
    echo "WARNING: Deploying without wallet proxy (requires cycles on identity)"
    dfx deploy --network ic tcg --no-wallet --argument "(opt record {icrc1 = opt record {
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
fi

# Get canister ID
TCG_CANISTER=$(dfx canister id tcg --network ic)
echo ""
echo "✓ tcg canister deployed successfully!"
echo "   Canister ID: $TCG_CANISTER"
echo ""

# --- Initialization ---

echo "Initializing canister..."
dfx canister call tcg --network ic admin_init
echo "✓ Canister initialized"
echo ""

# --- Verification ---

echo "Verifying deployment..."

echo "   Token Name:"
dfx canister call tcg --network ic icrc1_name --query

echo "   Token Symbol:"
dfx canister call tcg --network ic icrc1_symbol --query

echo "   Decimals:"
dfx canister call tcg --network ic icrc1_decimals --query

echo "   Fee:"
dfx canister call tcg --network ic icrc1_fee --query

echo "   Total Supply (before mint):"
dfx canister call tcg --network ic icrc1_total_supply --query

echo ""

# --- Mint Initial Supply ---

echo "Minting 1,000,000 tCG tokens to initial recipient..."
echo "   Recipient: $INITIAL_RECIPIENT"
echo "   Amount: $INITIAL_MINT_AMOUNT (1,000,000 tokens with 8 decimals)"
echo ""

MINT_RESULT=$(dfx canister call tcg --network ic icrc1_transfer "(record {
  memo = null; 
  created_at_time = null;
  from_subaccount = null;
  amount = $INITIAL_MINT_AMOUNT;
  to = record { 
    owner = principal \"$INITIAL_RECIPIENT\";
    subaccount = null;
  };
  fee = null
})" 2>&1)

if echo "$MINT_RESULT" | grep -qiE "error|trap|err"; then
    echo "✗ ERROR: Mint failed!"
    echo "$MINT_RESULT"
    exit 1
else
    echo "✓ Mint successful!"
    echo "$MINT_RESULT"
fi

echo ""

# --- Verify Mint ---

echo "Verifying mint..."

echo "   Total Supply (after mint):"
dfx canister call tcg --network ic icrc1_total_supply --query

echo "   Recipient Balance:"
dfx canister call tcg --network ic icrc1_balance_of "(record { 
    owner = principal \"$INITIAL_RECIPIENT\";
    subaccount = null;
  })" --query

echo ""

# --- Final Summary ---

echo "=========================================="
echo "Deployment Complete!"
echo "=========================================="
echo ""
echo "Canister ID: $TCG_CANISTER"
echo "Token Name: $TOKEN_NAME"
echo "Token Symbol: $TOKEN_SYMBOL"
echo "Initial Supply Minted: 1,000,000 tCG"
echo "Initial Recipient: $INITIAL_RECIPIENT"
echo ""
echo "Important next steps:"
echo "   1. Save your canister ID: $TCG_CANISTER"
echo "   2. Monitor cycles: dfx wallet --network ic balance"
echo "   3. Add cycles monitoring with CycleOps or similar"
echo "   4. Verify the recipient received the tokens"
echo ""
echo "View on IC Dashboard:"
echo "   https://dashboard.internetcomputer.org/canister/$TCG_CANISTER"
echo ""
echo "Verify token on ICScan:"
echo "   https://icscan.io/canister/$TCG_CANISTER"
echo ""

