#!/bin/bash

# Shared configuration for swap tax tests

# Canister IDs (mainnet by default)
TOKEN_CANISTER_ID="ueasw-kyaaa-aaaap-qqgka-cai"
TICP_CANISTER_ID="v3ibb-jaaaa-aaaap-qqgoq-cai"
INDEXER_CANISTER_ID="udbuc-haaaa-aaaap-qqgkq-cai"
POOL_CANISTER_ID="rm7cu-fiaaa-aaaar-qbyha-cai"

# Identities
ADMIN_IDENTITY="testID"
USER_IDENTITY="alice"

# Tax configuration
TAX_RATE_PERCENT=5
TAX_TOLERANCE=0.001   # 0.1%

# Default network (override via export NETWORK=ic/local/etc.)
NETWORK="${NETWORK:-ic}"

# Require explicit confirmation for mainnet mutations
require_mainnet_confirmation() {
  if [[ "$NETWORK" == "ic" && "$CONFIRM_MAINNET" != "1" ]]; then
    echo "ERROR: Refusing to run against mainnet without CONFIRM_MAINNET=1"
    exit 1
  fi
}

