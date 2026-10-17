#!/bin/bash
# Local-replica test for the balance-sync timer: busy ticks purge, idle ticks skip the purge
# without changing the count. Uses the real timer at a 1-minute interval (takes ~4 minutes).
# Needs a clean replica (dfx start --clean). NETWORK=local only. Never touches mainnet.
cd "$(dirname "$0")/.."
NET="--network local"
PASS=0; FAIL=0
ok()  { echo "PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL: $1"; echo "      $2" | head -3; FAIL=$((FAIL+1)); }
q()   { dfx canister $NET call "$@" --query 2>&1 | grep -vi deprecated; }
u()   { dfx canister $NET call "$@" 2>&1 | grep -vi deprecated; }
num() { grep -oE "$1 = [0-9_]+" | head -1 | grep -oE "[0-9_]+$" | tr -d _; }
accounts() { q indexer status | num accounts; }
last_index() { q indexer status | grep -oE "lastIndex = opt \([0-9_]+" | grep -oE "[0-9_]+$" | tr -d _; }
xfer() { u icg_ledger icrc1_transfer "(record { to = record { owner = principal \"$1\"; subaccount = null }; amount = $2; fee = null; memo = null; from_subaccount = null; created_at_time = null })" "${@:3}" >/dev/null; }
# Wait until the indexer has processed ledger block $1 (or give up after ~150 s)
wait_synced() { for i in $(seq 30); do [ "$(last_index)" = "$1" ] && return 0; sleep 5; done; echo "   timer did not reach block $1 (at $(last_index))"; }

dfx identity use default >/dev/null 2>&1
ALICE=$(dfx identity get-principal --identity alice)
BOB=$(dfx identity get-principal --identity bob)

echo "== deploy + fund =="
dfx deploy $NET icg_ledger --argument '(null)' --no-wallet 2>&1 | grep -E "error|Deployed" | grep -vi deprecated
dfx deploy $NET indexer --no-wallet 2>&1 | grep -E "error|Deployed" | grep -vi deprecated
TOKEN=$(dfx canister $NET id icg_ledger)
u icg_ledger admin_init >/dev/null
u icg_ledger admin_set_bot_blocking '(false)' >/dev/null
xfer $ALICE 100_000_000_000   # block 0
xfer $BOB    50_000_000_000   # block 1
u indexer admin_set_token_canister "(principal \"$TOKEN\")" >/dev/null
u indexer admin_set_balance_sync_interval '(1)' >/dev/null
u indexer admin_start_balance_sync_timer >/dev/null

echo "== 1. busy tick syncs both holders =="
wait_synced 1
[ "$(accounts)" = "2" ] && ok "timer tick: 2 tracked accounts" || bad "expected 2 accounts" "$(accounts)"

echo "== 2. bob sells everything: the next busy tick purges him =="
xfer $ALICE 49_999_990_000 --identity bob   # block 2; bob's whole balance minus the fee
wait_synced 2
[ "$(accounts)" = "1" ] && ok "busy tick purged bob's zero balance (1 account)" || bad "expected 1 account after bob sold out" "$(accounts)"
q indexer get_nonzero_accounts_page "(0, 100)" | grep -q "$BOB" && bad "bob still listed" "" || ok "bob gone from the accounts page"

echo "== 3. idle ticks: no purge needed, count unchanged, no failures =="
sleep 130   # at least two idle ticks
[ "$(accounts)" = "1" ] && ok "count still 1 after idle ticks" || bad "count changed on idle ticks" "$(accounts)"
[ "$(last_index)" = "2" ] && ok "cursor unchanged on idle ticks (block 2)" || bad "cursor moved" "$(last_index)"
F=$(q indexer get_events_by_type "(variant { BalanceSyncFailed }, null, null, variant { No })" | grep -c "id =")
[ "$F" = "0" ] && ok "no BalanceSyncFailed events" || bad "sync failures logged" "$F"

u indexer admin_stop_balance_sync_timer >/dev/null
echo; echo "RESULT: passed=$PASS failed=$FAIL"; [ $FAIL -eq 0 ]
