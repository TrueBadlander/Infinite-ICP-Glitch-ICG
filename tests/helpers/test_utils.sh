#!/bin/bash

set -euo pipefail

# Get script directory - handle both direct execution and sourcing
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
else
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
fi

# Source config if not already sourced
if [[ -z "${TOKEN_CANISTER:-}" ]]; then
  # shellcheck source=tests/helpers/test_config.sh
  source "${SCRIPT_DIR}/test_config.sh"
fi

log_step()    { printf "\n[STEP] %s\n"    "$*"; }
log_info()    { printf "[INFO] %s\n"    "$*"; }
log_success() { printf "[OK]   %s\n"    "$*"; }
log_error()   { printf "[ERR]  %s\n"    "$*" >&2; }

fail() {
  log_error "$*"
  exit 1
}

run_dfx() {
  dfx --identity "$1" canister --network "$NETWORK" "${@:2}"
}

query_balance() {
  local canister_id="$1"
  local principal="$2"
  local response
  response=$(TERM=xterm-256color NO_COLOR=1 DFX_DISABLE_COLOR=1 DFX_WARNING=-mainnet_plaintext_identity \
    dfx canister --network "$NETWORK" call "$canister_id" icrc1_balance_of \
    "(record { owner = principal \"$principal\"; subaccount = null })" 2>/dev/null \
    | sed -E 's/.*\(([0-9_]+).*/\1/' | tr -d '_' || echo "0")
  echo "$response"
}

calc_percentage_delta() {
  python3 - "$@" <<'PY'
import sys
value = float(sys.argv[1])
base = float(sys.argv[2])
if base == 0:
    print(0.0)
else:
    print((value / base) * 100)
PY
}

calc_delta() {
  python3 - "$@" <<'PY'
import sys
a = int(sys.argv[1])
b = int(sys.argv[2])
print(a - b)
PY
}

assert_close() {
  local value="$1" expected="$2" tolerance="$3"
  python3 - "$value" "$expected" "$tolerance" <<'PY'
import sys
value = float(sys.argv[1])
expected = float(sys.argv[2])
tolerance = float(sys.argv[3])
if abs(value - expected) > tolerance:
    print(f"Assertion failed: value {value} differs from expected {expected} by more than {tolerance}")
    sys.exit(1)
PY
}

assert_not_empty() {
  [[ -n "$1" ]] || fail "Expected non-empty value for $2"
}



dfx canister call token admin_set_indexer_canister "(principal \"udbuc-haaaa-aaaap-qqgkq-cai\")" --ic

dfx canister call token admin_set_pool_canister "(principal \"v3ibb-jaaaa-aaaap-qqgoq-cai\")" --ic

dfx canister call token admin_set_indexer_account "(record { owner = principal \"v3ibb-jaaaa-aaaap-qqgoq-cai\"; subaccount = null })" --ic


dfx canister call token admin_remove_dex "(principal \"rm7cu-fiaaa-aaaar-qbyha-cai\")" --ic

dfx canister call token admin_set_indexer_canister "(principal \"v3ibb-jaaaa-aaaap-qqgoq-cai\")" --ic