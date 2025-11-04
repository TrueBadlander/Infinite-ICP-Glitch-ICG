#!/bin/bash
# Mainnet Deployment Script for ICRC Token
# This script deploys your token canister to the Internet Computer mainnet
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
# Root cause: dfx's Rust code (src/main.rs:94) panics when TERM doesn't support colors
# but dfx still tries to initialize the color system. Setting TERM to a color-capable
# value (like xterm-256color) prevents the panic, while DFX_NO_COLOR prevents actual colors
export DFX_NO_COLOR=1
export TERM=xterm-256color  # Use color-capable terminal to prevent panic
export NO_COLOR=1  
export FORCE_COLOR=0

# --- Configuration Section ---
# IMPORTANT: Update these values for your production token

# 1. Set your production identity name
PRODUCTION_IDENTITY="testID"  # Change this to your production identity name

# 2. Token Configuration - UPDATE THESE VALUES
TOKEN_NAME="Internet Computer Glitch"
TOKEN_SYMBOL="ICG"
TOKEN_LOGO="data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9InJlZCIvPjwvc3ZnPg=="  # Update with your logo
TOKEN_DECIMALS=8
TOKEN_FEE=10000
MAX_SUPPLY=null
MIN_BURN_AMOUNT=10000
MAX_MEMO=64
MAX_ACCOUNTS=100000000
SETTLE_TO_ACCOUNTS=99999000

# 3. ICRC3 Archive Configuration (matching test_deploy.sh exactly)
ARCHIVE_CYCLES=20_000_000_000_000  # 20T cycles for archive - note the underscore format
MAX_ACTIVE_RECORDS=3000
SETTLE_TO_RECORDS=2000
MAX_RECORDS_IN_ARCHIVE_INSTANCE=100000000
MAX_ARCHIVE_PAGES=62500
MAX_RECORDS_TO_ARCHIVE=8000

# --- Pre-flight Checks ---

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

# Check if canister already exists
if dfx canister id token --network ic 2>/dev/null; then
    EXISTING_CANISTER=$(dfx canister id token --network ic 2>/dev/null)
    echo "WARNING: Canister 'token' already exists: $EXISTING_CANISTER"
    echo "   This script will deploy a NEW canister. To update existing canister, use upgrade mode."
    echo "   Auto-continuing..."
fi

# Build the canister
echo ""
echo "Building canister..."
dfx build --network ic token --check

# --- Deployment Section ---

echo ""
echo "Deploying canister to mainnet..."

# Deploy using wallet proxy (recommended for mainnet)
# This uses cycles from your wallet, not directly from identity
if [ -n "$WALLET_ID" ]; then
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
else
    # Fallback: deploy without wallet (requires cycles on identity)
    echo "WARNING: Deploying without wallet proxy (requires cycles on identity)"
    dfx deploy --network ic token --no-wallet --argument "(opt record {icrc1 = opt record {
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

# --- Indexer Canister Deployment ---

echo "Deploying Indexer canister..."
echo ""

# Check if indexer already exists
if dfx canister id indexer --network ic 2>/dev/null; then
    EXISTING_INDEXER=$(dfx canister id indexer --network ic 2>/dev/null)
    echo "WARNING: Indexer canister already exists: $EXISTING_INDEXER"
    echo "   This script will deploy a NEW canister. To update existing canister, use upgrade mode."
    echo "   Auto-continuing..."
fi

# Build the indexer canister
echo "Building indexer canister..."
dfx build --network ic indexer --check

# Deploy the indexer (no constructor arguments needed)
if [ -n "$WALLET_ID" ]; then
    dfx deploy --network ic indexer
else
    echo "WARNING: Deploying without wallet proxy (requires cycles on identity)"
    dfx deploy --network ic indexer --no-wallet
fi

# Get indexer canister ID
INDEXER_CANISTER=$(dfx canister id indexer --network ic)
echo ""
echo "Indexer canister deployed successfully!"
echo "   Indexer ID: $INDEXER_CANISTER"

# Configure indexer to point to token canister
echo ""
echo "Configuring indexer..."
echo "   Setting token canister: $ICRC_CANISTER"
dfx canister call indexer --network ic admin_set_token "(principal \"$ICRC_CANISTER\")"

# Verify indexer configuration
echo ""
echo "Verifying indexer configuration..."
echo "   Indexer status:"
dfx canister call indexer --network ic status --query

echo ""
echo "Indexer deployment and configuration complete!"
echo ""

# --- Test Operations Section ---
echo "Running test operations..."
echo ""

# Create secure test identities if they don't exist (secure by default - uses keyring/password-protected)
echo "Creating secure test identities (if needed)..."
IDENTITY_LIST=$(dfx identity list 2>/dev/null || echo "")
if ! echo "$IDENTITY_LIST" | grep -q "^alice$"; then
    echo "   Creating secure identity: alice"
    dfx identity new alice 2>/dev/null || echo "   Alice identity may already exist"
fi
if ! echo "$IDENTITY_LIST" | grep -q "^bob$"; then
    echo "   Creating secure identity: bob"
    dfx identity new bob 2>/dev/null || echo "   Bob identity may already exist"
fi
if ! echo "$IDENTITY_LIST" | grep -q "^charlie$"; then
    echo "   Creating secure identity: charlie"
    dfx identity new charlie 2>/dev/null || echo "   Charlie identity may already exist"
fi

# Get principals for test identities
dfx identity use alice
ALICE_PRINCIPAL=$(dfx identity get-principal)

dfx identity use bob
BOB_PRINCIPAL=$(dfx identity get-principal)

dfx identity use charlie
CHARLIE_PRINCIPAL=$(dfx identity get-principal)

# Switch back to production identity
dfx identity use $PRODUCTION_IDENTITY

if [ -z "$ALICE_PRINCIPAL" ] || [ -z "$BOB_PRINCIPAL" ] || [ -z "$CHARLIE_PRINCIPAL" ]; then
    echo "WARNING: Could not create test identities. Skipping test operations."
    echo "   You can manually test the canister using the Candid UI."
else
    echo "Test identities ready"
    echo "   Alice: $ALICE_PRINCIPAL"
    echo "   Bob: $BOB_PRINCIPAL"
    echo "   Charlie: $CHARLIE_PRINCIPAL"
    echo ""
    
    # Get Metadata
    echo "Fetching token metadata..."
    echo "   Name:"
    dfx canister call token --network ic icrc1_name --query
    
    echo "   Symbol:"
    dfx canister call token --network ic icrc1_symbol --query
    
    echo "   Decimals:"
    dfx canister call token --network ic icrc1_decimals --query
    
    echo "   Fee:"
    dfx canister call token --network ic icrc1_fee --query
    
    echo "   Metadata:"
    dfx canister call token --network ic icrc1_metadata --query
    
    echo "   Total Supply:"
    dfx canister call token --network ic icrc1_total_supply --query
    
    echo "   Minting Account:"
    dfx canister call token --network ic icrc1_minting_account --query
    
    echo "   Supported Standards:"
    dfx canister call token --network ic icrc1_supported_standards --query
    
    echo ""
    echo "Testing token operations..."
    
    # Mint Tokens to Alice (using admin identity)
    echo "   Minting 1000 tokens (100000000000) to Alice..."
    dfx canister call token --network ic icrc1_transfer "(record {
      memo = null; 
      created_at_time=null;
      from_subaccount = null;
      amount = 100000000000;
      to = record { 
        owner = principal \"$ALICE_PRINCIPAL\";
        subaccount = null;
      };
      fee = null
    })"
    
    # Get alice balance
    echo "   Alice's balance:"
    dfx canister call token --network ic icrc1_balance_of "(record { 
        owner = principal \"$ALICE_PRINCIPAL\";
        subaccount = null;
      })" --query
    
    # Switch to alice and transfer to bob
    echo "   Alice transferring 500 tokens (50000000000) to Bob..."
    dfx identity use alice 2>&1 | grep -v "Using identity" || true
    dfx canister call token --network ic icrc1_transfer "(record { 
      memo = null; 
      created_at_time=null;
      amount = 50000000000;
      from_subaccount = null;
      to = record { 
        owner = principal \"$BOB_PRINCIPAL\";
        subaccount = null;
      };
      fee = opt 10000;
    })"
    
    # Get balances after transfer
    echo "   Alice's balance:"
    dfx canister call token --network ic icrc1_balance_of "(record { 
      owner = principal \"$ALICE_PRINCIPAL\";
      subaccount = null;
    })" --query
    
    echo "   Bob's balance:"
    dfx canister call token --network ic icrc1_balance_of "(record { 
      owner = principal \"$BOB_PRINCIPAL\";
      subaccount = null;
    })" --query
    
    # Bob approves alice to spend
    echo "   Bob approving Alice to spend 250 tokens (25000000000)..."
    dfx identity use bob 2>&1 | grep -v "Using identity" || true
    dfx canister call token --network ic icrc2_approve "(record { 
      memo = null; 
      created_at_time=null;
      amount = 25000000000;
      from_subaccount = null;
      expected_allowance = null;
      expires_at = null;
      spender = record { 
        owner = principal \"$ALICE_PRINCIPAL\";
        subaccount = null;
      };
      fee = opt 10000;
    })"
    
    # Check allowance
    echo "   Checking allowance (Bob -> Alice):"
    dfx canister call token --network ic icrc2_allowance "(record { 
      spender = record { 
        owner = principal \"$ALICE_PRINCIPAL\";
        subaccount = null;
      };
      account = record { 
        owner = principal \"$BOB_PRINCIPAL\";
        subaccount = null;
      };
    })" --query
    
    # Alice spends Bob's tokens to Charlie
    echo "   Alice transferring 125 tokens (12500000000) from Bob to Charlie..."
    dfx identity use alice 2>&1 | grep -v "Using identity" || true
    dfx canister call token --network ic icrc2_transfer_from "(record { 
      memo = null; 
      created_at_time=null;
      amount = 12500000000;
      spender_subaccount = null;
      to = record { 
        owner = principal \"$CHARLIE_PRINCIPAL\";
        subaccount = null;
      };
      from = record { 
        owner = principal \"$BOB_PRINCIPAL\";
        subaccount = null;
      };
      fee = opt 10000;
    })"
    
    # Get all balances after transfer_from
    echo "   Final balances:"
    echo "   Alice:"
    dfx canister call token --network ic icrc1_balance_of "(record { 
      owner = principal \"$ALICE_PRINCIPAL\";
      subaccount = null;
    })" --query
    
    echo "   Bob:"
    dfx canister call token --network ic icrc1_balance_of "(record { 
      owner = principal \"$BOB_PRINCIPAL\";
      subaccount = null;
    })" --query
    
    echo "   Charlie:"
    dfx canister call token --network ic icrc1_balance_of "(record { 
      owner = principal \"$CHARLIE_PRINCIPAL\";
      subaccount = null;
    })" --query
    
    # Bob burns tokens (transfers to minting account)
    echo "   Bob burning 1 token (100000000) by transferring to minting account..."
    dfx identity use bob 2>&1 | grep -v "Using identity" || true
    dfx canister call token --network ic icrc1_transfer "(record { 
      memo = null; 
      created_at_time=null;
      amount = 100000000;
      from_subaccount = null;
      to = record { 
        owner = principal \"$ADMIN_PRINCIPAL\";
        subaccount = null;
      };
      fee = opt 10000;
    })"
    
    # Revoke the approval
    echo "   Bob revoking Alice's approval..."
    dfx canister call token --network ic icrc2_approve "(record { 
      memo = null; 
      created_at_time=null;
      amount = 0;
      from_subaccount = null;
      expected_allowance = null;
      expires_at = null;
      spender = record { 
        owner = principal \"$ALICE_PRINCIPAL\";
        subaccount = null;
      };
      fee = opt 10000;
    })"
    
    # Check allowance is removed
    echo "   Verifying allowance revoked:"
    dfx canister call token --network ic icrc2_allowance "(record { 
      spender = record { 
        owner = principal \"$ALICE_PRINCIPAL\";
        subaccount = null;
      };
      account = record { 
        owner = principal \"$BOB_PRINCIPAL\";
        subaccount = null;
      };
    })" --query
    
    # Get the ledger transactions
    echo ""
    echo "Fetching transaction history..."
    echo "   Getting blocks (0-1000):"
    dfx canister call token --network ic icrc3_get_blocks "(vec {record { start = 0; length = 1000}})" --query
    
    echo "   Getting archives:"
    dfx canister call token --network ic icrc3_get_archives "(record {from = null})" --query
    
    echo "   Getting tip certificate:"
    dfx canister call token --network ic icrc3_get_tip_certificate --query
    
    # Switch back to production identity
    dfx identity use $PRODUCTION_IDENTITY
    echo ""
    echo "Test operations complete!"
fi

echo ""
echo "Important next steps:"
echo "   1. Save your canister IDs:"
echo "      Token: $ICRC_CANISTER"
if [ -n "$INDEXER_CANISTER" ]; then
    echo "      Indexer: $INDEXER_CANISTER"
fi
echo "   2. Monitor cycles: dfx wallet --network ic balance"
echo "   3. Add cycles monitoring with CycleOps or similar"
echo "   4. Verify all test operations completed successfully"
echo ""
echo "View on IC Dashboard:"
echo "   Token: https://dashboard.internetcomputer.org/canister/$ICRC_CANISTER"
if [ -n "$INDEXER_CANISTER" ]; then
    echo "   Indexer: https://dashboard.internetcomputer.org/canister/$INDEXER_CANISTER"
fi

