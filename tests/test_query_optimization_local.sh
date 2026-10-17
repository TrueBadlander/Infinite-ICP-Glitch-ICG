#!/bin/bash
# Local-replica test for the indexer query optimizations + query-as-update gate.
# Runs against NETWORK=local only. Never touches mainnet.
cd "$(dirname "$0")/.."
export DFX_WARNING=-mainnet_plaintext_identity
NET="--network local"
PASS=0; FAIL=0
ok()   { echo "PASS: $1"; PASS=$((PASS+1)); }
bad()  { echo "FAIL: $1"; echo "      $2" | head -3; FAIL=$((FAIL+1)); }
q()    { dfx canister $NET call "$@" --query 2>&1 | grep -v -i deprecated; }
u()    { dfx canister $NET call "$@" 2>&1 | grep -v -i deprecated; }
accounts_of() { echo "$1" | grep -oE "accounts = [0-9_]+" | grep -oE "[0-9_]+" | tr -d _; }

dfx identity use default >/dev/null 2>&1
DEPLOYER=$(dfx identity get-principal)
ALICE=$(dfx identity get-principal --identity alice)
BOB=$(dfx identity get-principal --identity bob)

echo "== deploy =="
dfx deploy $NET icg_ledger --argument '(null)' --no-wallet 2>&1 | grep -E "error|Deployed|Installing|Upgrad" | grep -vi deprecated
dfx deploy $NET indexer --no-wallet 2>&1 | grep -E "error|Deployed|Installing|Upgrad" | grep -vi deprecated
TOKEN=$(dfx canister $NET id icg_ledger); INDEXER=$(dfx canister $NET id indexer)
echo "token=$TOKEN indexer=$INDEXER deployer=$DEPLOYER"

echo "== init + mint =="
u icg_ledger admin_init >/dev/null
echo "end launch phase: $(u icg_ledger admin_set_bot_blocking '(false)')"
xfer() { u icg_ledger icrc1_transfer "(record { to = record { owner = principal \"$1\"; subaccount = null }; amount = $2; fee = null; memo = null; from_subaccount = null; created_at_time = null })"; }
echo "alice:   $(xfer $ALICE 100_000_000_000)"
echo "bob:     $(xfer $BOB    50_000_000_000)"
echo "indexer: $(xfer $INDEXER 10_000_000_000)   # stands in for the indexer's ICP balance"
u indexer admin_set_token_canister "(principal \"$TOKEN\")" >/dev/null
u indexer admin_set_icp_canister   "(principal \"$TOKEN\")" >/dev/null   # ICG ledger doubles as 'ICP' ledger locally

echo "== 1. cached count before any sync =="
S=$(q indexer status); A=$(accounts_of "$S")
[ "$A" = "0" ] && ok "status().accounts = 0 before sync (cached default)" || bad "expected 0 before sync, got '$A'" "$S"

echo "== 2. cached count after manual sync (admin_tick) =="
T=$(u indexer admin_tick); echo "   admin_tick: $(echo "$T" | head -1)"
S=$(q indexer status); A=$(accounts_of "$S")
[ "$A" = "2" ] && ok "status().accounts = 2 after sync (alice, bob; indexer canister excluded)" || bad "expected 2 after sync, got '$A'" "$S"

echo "== 3. get_rewards_preview top-K (owner call) =="
P=$(u indexer get_rewards_preview "(0, 10)")
TOT=$(echo "$P" | grep -oE "totalAccounts = [0-9_]+" | grep -oE "[0-9_]+" | tr -d _)
FIRST_OWNER=$(echo "$P" | grep -oE "principal \"[a-z0-9-]+\"" | head -1 | grep -oE "\"[a-z0-9-]+\"" | tr -d '"')
REWARDS=$(echo "$P" | grep -oE "reward = [0-9_]+" | grep -oE "[0-9_]+" | tr -d _ | tr '\n' ' ')
echo "   totalAccounts=$TOT rewards(desc)=[$REWARDS] first=$FIRST_OWNER"
[ "$TOT" = "2" ] && ok "totalAccounts = 2" || bad "totalAccounts expected 2, got '$TOT'" "$P"
[ "$FIRST_OWNER" = "$ALICE" ] && ok "page[0] is alice (largest balance -> largest reward)" || bad "page[0] expected alice ($ALICE)" "$P"
R1=$(echo $REWARDS | awk '{print $1}'); R2=$(echo $REWARDS | awk '{print $2}')
[ -n "$R1" ] && [ -n "$R2" ] && [ "$R1" -gt "$R2" ] && ok "rewards strictly descending ($R1 > $R2)" || bad "rewards not descending" "$REWARDS"
P1=$(u indexer get_rewards_preview "(1, 10)"); N1=$(echo "$P1" | grep -c "reward =")
[ "$N1" = "1" ] && ok "offset=1 returns exactly 1 row (bob)" || bad "offset=1 expected 1 row, got $N1" "$P1"
P5=$(u indexer get_rewards_preview "(5, 10)"); N5=$(echo "$P5" | grep -c "reward ="); T5=$(echo "$P5" | grep -oE "totalAccounts = [0-9_]+" | grep -oE "[0-9_]+")
[ "$N5" = "0" ] && [ "$T5" = "2" ] && ok "offset past end returns 0 rows but totalAccounts=2" || bad "offset=5 expected 0 rows/total 2, got $N5/$T5" "$P5"

echo "== 4. query-as-update gate (inspect_message) =="
G=$(dfx canister $NET call indexer status --update 2>&1)
echo "$G" | grep -qi "inspect" && ok "indexer status --update is REFUSED by inspect_message" || bad "indexer status --update was NOT refused" "$G"
G=$(q indexer status); echo "$G" | grep -q "accounts =" && ok "indexer status --query still works" || bad "indexer status --query broke" "$G"
G=$(dfx canister $NET call icg_ledger get_launch_timestamp --update 2>&1)
echo "$G" | grep -qi "inspect" && ok "token get_launch_timestamp --update is REFUSED" || bad "token get_launch_timestamp --update was NOT refused" "$G"
G=$(q icg_ledger get_launch_timestamp); echo "$G" | grep -qE "^\([0-9_ :a-z]+\)" && ok "token get_launch_timestamp --query still works" || bad "token query broke" "$G"
G=$(dfx canister $NET call indexer admin_tick --identity anonymous 2>&1)
echo "$G" | grep -qi "inspect" && ok "anonymous admin_tick is REFUSED at inspect (zero cost)" || bad "anonymous admin_tick not refused at inspect" "$G"
G=$(dfx canister $NET call indexer get_rewards_preview "(0, 10)" --identity alice 2>&1)
echo "$G" | grep -qi "inspect" && ok "non-owner get_rewards_preview is REFUSED at inspect" || bad "non-owner get_rewards_preview not refused" "$G"

echo
echo "RESULT: passed=$PASS failed=$FAIL"
[ $FAIL -eq 0 ]
