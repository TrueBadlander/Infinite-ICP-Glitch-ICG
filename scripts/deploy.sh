#!/usr/bin/env bash
# =============================================================================
# ICG (Infinite ICP Glitch) — Full Deployment & Configuration Script
# =============================================================================

set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"
if [[ ! -f dfx.json ]]; then
    echo "Missing local dfx.json. Run ./scripts/setup_dfx.sh first." >&2
    exit 1
fi

# ─────────────────────────────────────────────────────────────────────────────
# LOGGING SETUP
# ─────────────────────────────────────────────────────────────────────────────
# deploy.log captures only key events (step headers, ✅ ok, ⚠ warn, ❌ err).
# All dfx compiler / wasm / library output goes to terminal only — keeping the log clean.
LOG_FILE="deploy.log"
: > "$LOG_FILE"  # start fresh

# ─────────────────────────────────────────────────────────────────────────────
# CONSTANTS & CONFIGURATION
# ─────────────────────────────────────────────────────────────────────────────

NETWORK="ic"
TOKEN_CANISTER="icg_ledger"
INDEXER_CANISTER="indexer"

# Reserved memory per core canister (bytes). 256 MiB is ~40x current usage and
# costs roughly 1T cycles/year per canister (storage rate, 13-node subnet). It
# guarantees the balance map and event log can grow even if the subnet runs low.
# Compute allocation is intentionally NOT set here: 1% costs ~315T cycles/year.
# For the launch window use the temporary commands printed in Phase 2b instead.
MEMORY_ALLOCATION="268435456"

# External ICP infrastructure (Immutable)
ICP_LEDGER_ID="ryjl3-tyaaa-aaaaa-aaaba-cai"
ICPSWAP_ROUTER_ID="3xwpq-ziaaa-aaaah-qcn4a-cai"
CMC_ID="rkp4c-7iaaa-aaaaa-aaaca-cai"

# Cycles per canister
# TOKEN_INITIAL_CYCLES / INDEXER_INITIAL_CYCLES are set dynamically in Phase 0 based on Test/Prod mode
# DEPOSIT_CYCLES is set dynamically in Phase 0 based on Test/Prod mode

# ─────────────────────────────────────────────────────────────────────────────
# HELPERS
# ─────────────────────────────────────────────────────────────────────────────

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'

step() {
    echo -e "\n${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BLUE}▶  PHASE $1${NC}"
    echo -e "\n━━ PHASE $1 ━━" >> "$LOG_FILE"
}
ok()   { echo -e "${GREEN}  ✅ $1${NC}";   echo "  ✅ $1" >> "$LOG_FILE"; }
warn() { echo -e "${YELLOW}  ⚠  $1${NC}";  echo "  ⚠  $1" >> "$LOG_FILE"; }
err()  { echo -e "${RED}  ❌ $1${NC}";   echo "  ❌ $1" >> "$LOG_FILE"; exit 1; }
info() { echo "     $1"; }   # terminal only — keeps log free of noise

# Cycles per 1 ICP at the CMC's current rate (1 XDR = 1T cycles). Falls back to a
# conservative 1.5T if the CMC cannot be queried.
cycles_per_icp() {
    local permyriad
    permyriad=$(dfx canister --network "$NETWORK" call "$CMC_ID" get_icp_xdr_conversion_rate --query 2>/dev/null \
        | grep -oE "xdr_permyriad_per_icp = [0-9_]+" | grep -oE "[0-9_]+$" | tr -d _ || true)
    if [ -n "$permyriad" ] && [ "$permyriad" -gt 0 ]; then
        echo $(( permyriad * 100000000 ))
    else
        echo 1500000000000
    fi
}

run_with_auto_topup() {
    local cmd="$1"
    local output exit_code

    while true; do
        set +e
        # tee /dev/tty shows output in real-time on the terminal without going through LOG_FILE
        output=$(eval "$cmd" 2>&1 | tee /dev/tty)
        exit_code=$?
        set -e

        if [ $exit_code -eq 0 ]; then
            # Write only meaningful result lines to log; skip all compiler/wasm/library noise
            echo "$output" | grep -E "(Installed|Deployed|Principal|Error|canister_id|module hash)" \
                | grep -vE "^(Compiling|Building|Downloading|info:|WARN|wasm)" >> "$LOG_FILE" || true
            return 0
        fi

        if echo "$output" | grep -q -i -E "insufficient cycles|out of cycles|insufficientfunds"; then
            warn "Insufficient cycles detected."

            local required_cycles=1000000000000
            if [[ "$cmd" =~ --with-cycles[=[:space:]\"]+([0-9]+) ]]; then
                required_cycles="${BASH_REMATCH[1]}"
            elif [[ "$cmd" =~ deposit-cycles[[:space:]\"]+([0-9]+) ]]; then
                required_cycles="${BASH_REMATCH[1]}"
            fi

            local required_icp
            required_icp=$(awk -v cycles="$required_cycles" -v rate="$(cycles_per_icp)" 'BEGIN { printf "%.4f", (cycles / rate) + 0.05 }')

            local icp_bal
            icp_bal=$(dfx ledger --network "$NETWORK" balance 2>/dev/null | grep -o '[0-9.]*' || echo "0")

            if awk -v bal="$icp_bal" -v req="$required_icp" 'BEGIN { if (bal >= req + 0.0001) exit 0; exit 1 }'; then
                info "Auto-converting $required_icp ICP to cycles..."
                if dfx cycles convert --amount="$required_icp" --network "$NETWORK" >/dev/null 2>&1; then
                    ok "Converted $required_icp ICP → Cycles."
                else
                    warn "Conversion failed. Add a bit more ICP and press [ENTER] to retry."
                    read -r; continue
                fi
            else
                local missing_icp
                missing_icp=$(awk -v req="$required_icp" -v bal="$icp_bal" 'BEGIN { printf "%.4f", req - bal + 0.0002 }')
                warn "Insufficient ICP: have $icp_bal, need $required_icp (missing $missing_icp)."
                echo -e "${YELLOW}  ⏳ Deposit $missing_icp ICP to $DEPLOYER_PRINCIPAL then press [ENTER].${NC}"
                read -r; continue
            fi
            info "Retrying..."
        else
            err "Command failed: $cmd"
        fi
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# USER INPUTS
# ─────────────────────────────────────────────────────────────────────────────

step "0 — Configuration & Inputs"

CURRENT_IDENTITY=$(dfx identity whoami)
echo -e "${YELLOW}Current dfx identity: ${CYAN}$CURRENT_IDENTITY${NC}"
read -rp "  Are you sure you want to deploy using this identity? (y/N): " CONFIRM_ID
if [[ ! "$CONFIRM_ID" =~ ^[Yy]$ ]]; then
    err "Deployment aborted. Switch your identity using 'dfx identity use <name>' and run again."
fi
IDENTITY="$CURRENT_IDENTITY"

if [[ -f canister_ids.json ]] && grep -q "\"$TOKEN_CANISTER\"" canister_ids.json; then
    echo "  Existing IC canister IDs found in canister_ids.json. This run will deploy to them."
    read -rp "  Type UPGRADE to reuse those canisters: " CONFIRM_EXISTING
    [[ "$CONFIRM_EXISTING" == "UPGRADE" ]] || err "Deployment aborted."
fi

echo -e "\n${YELLOW}Please select deployment mode:${NC}"
read -rp "  Deploy for Testing (T) or Production (P)? [T/p]: " DEPLOY_MODE
if [[ "$DEPLOY_MODE" =~ ^[Pp]$ ]]; then
    TOKEN_INITIAL_CYCLES="10000000000000"    # 10T — token
    INDEXER_INITIAL_CYCLES="30000000000000"  # 30T — indexer
    DEPOSIT_CYCLES="0"
    DEFAULT_INDEXER_MIN_CYCLES="25000000000000"  # 25T — indexer enters cycle mode below this
    DEFAULT_INDEXER_TOPUP="2000000000000"        # 2T — manual check_and_topup_cycles only
    DEFAULT_TOKEN_MIN_CYCLES="8000000000000"     # 8T — keeps token > 4T needed to create an ICRC-3 archive
    DEFAULT_TOKEN_TOPUP="2000000000000"          # 2T — sent from indexer cycles when token < threshold
    ok "Production Mode: 10T (token), 30T (indexer)"
else
    TOKEN_INITIAL_CYCLES="1500000000000"     # 1.5T — token
    INDEXER_INITIAL_CYCLES="1500000000000"   # 1.5T — indexer
    DEPOSIT_CYCLES="0"
    DEFAULT_INDEXER_MIN_CYCLES="500000000000"    # 0.5T
    DEFAULT_INDEXER_TOPUP="500000000000"         # 0.5T
    DEFAULT_TOKEN_MIN_CYCLES="500000000000"      # 0.5T
    DEFAULT_TOKEN_TOPUP="500000000000"           # 0.5T
    ok "Testing Mode: 1.5T (token), 1.5T (indexer)"
fi

echo -e "\n${YELLOW}Please provide the following addresses:${NC}"
read -rp "  Master Wallet Principal (to receive the minted supply): " MINT_TO_PRINCIPAL
[[ -z "$MINT_TO_PRINCIPAL" ]] && err "Master Wallet Principal is required!"

read -rp "  Team Wallet Principal (to receive the 0.5% team fee): " TEAM_PRINCIPAL
[[ -z "$TEAM_PRINCIPAL" ]] && err "Team Wallet Principal is required!"

echo -e "\n${YELLOW}Please configure the Auto-Topup parameters (or press Enter for defaults):${NC}"
read -rp "  Indexer Min Cycles Threshold [Default: $DEFAULT_INDEXER_MIN_CYCLES]: " INDEXER_MIN_CYCLES
INDEXER_MIN_CYCLES=${INDEXER_MIN_CYCLES:-$DEFAULT_INDEXER_MIN_CYCLES}

read -rp "  Indexer Topup Amount [Default: $DEFAULT_INDEXER_TOPUP]: " INDEXER_TOPUP_AMOUNT
INDEXER_TOPUP_AMOUNT=${INDEXER_TOPUP_AMOUNT:-$DEFAULT_INDEXER_TOPUP}

read -rp "  Token Min Cycles Threshold [Default: $DEFAULT_TOKEN_MIN_CYCLES]: " TOKEN_MIN_CYCLES
TOKEN_MIN_CYCLES=${TOKEN_MIN_CYCLES:-$DEFAULT_TOKEN_MIN_CYCLES}

read -rp "  Token Topup Amount [Default: $DEFAULT_TOKEN_TOPUP]: " TOKEN_TOPUP_AMOUNT
TOKEN_TOPUP_AMOUNT=${TOKEN_TOPUP_AMOUNT:-$DEFAULT_TOKEN_TOPUP}

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 1 — PREFLIGHT
# ─────────────────────────────────────────────────────────────────────────────

step "1 — Preflight Checks"

info "Checking if dfx is installed..."
if ! command -v dfx &> /dev/null; then
    err "dfx is not installed. Please install from https://internetcomputer.org/docs/current/developer-docs/setup/install"
fi

info "Checking identity..."
dfx identity use "$IDENTITY"
DEPLOYER_PRINCIPAL=$(dfx identity get-principal)
ok "Identity: $DEPLOYER_PRINCIPAL"

# Validate that the mint recipient is not the deployer principal
if [[ "$MINT_TO_PRINCIPAL" == "$DEPLOYER_PRINCIPAL" ]]; then
    err "Master Wallet Principal CANNOT be the same as the Deployer Principal ($DEPLOYER_PRINCIPAL)!\n     Under ICRC-1 standards, the minting account cannot hold tokens directly."
fi

INITIAL_ICP_BALANCE=$(dfx ledger --network "$NETWORK" balance 2>/dev/null | grep -o '[0-9.]*' || echo "0")
ok "Initial ICP Balance: $INITIAL_ICP_BALANCE ICP"

# Cycles needed for canister creation (+0.5T creation fee margin per canister), minus cycles
# already in the deployer's cycles ledger account, converted to ICP at the live CMC rate.
CYCLES_PER_ICP=$(cycles_per_icp)
CYCLES_BALANCE=$(dfx cycles balance --network "$NETWORK" --precise 2>/dev/null | grep -oE "^[0-9]+" || echo "0")
NEEDED_CYCLES=$(( TOKEN_INITIAL_CYCLES + INDEXER_INITIAL_CYCLES + 1000000000000 ))
MIN_REQUIRED_ICP=$(awk -v need="$NEEDED_CYCLES" -v have="$CYCLES_BALANCE" -v rate="$CYCLES_PER_ICP" \
    'BEGIN { d = need - have; if (d < 0) d = 0; printf "%.4f", d / rate + (d > 0 ? 0.1 : 0) }')
info "Rate: 1 ICP = $(awk -v r="$CYCLES_PER_ICP" 'BEGIN { printf "%.3f", r / 1e12 }')T cycles. Cycles on hand: $CYCLES_BALANCE."
if awk -v bal="$INITIAL_ICP_BALANCE" -v min="$MIN_REQUIRED_ICP" 'BEGIN { if (bal < min) exit 0; exit 1 }'; then
    warn "You have $INITIAL_ICP_BALANCE ICP but this deploy needs about $MIN_REQUIRED_ICP ICP. Top up $DEPLOYER_PRINCIPAL first."
    read -rp "  Continue anyway? (y/N): " CONTINUE_LOW
    [[ "$CONTINUE_LOW" =~ ^[Yy]$ ]] || err "Deployment aborted: insufficient ICP."
else
    ok "Preflight ICP balance check passed (need ~$MIN_REQUIRED_ICP ICP)."
fi

echo -e "\n${BLUE}==========================================${NC}"
echo -e "${BLUE}Deployment Configuration Summary${NC}"
echo -e "${BLUE}==========================================${NC}"
echo -e "  Network:                $NETWORK"
echo -e "  Identity:               $IDENTITY"
echo -e "  Deployer Principal:     $DEPLOYER_PRINCIPAL"
echo -e "  Master Wallet:          $MINT_TO_PRINCIPAL"
echo -e "  Team Fee Account:       $TEAM_PRINCIPAL"
echo -e "  Cycles (token):         $(awk -v c="$TOKEN_INITIAL_CYCLES" 'BEGIN { printf "%g", c / 1e12 }')T"
echo -e "  Cycles (indexer):       $(awk -v c="$INDEXER_INITIAL_CYCLES" 'BEGIN { printf "%g", c / 1e12 }')T"
echo -e "${BLUE}==========================================${NC}\n"
{ echo ""; echo "=== Deployment Config ==="; echo "  Network:            $NETWORK"; echo "  Identity:           $IDENTITY"; echo "  Deployer:           $DEPLOYER_PRINCIPAL"; echo "  Master Wallet:      $MINT_TO_PRINCIPAL"; echo "  Team Fee Account:   $TEAM_PRINCIPAL"; echo "  Cycles token:       $TOKEN_INITIAL_CYCLES"; echo "  Cycles indexer:     $INDEXER_INITIAL_CYCLES"; } >> "$LOG_FILE"

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 2 — CREATE CANISTERS
# ─────────────────────────────────────────────────────────────────────────────

step "2 — Create Canisters on IC Mainnet"

if [ -f "canister_ids.json" ] && grep -q "\"$TOKEN_CANISTER\"" canister_ids.json; then
    info "canister_ids.json found. Canisters are already created. Skipping creation and cycle deposit."
    TOKEN_ID=$(dfx canister id "$TOKEN_CANISTER"   --network "$NETWORK")
    INDEXER_ID=$(dfx canister id "$INDEXER_CANISTER" --network "$NETWORK")
    ok "Token:   $TOKEN_ID"
    ok "Indexer: $INDEXER_ID"
else
    info "Creating Token Canister..."
    run_with_auto_topup "dfx canister create \"$TOKEN_CANISTER\" --network \"$NETWORK\" --with-cycles \"$TOKEN_INITIAL_CYCLES\""

    info "Creating Indexer Canister..."
    run_with_auto_topup "dfx canister create \"$INDEXER_CANISTER\" --network \"$NETWORK\" --with-cycles \"$INDEXER_INITIAL_CYCLES\""

    TOKEN_ID=$(dfx canister id "$TOKEN_CANISTER"   --network "$NETWORK")
    INDEXER_ID=$(dfx canister id "$INDEXER_CANISTER" --network "$NETWORK")
    ok "Token:   $TOKEN_ID"
    ok "Indexer: $INDEXER_ID"

    if [ "$DEPOSIT_CYCLES" -gt 0 ]; then
        info "Checking cycle balances before depositing..."

        for canister in "$TOKEN_CANISTER" "$INDEXER_CANISTER"; do
            # Extract cycle balance (in digits, ignoring underscores)
            current_cycles=$(dfx canister status "$canister" --network "$NETWORK" 2>/dev/null | grep "Balance:" | grep -o '[0-9_]*' | tr -d '_' | head -n 1 || echo "0")

            if [ -n "$current_cycles" ] && [ "$current_cycles" -ge 500000000000 ]; then
                ok "$canister already has $(($current_cycles / 1000000000))B cycles. Skipping deposit."
            else
                info "Depositing additional cycles to $canister..."
                run_with_auto_topup "dfx canister deposit-cycles \"$DEPOSIT_CYCLES\" \"$canister\" --network \"$NETWORK\""
            fi
        done
    else
        info "Skipping additional cycle deposit (DEPOSIT_CYCLES is 0 for testing)."
    fi
fi

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 2b — RESOURCE ALLOCATION (memory reservation; compute left at 0%)
# ─────────────────────────────────────────────────────────────────────────────

step "2b — Reserve Memory Allocation"

for canister in "$TOKEN_CANISTER" "$INDEXER_CANISTER"; do
    current_alloc=$(dfx canister status "$canister" --network "$NETWORK" 2>/dev/null | grep "Memory allocation:" | grep -o '[0-9_]*' | tr -d '_' | head -n 1 || echo "0")
    if [ -n "$current_alloc" ] && [ "$current_alloc" -ge "$MEMORY_ALLOCATION" ]; then
        ok "$canister already reserves $(($current_alloc / 1048576)) MiB. Skipping."
    else
        dfx canister update-settings "$canister" --memory-allocation "$MEMORY_ALLOCATION" --network "$NETWORK"
        ok "$canister memory allocation set to $(($MEMORY_ALLOCATION / 1048576)) MiB."
    fi
done

info "Compute allocation stays at 0% (continuous cost). For the launch window, run ~1h before launch:"
info "  dfx canister update-settings $TOKEN_CANISTER   --compute-allocation 10 --network $NETWORK"
info "  dfx canister update-settings $INDEXER_CANISTER --compute-allocation 10 --network $NETWORK"
info "and revert once public trading is open:"
info "  dfx canister update-settings $TOKEN_CANISTER   --compute-allocation 0 --network $NETWORK"
info "  dfx canister update-settings $INDEXER_CANISTER --compute-allocation 0 --network $NETWORK"

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 3 — DEPLOY CODE
# ─────────────────────────────────────────────────────────────────────────────

step "3 — Deploy Code"

info "Deploying Token Code... (build output shown in terminal only)"
run_with_auto_topup "dfx deploy --yes \"$TOKEN_CANISTER\" --network \"$NETWORK\""
ok "Token deployed."

info "Deploying Indexer Code..."
run_with_auto_topup "dfx deploy --yes \"$INDEXER_CANISTER\" --network \"$NETWORK\""
ok "Indexer deployed."

ok "All canisters deployed."

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 4 — TOKEN ADMIN SETUP
# ─────────────────────────────────────────────────────────────────────────────

step "4 — Token Admin Setup"

dfx canister call "$TOKEN_CANISTER" admin_init --network "$NETWORK"
ok "admin_init done."

dfx canister call "$TOKEN_CANISTER" admin_set_indexer_account \
  "(record { owner = principal \"$INDEXER_ID\"; subaccount = null })" \
  --network "$NETWORK"
ok "Indexer account set as tax-exempt."

dfx canister call "$TOKEN_CANISTER" admin_set_treasury \
  "(record { owner = principal \"$INDEXER_ID\"; subaccount = null })" \
  --network "$NETWORK"
ok "Treasury set to Indexer."

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 5 — MINT INITIAL SUPPLY
# ─────────────────────────────────────────────────────────────────────────────

step "5 — Mint Initial Supply"

BEFORE_MINT_BALANCE=$(dfx canister call "$TOKEN_CANISTER" icrc1_balance_of "(record { owner = principal \"$MINT_TO_PRINCIPAL\"; subaccount = null })" --network "$NETWORK" 2>/dev/null | grep -o '[0-9_]*' || echo "0")
ok "Master Wallet ICG Balance (Before Mint): $BEFORE_MINT_BALANCE"

# The mint is the token's whole max_supply, so it can only ever succeed once.
# On a re-run (supply already minted) skip it instead of failing.
CURRENT_SUPPLY=$(dfx canister call "$TOKEN_CANISTER" icrc1_total_supply --network "$NETWORK" --query 2>/dev/null | grep -oE "[0-9_]+" | head -n1 | tr -d _ || echo "0")
if [ -n "$CURRENT_SUPPLY" ] && [ "$CURRENT_SUPPLY" -gt 0 ]; then
    warn "Total supply is already $CURRENT_SUPPLY e8s. Skipping mint (re-run)."
else
    info "Minting 1,000,000,000 ICG to Master Wallet: $MINT_TO_PRINCIPAL"

    MINT_RESULT=$(dfx canister call "$TOKEN_CANISTER" mint \
      "(record {
        to = record { owner = principal \"$MINT_TO_PRINCIPAL\"; subaccount = null };
        amount = 100_000_000_000_000_000 : nat;
        memo = null;
        created_at_time = null
      })" --network "$NETWORK" 2>&1)

    if echo "$MINT_RESULT" | grep -q "Ok ="; then
        ok "Mint transaction successful."
    else
        err "Mint transaction failed!\n     Result: $MINT_RESULT"
    fi
fi

AFTER_MINT_BALANCE=$(dfx canister call "$TOKEN_CANISTER" icrc1_balance_of "(record { owner = principal \"$MINT_TO_PRINCIPAL\"; subaccount = null })" --network "$NETWORK" 2>/dev/null | grep -o '[0-9_]*' || echo "unknown")
ok "Master Wallet ICG Balance (After Mint): $AFTER_MINT_BALANCE"

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 6 — DEX WHITELIST (the ICPSwap pool is registered after it is created)
# ─────────────────────────────────────────────────────────────────────────────

step "6 — DEX Whitelist"
info "Note: register the ICPSwap pool with admin_add_dex once it is created."
info "Whitelisting the core required DEX canisters now..."

dfx canister call "$TOKEN_CANISTER" admin_add_dex "(principal \"$INDEXER_ID\")" --network "$NETWORK"
ok "Whitelisted: Indexer"

dfx canister call "$TOKEN_CANISTER" admin_add_dex "(principal \"$ICP_LEDGER_ID\")" --network "$NETWORK"
ok "Whitelisted: ICP Ledger"

dfx canister call "$TOKEN_CANISTER" admin_add_dex "(principal \"$ICPSWAP_ROUTER_ID\")" --network "$NETWORK"
ok "Whitelisted: ICPSwap Router"

# Do NOT call admin_set_bot_blocking here: its first call ends the launch phase whatever
# the argument. Launch phase + bot blocking start ON; call it when public trading opens.
STATUS=$(dfx canister call "$TOKEN_CANISTER" get_bot_blocking_status --network "$NETWORK" --query 2>/dev/null || echo "Err")
if [ "$STATUS" = "(true, true)" ]; then
    ok "Launch phase ON, bot blocking ON (call admin_set_bot_blocking to open trading)."
else
    err "Expected launch phase + bot blocking ON, got: $STATUS"
fi

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 7 — LINK INDEXER
# ─────────────────────────────────────────────────────────────────────────────

step "7 — Link Indexer"

# Sets both the sync target and token_canister_id (used for token cycle monitoring)
dfx canister call "$INDEXER_CANISTER" admin_set_token_canister \
  "(principal \"$TOKEN_ID\")" --network "$NETWORK"
ok "Token canister linked (balance sync + cycle monitoring)."

dfx canister call "$INDEXER_CANISTER" admin_set_icp_canister \
  "(principal \"$ICP_LEDGER_ID\")" --network "$NETWORK"
ok "ICP Ledger linked."

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 8 — CONFIGURE INDEXER ECONOMICS
# ─────────────────────────────────────────────────────────────────────────────

step "8 — Configure Indexer Economic Parameters"

dfx canister call "$INDEXER_CANISTER" admin_set_team_fee_account \
  "(record { owner = principal \"$TEAM_PRINCIPAL\"; subaccount = null })" \
  --network "$NETWORK"
ok "Team fee account set to: $TEAM_PRINCIPAL"

# Tax split (of the 5% tax, as % of trade volume) is fixed in Indexer.mo, no setters:
#   team 0.5% | burn 0.5% normal mode (swap_burn_rate_percent = 10) | burn 0.25% cycle mode (reduced_burn_rate_percent = 5)
info "Tax split (built into Indexer.mo): team 0.5%, burn 0.5% normal / 0.25% cycle mode."

dfx canister call "$INDEXER_CANISTER" admin_set_min_reward_threshold "(10_000 : nat)" --network "$NETWORK"
ok "Dust filter (min reward) set to 0.0001 ICP."

# Determine Swap Direction based on ICPSwap sorting logic (lexicographical comparison of Canister IDs)
if [[ "$TOKEN_ID" < "$ICP_LEDGER_ID" ]]; then
    # ICG is Token0, ICP is Token1
    ZERO_FOR_ONE="true"
else
    # ICP is Token0, ICG is Token1
    ZERO_FOR_ONE="false"
fi

dfx canister call "$INDEXER_CANISTER" admin_set_swap_zero_for_one "($ZERO_FOR_ONE)" --network "$NETWORK"
ok "Swap direction dynamically set to zero_for_one = $ZERO_FOR_ONE (ICG → ICP)."

dfx canister call "$INDEXER_CANISTER" admin_set_parallel_transfer_limit "(20 : nat)" --network "$NETWORK"
ok "Parallel transfer limit set to 20."

dfx canister call "$INDEXER_CANISTER" admin_set_token_fees "(10000 : nat, 10000 : nat)" --network "$NETWORK"
ok "Token fees verified: ICG=10000 e8s, ICP=10000 e8s."

# ─────────────────────────────────────────────────────────────────────────────
# ─────────────────────────────────────────────────────────────────────────────
# PHASE 10 — INDEXER CYCLE AUTO-TOPUP
# ─────────────────────────────────────────────────────────────────────────────

step "10 — Indexer Cycle Auto-Topup"

dfx canister call "$INDEXER_CANISTER" admin_set_auto_topup_enabled "(true)" --network "$NETWORK"
dfx canister call "$INDEXER_CANISTER" admin_set_min_cycles_threshold "($INDEXER_MIN_CYCLES : nat)" --network "$NETWORK"
dfx canister call "$INDEXER_CANISTER" admin_set_topup_amount_cycles "($INDEXER_TOPUP_AMOUNT : nat)" --network "$NETWORK"
dfx canister call "$INDEXER_CANISTER" admin_set_min_icp_reserve "(50_000_000 : nat)" --network "$NETWORK"
dfx canister call "$INDEXER_CANISTER" admin_set_target_canister_for_topup "(principal \"$INDEXER_ID\")" --network "$NETWORK"

ok "Indexer Auto-Topup ENABLED."
info "Trigger Threshold: $INDEXER_MIN_CYCLES cycles"
info "Topup Amount: $INDEXER_TOPUP_AMOUNT cycles"

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 11 — TOKEN CYCLE AUTO-TOPUP
# ─────────────────────────────────────────────────────────────────────────────

step "11 — Token Canister Cycle Auto-Topup"

dfx canister call "$INDEXER_CANISTER" admin_set_token_auto_topup "(true)" --network "$NETWORK"
dfx canister call "$INDEXER_CANISTER" admin_set_token_min_cycles "($TOKEN_MIN_CYCLES : nat)" --network "$NETWORK"
dfx canister call "$INDEXER_CANISTER" admin_set_token_topup_amount "($TOKEN_TOPUP_AMOUNT : nat)" --network "$NETWORK"

ok "Token Auto-Topup ENABLED."
info "Trigger Threshold: $TOKEN_MIN_CYCLES cycles"
info "Topup Amount: $TOKEN_TOPUP_AMOUNT cycles"

# ─────────────────────────────────────────────────────────────────────────────
# PHASE 12 — FINAL VERIFICATION
# ─────────────────────────────────────────────────────────────────────────────

step "12 — Final Verification"

echo ""
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  DEPLOYMENT SUMMARY${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  Token Canister:   ${YELLOW}$TOKEN_ID${NC}"
echo -e "  Indexer Canister: ${YELLOW}$INDEXER_ID${NC}"
echo -e "  ICP Ledger:       ${YELLOW}$ICP_LEDGER_ID${NC}"
echo -e "  ICPSwap Router:   ${YELLOW}$ICPSWAP_ROUTER_ID${NC}"
echo ""

if [ "$NETWORK" = "ic" ]; then
    echo -e "${BLUE}==========================================${NC}"
    echo -e "${BLUE}Canister URLs (Mainnet)${NC}"
    echo -e "${BLUE}==========================================${NC}"
    echo -e "  Token Dashboard:   ${CYAN}https://dashboard.internetcomputer.org/canister/$TOKEN_ID${NC}"
    echo -e "  Token Candid UI:   ${CYAN}https://a4gq6-oaaaa-aaaab-qaa4q-cai.raw.icp0.io/?id=$TOKEN_ID${NC}"
    echo -e "  Indexer Dashboard: ${CYAN}https://dashboard.internetcomputer.org/canister/$INDEXER_ID${NC}"
    echo -e "  Indexer Candid UI: ${CYAN}https://a4gq6-oaaaa-aaaab-qaa4q-cai.raw.icp0.io/?id=$INDEXER_ID${NC}"
    echo ""
fi

info "Checking Token Info..."
TOKEN_NAME=$(dfx canister call "$TOKEN_CANISTER" icrc1_name --network "$NETWORK" --query 2>/dev/null | grep -o '"[^"]*"' | tr -d '"' || echo "N/A")
TOKEN_SYMBOL=$(dfx canister call "$TOKEN_CANISTER" icrc1_symbol --network "$NETWORK" --query 2>/dev/null | grep -o '"[^"]*"' | tr -d '"' || echo "N/A")
TOKEN_DECIMALS=$(dfx canister call "$TOKEN_CANISTER" icrc1_decimals --network "$NETWORK" --query 2>/dev/null | grep -o '[0-9]*' || echo "N/A")
TOKEN_FEE=$(dfx canister call "$TOKEN_CANISTER" icrc1_fee --network "$NETWORK" --query 2>/dev/null | grep -o '[0-9]*' || echo "N/A")
TOKEN_SUPPLY=$(dfx canister call "$TOKEN_CANISTER" icrc1_total_supply --network "$NETWORK" --query 2>/dev/null | grep -o '[0-9]*' || echo "N/A")

echo -e "\n${BLUE}==========================================${NC}"
echo -e "${BLUE}Token Information${NC}"
echo -e "${BLUE}==========================================${NC}"
echo -e "  Name:         $TOKEN_NAME"
echo -e "  Symbol:       $TOKEN_SYMBOL"
echo -e "  Decimals:     $TOKEN_DECIMALS"
echo -e "  Fee:          $TOKEN_FEE"
echo -e "  Total Supply: $TOKEN_SUPPLY"
echo -e "${BLUE}==========================================${NC}\n"

echo -e "\n${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  FETCHING LIVE NETWORK CONFIGURATION...${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

INDEXER_STATUS=$(dfx canister call "$INDEXER_CANISTER" status --network "$NETWORK" --query 2>/dev/null || echo "Err")
INDEXER_CYCLES_STAT=$(dfx canister call "$INDEXER_CANISTER" cycle_status --network "$NETWORK" --query 2>/dev/null || echo "Err")
TOKEN_CYCLES_STAT=$(dfx canister call "$INDEXER_CANISTER" get_token_cycle_status --network "$NETWORK" --query 2>/dev/null || echo "Err")

# Parse Timers
T_SYNC=$(echo "$INDEXER_STATUS" | grep -o 'balanceSyncTimerRunning = [a-z]*' | cut -d' ' -f3 || echo "unknown")
T_DIST=$(echo "$INDEXER_STATUS" | grep -o 'distributionTimerRunning = [a-z]*' | cut -d' ' -f3 || echo "unknown")
T_SWAP=$(echo "$INDEXER_STATUS" | grep -o 'swapTimerRunning = [a-z]*' | cut -d' ' -f3 || echo "unknown")
T_TOKC=$(echo "$TOKEN_CYCLES_STAT" | grep -o 'timer_running = [a-z]*' | cut -d' ' -f3 || echo "unknown")

echo -e "\n${BLUE}[ 1/4 ] Timers Status (Live from Network)${NC}"
[[ "$T_SYNC" == "true" ]] && ok "Balance Sync Timer:  RUNNING" || warn "Balance Sync Timer: STOPPED ($T_SYNC)"
[[ "$T_DIST" == "true" ]] && ok "Distribution Timer:  RUNNING" || warn "Distribution Timer: STOPPED ($T_DIST)"
[[ "$T_SWAP" == "true" ]] && ok "Swap Timer:          RUNNING" || warn "Swap Timer: STOPPED ($T_SWAP)"
[[ "$T_TOKC" == "true" ]] && ok "Token Cycle Timer:   RUNNING" || warn "Token Cycle Timer: STOPPED ($T_TOKC)"

# Parse Economics
SWAP_DIR=$(echo "$INDEXER_STATUS" | grep -o 'swapZeroForOne = [a-z]*' | cut -d' ' -f3 || echo "unknown")
BURN_RATE=$(echo "$INDEXER_STATUS" | grep -o 'swapBurnRatePercent = [0-9_]*' | cut -d' ' -f3 | tr -d '_' || echo "unknown")
MIN_REWARD=$(echo "$INDEXER_STATUS" | grep -o 'minRewardThreshold = [0-9_]*' | cut -d' ' -f3 | tr -d '_' || echo "unknown")

echo -e "\n${BLUE}[ 2/4 ] Economic Configuration${NC}"
echo -e "  Swap Zero For One: $SWAP_DIR"
echo -e "  Burn Rate:         $BURN_RATE%"
echo -e "  Min Reward Dust:   $MIN_REWARD e8s"

# Parse Auto-Topup Indexer
I_AUTO=$(echo "$INDEXER_CYCLES_STAT" | grep -o 'autoTopupEnabled = [a-z]*' | cut -d' ' -f3 || echo "unknown")
I_MIN=$(echo "$INDEXER_CYCLES_STAT" | grep -o 'minCyclesThreshold = [0-9_]*' | cut -d' ' -f3 | tr -d '_' || echo "unknown")
I_AMT=$(echo "$INDEXER_CYCLES_STAT" | grep -o 'topupAmountCycles = [0-9_]*' | cut -d' ' -f3 | tr -d '_' || echo "unknown")
I_RSV=$(echo "$INDEXER_CYCLES_STAT" | grep -o 'minIcpReserve = [0-9_]*' | cut -d' ' -f3 | tr -d '_' || echo "unknown")

echo -e "\n${BLUE}[ 3/4 ] Indexer Auto-Topup${NC}"
echo -e "  Enabled:          $I_AUTO"
echo -e "  Trigger at:       $I_MIN Cycles"
echo -e "  Topup Amount:     $I_AMT Cycles"
echo -e "  ICP Reserve:      $I_RSV e8s"

# Parse Auto-Topup Token
T_AUTO=$(echo "$TOKEN_CYCLES_STAT" | grep -o 'auto_topup_enabled = [a-z]*' | cut -d' ' -f3 || echo "unknown")
T_MIN=$(echo "$TOKEN_CYCLES_STAT" | grep -o 'min_threshold = [0-9_]*' | cut -d' ' -f3 | tr -d '_' || echo "unknown")
T_AMT=$(echo "$TOKEN_CYCLES_STAT" | grep -o 'topup_amount = [0-9_]*' | cut -d' ' -f3 | tr -d '_' || echo "unknown")

echo -e "\n${BLUE}[ 4/4 ] Token Auto-Topup${NC}"
echo -e "  Enabled:          $T_AUTO"
echo -e "  Trigger at:       $T_MIN Cycles"
echo -e "  Topup Amount:     $T_AMT Cycles"

echo -e "\n${BLUE}==========================================${NC}"
echo -e "${BLUE}Final Balances & Cycles${NC}"
echo -e "${BLUE}==========================================${NC}"
TOKEN_BAL=$(dfx canister status "$TOKEN_CANISTER" --network "$NETWORK" 2>&1 | grep -i "Balance:" | grep -o '[0-9_]*' | tr -d '_' | head -n1 || echo "Err")
ok "Token Cycles:   $TOKEN_BAL"

INDEXER_BAL=$(dfx canister status "$INDEXER_CANISTER" --network "$NETWORK" 2>&1 | grep -i "Balance:" | grep -o '[0-9_]*' | tr -d '_' | head -n1 || echo "Err")
ok "Indexer Cycles: $INDEXER_BAL"

FINAL_ICP_BALANCE=$(dfx ledger --network "$NETWORK" balance 2>/dev/null || echo "unknown")
echo -e "  Initial ICP:  $INITIAL_ICP_BALANCE"
echo -e "  Final ICP:    $FINAL_ICP_BALANCE"
echo -e "${BLUE}==========================================${NC}"
{ echo ""; echo "=== Final Cycles ==="; echo "  Token:   $TOKEN_BAL"; echo "  Indexer: $INDEXER_BAL"; echo "  ICP spent: was=$INITIAL_ICP_BALANCE now=$FINAL_ICP_BALANCE"; } >> "$LOG_FILE"

echo -e "\n${GREEN}  ✅ DEPLOYMENT COMPLETE!${NC}"

echo -e "\n${BLUE}==========================================${NC}"
echo -e "${BLUE}Next Steps & Helper Commands${NC}"
echo -e "${BLUE}==========================================${NC}"
echo -e "  1. Check Master Wallet ICG Balance:"
echo -e "     ${CYAN}dfx canister call $TOKEN_ID icrc1_balance_of '(record {owner=principal \"$MINT_TO_PRINCIPAL\"; subaccount=null})' --network $NETWORK --query${NC}"
echo ""
echo -e "  2. Check Indexer status (timers, swap config) and cycles:"
echo -e "     ${CYAN}dfx canister call $INDEXER_ID status --network $NETWORK --query${NC}"
echo -e "     ${CYAN}dfx canister call $INDEXER_ID cycle_status --network $NETWORK --query${NC}"
echo ""
echo -e "  3. Start the indexer timers (all four are stopped after deploy):"
echo -e "     ${CYAN}./scripts/start_timers.sh${NC}"
echo -e "${BLUE}==========================================${NC}\n"
