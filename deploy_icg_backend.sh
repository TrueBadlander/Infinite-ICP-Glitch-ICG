#!/usr/bin/env bash
set -euo pipefail

# ─── CONFIG ────────────────────────────────────────────────────────────
CANISTER="icg_backend"

# Identities
ID_ADMIN="admin_wallet"
ID_USER="user_wallet"
ID_DEX="dex_wallet"
ID_MINT="minter_wallet"     # <— new minting account

# Init params (match main.mo)
TOTAL_SUPPLY="10000000000000000"    # 10,000,000 × 10^8
DECIMALS=8
TOKEN_NAME="ICG Token"
TOKEN_SYMBOL="ICG"
TRANSFER_FEE=0
TAX_RATE=5

# Scheduler params (minutes)
SELL_FREQ=1
DIST_FREQ=5

# Swap threshold for tick()
SWAP_THRESHOLD="1000000000"         # 10 ICG == 10*10^8

# Colors
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'

echo -e "${GREEN}=== ICG Token Deploy ===${NC}"

# ─── 1) CREATE IDENTITIES ───────────────────────────────────────────────
echo -e "${YELLOW}1) Creating identities...${NC}"
for ID in $ID_ADMIN $ID_USER $ID_DEX $ID_MINT; do
  dfx identity new "$ID" --disable-encryption 2>/dev/null || true
done

ADMIN_PRINCIPAL=$(dfx identity use "$ID_ADMIN" && dfx identity get-principal)
USER_PRINCIPAL=$(dfx identity use "$ID_USER"  && dfx identity get-principal)
DEX_PRINCIPAL=$(dfx identity use "$ID_DEX"   && dfx identity get-principal)
MINTING_PRINCIPAL=$(dfx identity use "$ID_MINT" && dfx identity get-principal)

echo "  • Admin:    $ADMIN_PRINCIPAL"
echo "  • User:     $USER_PRINCIPAL"
echo "  • DEX:      $DEX_PRINCIPAL"
echo "  • Minter:   $MINTING_PRINCIPAL"
echo

# Auto-detect ICP ledger (local testnet vs. mainnet fallback)
ICP_CANISTER=$(dfx canister id icp_ledger 2>/dev/null || echo "ryjl3-tyaaa-aaaaa-aaaba-cai")
echo "  • ICP Ledger: $ICP_CANISTER"
echo

# ─── 2) DEPLOY CANISTER ─────────────────────────────────────────────────
echo -e "${YELLOW}2) Deploying ICG canister...${NC}"
dfx identity use "$ID_ADMIN"
dfx deploy "$CANISTER" --argument "(
  record {
    initial_mints = vec {
      record {
        account = record { owner = principal \"$ADMIN_PRINCIPAL\"; subaccount = null };
        amount  = $TOTAL_SUPPLY : nat;
      }
    };
    minting_account             = record { owner = principal \"$MINTING_PRINCIPAL\"; subaccount = null };
    token_name                  = \"$TOKEN_NAME\";
    token_symbol                = \"$TOKEN_SYMBOL\";
    decimals                    = $DECIMALS : nat8;
    total_supply                = $TOTAL_SUPPLY : nat;
    transfer_fee                = $TRANSFER_FEE : nat;
    tax_rate                    = $TAX_RATE : nat;
    sell_icg_for_icp_frequency  = $SELL_FREQ : nat;
    distribution_frequency      = $DIST_FREQ   : nat;
    dex_canister_id             = principal \"$DEX_PRINCIPAL\";
    icp_canister_id             = principal \"$ICP_CANISTER\";
  }
)" > /dev/null

ICG_CANISTER_ID=$(dfx canister id "$CANISTER")
echo -e "${GREEN}✅ Deployed at $ICG_CANISTER_ID${NC}\n"

# ─── 3) REVOKE MINTING RIGHTS ────────────────────────────────────────────
echo -e "${YELLOW}3) Black-holing minting account...${NC}"
dfx canister call "$CANISTER" setMintingAccount \
  "(record { owner = principal \"2vxsx-fae\"; subaccount = null })" > /dev/null
echo -e "${GREEN}✅ Minting rights revoked${NC}\n"

echo -e "${GREEN}🎉 ICG canister deployed and initialized!${NC}"
