#!/bin/bash
# Local-replica test for guard_query: every user identity format can call indexer queries,
# and a canister caller cannot. NETWORK=local only. Never touches mainnet.
# User identities: anonymous, Ed25519, ECDSA P-256 (passkeys), delegations (JS agent, needs
# local Node dependencies), and dfx's secp256k1 identities.
cd "$(dirname "$0")/.."
NET="--network local"
PASS=0; FAIL=0
ok()  { echo "PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL: $1"; echo "      $2" | head -3; FAIL=$((FAIL+1)); }

dfx identity use default >/dev/null 2>&1
dfx deploy $NET indexer --no-wallet 2>&1 | grep -E "error|Deployed" | grep -vi deprecated
INDEXER=$(dfx canister $NET id indexer)

echo "== 1. JS agent identities =="
OUT=$(node tests/guard_query_callers.cjs "$INDEXER" 2>&1)
echo "$OUT"
PASS=$((PASS + $(echo "$OUT" | grep -c "^PASS:"))); FAIL=$((FAIL + $(echo "$OUT" | grep -c "^FAIL:")))
echo "$OUT" | grep -qE "^(PASS|FAIL):" || bad "JS caller script did not run" "$OUT"

echo "== 2. dfx identities (secp256k1) =="
for id in default alice; do
  R=$(dfx canister $NET call indexer get_events_count --query --identity $id 2>&1 | grep -vi deprecated)
  echo "$R" | grep -qE "^\([0-9_]+ : nat\)" && ok "dfx identity '$id' is allowed" || bad "dfx identity '$id' was rejected" "$R"
done

echo "== 3. canister caller (local cycles wallet) =="
W=$(dfx identity get-wallet 2>/dev/null | tail -1)
R=$(dfx canister $NET call indexer get_events_count --wallet "$W" 2>&1)
echo "$R" | grep -q "Inter-canister query calls are not allowed" && ok "canister caller is rejected" || bad "canister caller was not rejected" "$R"

echo; echo "RESULT: passed=$PASS failed=$FAIL"; [ $FAIL -eq 0 ]
