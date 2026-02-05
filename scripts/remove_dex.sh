#!/bin/bash

# Script to remove a DEX from the ICG token canister
# Usage: ./remove_dex.sh <dex_principal>

set -euo pipefail

# Configuration
NETWORK="${NETWORK:-ic}"
DEX_TO_REMOVE="exkve-2iaaa-aaaar-qb3va-cai"

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${YELLOW}=== Remove DEX from ICG Token Canister ===${NC}"
echo ""

# Get token canister ID
if [ -f "canister_ids.json" ]; then
    TOKEN_CANISTER=$(jq -r '.token.ic' canister_ids.json 2>/dev/null || echo "")
else
    echo -e "${RED}Error: canister_ids.json not found${NC}"
    exit 1
fi

if [ -z "$TOKEN_CANISTER" ]; then
    echo -e "${RED}Error: Could not find token canister ID in canister_ids.json${NC}"
    exit 1
fi

echo "Token Canister: $TOKEN_CANISTER"
echo "DEX to Remove: $DEX_TO_REMOVE"
echo ""

# Check if DEX is currently registered
echo -e "${YELLOW}Checking if DEX is registered...${NC}"
IS_REGISTERED=$(dfx canister --network "$NETWORK" call "$TOKEN_CANISTER" is_registered_dex_public "(principal \"$DEX_TO_REMOVE\")" 2>&1)

if echo "$IS_REGISTERED" | grep -q "true"; then
    echo -e "${GREEN}✓ DEX is currently registered${NC}"
else
    echo -e "${YELLOW}⚠ DEX is not registered (or already removed)${NC}"
    echo "Response: $IS_REGISTERED"
    exit 0
fi

# Show all currently registered DEXes
echo ""
echo -e "${YELLOW}Current registered DEXes:${NC}"
dfx canister --network "$NETWORK" call "$TOKEN_CANISTER" get_registered_dexes --query 2>&1 || echo "Could not retrieve list"

echo ""
read -p "Do you want to remove $DEX_TO_REMOVE? (yes/no): " confirm

if [ "$confirm" != "yes" ]; then
    echo "Operation cancelled"
    exit 0
fi

# Remove the DEX
echo ""
echo -e "${YELLOW}Removing DEX from registry...${NC}"
RESULT=$(dfx canister --network "$NETWORK" call "$TOKEN_CANISTER" admin_remove_dex "(principal \"$DEX_TO_REMOVE\")" 2>&1)

if echo "$RESULT" | grep -qE "true|success"; then
    echo -e "${GREEN}✓ Successfully removed DEX${NC}"
else
    echo -e "${RED}✗ Failed to remove DEX${NC}"
    echo "Response: $RESULT"
    exit 1
fi

# Verify removal
echo ""
echo -e "${YELLOW}Verifying removal...${NC}"
IS_REGISTERED_AFTER=$(dfx canister --network "$NETWORK" call "$TOKEN_CANISTER" is_registered_dex_public "(principal \"$DEX_TO_REMOVE\")" 2>&1)

if echo "$IS_REGISTERED_AFTER" | grep -q "false"; then
    echo -e "${GREEN}✓ Verification successful: DEX is no longer registered${NC}"
else
    echo -e "${RED}✗ Verification failed: DEX may still be registered${NC}"
    echo "Response: $IS_REGISTERED_AFTER"
fi

# Show updated list of DEXes
echo ""
echo -e "${YELLOW}Updated registered DEXes:${NC}"
dfx canister --network "$NETWORK" call "$TOKEN_CANISTER" get_registered_dexes --query 2>&1 || echo "Could not retrieve list"

echo ""
echo -e "${GREEN}Done!${NC}"
