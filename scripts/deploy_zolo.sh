#!/bin/bash
# ZOLO Token Deployment Script
# Simple ICRC-1 only token - no tax, no approvals, no history, no batch transfers
# 
# PREREQUISITES:
# 1. Install dfx: https://internetcomputer.org/docs/current/developer-docs/setup/install
# 2. Create an identity: dfx identity new <name>
# 3. For mainnet deployment, ensure you have cycles:
#    - Use wallet: dfx identity get-wallet --network ic
#    - Or convert ICP: dfx cycles convert --amount=0.5 --network ic

set -e  # Exit on error

# Disable dfx color output
export DFX_NO_COLOR=1
export TERM=xterm-256color
export NO_COLOR=1  
export FORCE_COLOR=0

# ============================================================================
# CONFIGURATION SECTION - Edit these values for your deployment
# ============================================================================

# Network: "local" for local testing or "ic" for mainnet
NETWORK="${NETWORK:-local}"

# Identity to use for deployment
IDENTITY="${IDENTITY:-testID}"

# Token Configuration
TOKEN_NAME="ZOLO"
TOKEN_SYMBOL="ZOLO"
TOKEN_LOGO="data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9IiM0QjAwODIiLz48L3N2Zz4="
TOKEN_DECIMALS=8
TOKEN_FEE=10000  # 0.0001 ZOLO
MAX_ACCOUNTS=100000000
SETTLE_TO_ACCOUNTS=99999000
MIN_BURN_AMOUNT=10000

# Initial Mint Configuration (optional - leave empty for no initial mint)
INITIAL_MINT_AMOUNT="100000000000000"  # 1,000,000 ZOLO (with 8 decimals)
INITIAL_RECIPIENT=""  # Set principal here if you want initial mint

# ============================================================================
# SCRIPT EXECUTION - No need to edit below this line
# ============================================================================

echo "=========================================="
echo "ZOLO Token Deployment (ICRC-1 Only)"
echo "=========================================="
echo ""

# Pre-flight checks
echo "Checking prerequisites..."
echo ""

# Check if dfx is installed
if ! command -v dfx &> /dev/null; then
    echo "ERROR: dfx is not installed"
    echo "Install from: https://internetcomputer.org/docs/current/developer-docs/setup/install"
    exit 1
fi

# Check if identity exists
if ! dfx identity list 2>/dev/null | grep -q "^$IDENTITY\$"; then
    echo "ERROR: Identity '$IDENTITY' not found"
    echo "Create it with: dfx identity new $IDENTITY"
    exit 1
fi

# Switch to specified identity
dfx identity use $IDENTITY
ADMIN_PRINCIPAL=$(dfx identity get-principal)

echo "Configuration:"
echo "  Network: $NETWORK"
echo "  Identity: $IDENTITY"
echo "  Admin Principal: $ADMIN_PRINCIPAL"
echo "  Token: $TOKEN_NAME ($TOKEN_SYMBOL)"
echo "  Decimals: $TOKEN_DECIMALS"
echo "  Transfer Fee: $TOKEN_FEE"
echo ""

# For mainnet deployment, warn about cycles
if [ "$NETWORK" = "ic" ]; then
    echo "WARNING: Deploying to mainnet requires cycles!"
    echo "  Make sure you have cycles available via:"
    echo "  - Cycles wallet: dfx identity get-wallet --network ic"
    echo "  - Or direct cycles in your identity"
    echo ""
    echo "  Estimated cost: ~1-2T cycles for deployment + ~20T for archives"
    echo ""
    
    # Ask user if they want to continue
    read -p "Continue with mainnet deployment? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "Deployment cancelled."
        exit 1
    fi
    echo ""
fi

# Start local replica if deploying locally
if [ "$NETWORK" = "local" ]; then
    echo "Starting local replica..."
    dfx start --clean --background
    sleep 3
    echo ""
fi

# Deploy canister
echo "=========================================="
echo "Deploying ZOLO Token Canister"
echo "=========================================="
echo ""

# Build initialization arguments
INIT_ARGS="opt record {
  icrc1 = opt record {
    name = opt \"$TOKEN_NAME\";
    symbol = opt \"$TOKEN_SYMBOL\";
    logo = opt \"$TOKEN_LOGO\";
    decimals = $TOKEN_DECIMALS;
    fee = opt variant { Fixed = $TOKEN_FEE };
    minting_account = opt record {
      owner = principal \"$ADMIN_PRINCIPAL\";
      subaccount = null;
    };
    max_supply = null;
    min_burn_amount = opt $MIN_BURN_AMOUNT;
    max_memo = opt 64;
    advanced_settings = null;
    metadata = null;
    fee_collector = null;
    transaction_window = null;
    permitted_drift = null;
    max_accounts = opt $MAX_ACCOUNTS;
    settle_to_accounts = opt $SETTLE_TO_ACCOUNTS;
  };
}"

echo "Deploying with initialization arguments..."
if [ "$NETWORK" = "ic" ]; then
    dfx deploy zolo --network ic --argument "$INIT_ARGS" --yes
else
    dfx deploy zolo --argument "$INIT_ARGS"
fi

# Get canister ID
CANISTER_ID=$(dfx canister id zolo --network $NETWORK)

echo ""
echo "=========================================="
echo "✓ Deployment Successful"
echo "=========================================="
echo ""
echo "ZOLO Token Canister ID: $CANISTER_ID"
echo ""

# Perform initial mint if configured
if [ -n "$INITIAL_RECIPIENT" ] && [ -n "$INITIAL_MINT_AMOUNT" ]; then
    echo "=========================================="
    echo "Performing Initial Mint"
    echo "=========================================="
    echo ""
    echo "Minting $INITIAL_MINT_AMOUNT base units to $INITIAL_RECIPIENT..."
    
    MINT_RESULT=$(dfx canister call zolo mint "(record {
      to = record {
        owner = principal \"$INITIAL_RECIPIENT\";
        subaccount = null;
      };
      amount = $INITIAL_MINT_AMOUNT;
      memo = null;
      created_at_time = null;
    })" --network $NETWORK)
    
    if echo "$MINT_RESULT" | grep -q "Ok"; then
        echo "✓ Initial mint successful"
        echo "Result: $MINT_RESULT"
    else
        echo "✗ Initial mint failed"
        echo "Result: $MINT_RESULT"
    fi
    echo ""
fi

# Display token information
echo "=========================================="
echo "Token Information"
echo "=========================================="
echo ""

NAME=$(dfx canister call zolo icrc1_name --network $NETWORK --query 2>/dev/null | grep -o '"[^"]*"' | tr -d '"' || echo "N/A")
SYMBOL=$(dfx canister call zolo icrc1_symbol --network $NETWORK --query 2>/dev/null | grep -o '"[^"]*"' | tr -d '"' || echo "N/A")
DECIMALS=$(dfx canister call zolo icrc1_decimals --network $NETWORK --query 2>/dev/null | grep -o '[0-9]*' || echo "N/A")
FEE=$(dfx canister call zolo icrc1_fee --network $NETWORK --query 2>/dev/null | grep -o '[0-9]*' || echo "N/A")
TOTAL_SUPPLY=$(dfx canister call zolo icrc1_total_supply --network $NETWORK --query 2>/dev/null | grep -o '[0-9]*' || echo "N/A")

echo "Name: $NAME"
echo "Symbol: $SYMBOL"
echo "Decimals: $DECIMALS"
echo "Fee: $FEE"
echo "Total Supply: $TOTAL_SUPPLY"
echo ""

# Display canister URLs
if [ "$NETWORK" = "ic" ]; then
    echo "=========================================="
    echo "Canister URLs"
    echo "=========================================="
    echo ""
    echo "Dashboard: https://dashboard.internetcomputer.org/canister/$CANISTER_ID"
    echo "Candid UI: https://a4gq6-oaaaa-aaaab-qaa4q-cai.raw.icp0.io/?id=$CANISTER_ID"
    echo ""
fi

echo "=========================================="
echo "Next Steps"
echo "=========================================="
echo ""
echo "1. Verify token information:"
echo "   dfx canister call zolo icrc1_name --network $NETWORK --query"
echo ""
echo "2. Check your balance:"
echo "   dfx canister call zolo icrc1_balance_of '(record {owner=principal \"$ADMIN_PRINCIPAL\"; subaccount=null})' --network $NETWORK --query"
echo ""
echo "3. Mint tokens (as minting account):"
echo "   dfx canister call zolo mint '(record {to=record{owner=principal \"RECIPIENT\"; subaccount=null}; amount=100000000; memo=null; created_at_time=null})' --network $NETWORK"
echo ""
echo "4. Transfer tokens:"
echo "   dfx canister call zolo icrc1_transfer '(record {to=record{owner=principal \"RECIPIENT\"; subaccount=null}; amount=10000000; fee=null; memo=null; from_subaccount=null; created_at_time=null})' --network $NETWORK"
echo ""
echo "Deployment complete! 🎉"
echo ""
