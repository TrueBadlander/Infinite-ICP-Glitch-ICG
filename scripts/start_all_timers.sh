#!/bin/bash

# Script to start all three indexer timers simultaneously
# This ensures all timers start at the same time for synchronized operations

set -e

NETWORK="ic"

echo "=========================================="
echo "Starting All Indexer Timers"
echo "=========================================="
echo ""

echo "Checking current timer status..."
dfx canister call indexer status --network $NETWORK | grep -E "TimerRunning"
echo ""

echo "Starting all timers simultaneously..."
echo ""

# Start all three timers at once
echo "1. Starting Balance Sync Timer..."
dfx canister call indexer admin_start_balance_sync_timer --network $NETWORK &
PID_BALANCE=$!

echo "2. Starting Distribution Timer..."
dfx canister call indexer admin_start_distribution_timer --network $NETWORK &
PID_DISTRIBUTION=$!

echo "3. Starting Swap Timer..."
dfx canister call indexer admin_start_swap_timer --network $NETWORK &
PID_SWAP=$!

# Wait for all background processes to complete
echo ""
echo "Waiting for all timers to start..."
wait $PID_BALANCE
wait $PID_DISTRIBUTION
wait $PID_SWAP

echo ""
echo "=========================================="
echo "All Timers Started Successfully!"
echo "=========================================="
echo ""

echo "Verifying timer status..."
dfx canister call indexer status --network $NETWORK | grep -E "TimerRunning"
echo ""

echo "Timer configuration:"
dfx canister call indexer status --network $NETWORK | grep -E "IntervalMinutes"
echo ""

echo "✅ All timers are now running!"
