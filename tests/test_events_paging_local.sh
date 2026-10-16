#!/bin/bash
# Local-replica test for bounded/paginated event queries. NETWORK=local only.
cd "$(dirname "$0")/.."
NET="--network local"
PASS=0; FAIL=0
ok()  { echo "PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL: $1"; echo "      $2" | head -3; FAIL=$((FAIL+1)); }
q()   { dfx canister $NET call "$@" --query 2>&1 | grep -vi deprecated; }
u()   { dfx canister $NET call "$@" 2>&1 | grep -vi deprecated; }
nevents()  { echo "$1" | grep -o "id = [0-9_]*" | wc -l | tr -d ' '; }
first_id() { echo "$1" | grep -oE "id = [0-9_]+" | head -1 | grep -oE "[0-9_]+" | tr -d _; }
total_of() { echo "$1" | grep -oE "total = [0-9_]+" | grep -oE "[0-9_]+" | tr -d _; }

dfx identity use default >/dev/null 2>&1
dfx deploy $NET indexer --no-wallet 2>&1 | grep -E "error|Deployed" | grep -vi deprecated

echo "== generate events (each admin_set_debug_mode logs ConfigChanged) =="
for i in 1 2 3 4 5 6; do u indexer admin_set_debug_mode "(true)" >/dev/null; u indexer admin_set_debug_mode "(false)" >/dev/null; done
N=$(q indexer get_events_count | grep -oE "[0-9_]+" | tr -d _)
echo "   get_events_count = $N"
[ -n "$N" ] && [ "$N" -ge 12 ] && ok "event log has >= 12 events (N=$N)" || bad "expected >= 12 events" "$N"
LAST=$((N-1))

echo "== get_events(): newest first, bounded =="
E=$(q indexer get_events "(null, null, variant { No })")
[ "$(nevents "$E")" = "$N" ] && ok "get_events() returns all $N (below the 1000 cap)" || bad "get_events() count" "$(nevents "$E")"
[ "$(first_id "$E")" = "$LAST" ] && ok "get_events()[0].id = $LAST (newest first)" || bad "newest-first order" "$(first_id "$E")"

echo "== get_events_page(offset, limit) =="
P=$(q indexer get_events_page "(0, 5)")
[ "$(nevents "$P")" = "5" ] && [ "$(total_of "$P")" = "$N" ] && ok "page(0,5): 5 events, total=$N" || bad "page(0,5)" "$P"
[ "$(first_id "$P")" = "$LAST" ] && ok "page(0,5)[0].id = $LAST" || bad "page(0,5) first id" "$(first_id "$P")"
P=$(q indexer get_events_page "(5, 5)")
[ "$(nevents "$P")" = "5" ] && [ "$(first_id "$P")" = "$((LAST-5))" ] && ok "page(5,5): 5 events starting at id $((LAST-5))" || bad "page(5,5)" "$P"
P=$(q indexer get_events_page "($N, 5)")
[ "$(nevents "$P")" = "0" ] && [ "$(total_of "$P")" = "$N" ] && ok "page(N,5): empty page, total still $N" || bad "page past end" "$P"
P=$(q indexer get_events_page "(0, 0)")
[ "$(nevents "$P")" = "$N" ] && ok "page(0,0): limit 0 means max -> all $N" || bad "limit 0 = max" "$(nevents "$P")"
P=$(q indexer get_events_page "(0, 999999)")
[ "$(nevents "$P")" = "$N" ] && ok "page(0,999999): oversized limit clamped, no trap" || bad "oversized limit" "$P"

echo "== get_recent_events: 0 = max, clamp =="
R=$(q indexer get_recent_events "(0, null)");   [ "$(nevents "$R")" = "$N" ] && ok "get_recent_events(0) returns max ($N)" || bad "recent(0)" "$(nevents "$R")"
R=$(q indexer get_recent_events "(3, null)");   [ "$(nevents "$R")" = "3" ] && ok "get_recent_events(3) returns 3" || bad "recent(3)" "$(nevents "$R")"
R=$(q indexer get_recent_events "(5000, null)"); [ "$(nevents "$R")" = "$N" ] && ok "get_recent_events(5000) clamped to available ($N), no trap" || bad "recent(5000)" "$R"

echo "== other clamped queries don't trap on 0 / huge =="
S=$(q indexer get_recent_snapshots "(0, null)"); echo "$S" | grep -q "vec" && ok "get_recent_snapshots(0) ok" || bad "snapshots(0)" "$S"
S=$(q indexer get_recent_team_fee_records "(0, null)"); echo "$S" | grep -q "vec" && ok "get_recent_team_fee_records(0) ok" || bad "teamfee(0)" "$S"
S=$(q indexer get_events_by_type "(variant { ConfigChanged }, null, null, variant { No })"); [ "$(nevents "$S")" -ge 12 ] && ok "get_events_by_type(ConfigChanged) returns the config events" || bad "by_type" "$S"

echo "== inspect gate covers the new method =="
G=$(dfx canister $NET call indexer get_events_page "(0, 5)" --update 2>&1)
echo "$G" | grep -qi "inspect" && ok "get_events_page --update is REFUSED" || bad "get_events_page --update not refused" "$G"

echo; echo "RESULT: passed=$PASS failed=$FAIL"; [ $FAIL -eq 0 ]
