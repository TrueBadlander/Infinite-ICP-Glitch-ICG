#!/bin/bash
set -e
NETWORK="ic"
INDEXER_CANISTER="indexer"

echo "Starting Automation Timers on $NETWORK..."
failures=0

start_timer() {
	local name="$1"
	shift

	if "$@"; then
		echo "$name started."
	else
		echo "Error: $name failed to start." >&2
		failures=$((failures + 1))
	fi
}

start_timer "Balance sync timer" dfx canister call "$INDEXER_CANISTER" admin_start_balance_sync_timer --network "$NETWORK"
start_timer "Swap timer" dfx canister call "$INDEXER_CANISTER" admin_start_swap_timer --network "$NETWORK"
start_timer "Distribution timer" dfx canister call "$INDEXER_CANISTER" admin_start_distribution_timer --network "$NETWORK"
start_timer "Token cycle timer" dfx canister call "$INDEXER_CANISTER" admin_start_token_cycle_timer --network "$NETWORK"

if [[ "$failures" -gt 0 ]]; then
	echo "$failures timer(s) failed. Check the errors above; Done was not successful." >&2
	exit 1
fi

echo "All timers started."
