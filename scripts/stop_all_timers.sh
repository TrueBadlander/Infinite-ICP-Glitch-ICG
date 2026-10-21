#!/bin/bash

# Script to stop all three indexer timers simultaneously

set -e

NETWORK="ic"

echo "=========================================="
echo "Stopping All Indexer Timers"
echo "=========================================="
echo ""

echo "Checking current timer status..."
dfx canister call indexer status --network $NETWORK | grep -E "TimerRunning"
echo ""

echo "Stopping all timers simultaneously..."
echo ""

# Stop all FOUR timers at once
echo "1. Stopping Balance Sync Timer..."
dfx canister call indexer admin_stop_balance_sync_timer --network $NETWORK &
PID_BALANCE=$!

echo "2. Stopping Distribution Timer..."
dfx canister call indexer admin_stop_distribution_timer --network $NETWORK &
PID_DISTRIBUTION=$!

echo "3. Stopping Swap Timer..."
dfx canister call indexer admin_stop_swap_timer --network $NETWORK &
PID_SWAP=$!

echo "4. Stopping Token Cycle Auto-Topup Timer..."
dfx canister call indexer admin_stop_token_cycle_timer --network $NETWORK &
PID_TOKEN_CYCLE=$!

# Wait for all background processes to complete
echo ""
echo "Waiting for all timers to stop..."
wait $PID_BALANCE
wait $PID_DISTRIBUTION
wait $PID_SWAP
wait $PID_TOKEN_CYCLE

echo ""
echo "=========================================="
echo "All Timers Stopped Successfully!"
echo "=========================================="
echo ""

echo "Verifying timer status..."
dfx canister call indexer status --network $NETWORK | grep -i "TimerRunning"
dfx canister call indexer get_token_cycle_status --network $NETWORK | grep -i "timer_running"
echo ""

echo "✅ All timers are now stopped!"
