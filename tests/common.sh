#!/bin/bash

# Common utility functions for test scripts

# Network configuration
NETWORK="${NETWORK:-ic}"

# Default canister IDs
DEFAULT_POOL_CANISTER="${DEFAULT_POOL_CANISTER:-qbrg2-kaaaa-aaaar-qbyaq-cai}"
DEFAULT_ICP_LEDGER="${DEFAULT_ICP_LEDGER:-ryjl3-tyaaa-aaaaa-aaaba-cai}"

# Test result counters
FAILED=0
PASSED=0
SKIPPED=0

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Initialize report with header
init_report() {
    local test_name=$1
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local report="==========================================\n"
    report+="TEST: $test_name\n"
    report+="Date: $timestamp\n"
    report+="Network: $NETWORK\n"
    report+="==========================================\n\n"
    echo -e "$report"
}

# Print section header
print_section() {
    local section=$1
    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════════════════════${NC}"
    echo -e "${CYAN}$section${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════════════════════${NC}"
    echo ""
}

# Print subsection header
print_subsection() {
    local subsection=$1
    echo ""
    echo -e "${BLUE}--- $subsection ---${NC}"
    echo ""
}

# Test pass
test_pass() {
    local message=$1
    echo -e "${GREEN}✓ PASS${NC}: $message"
    PASSED=$((PASSED + 1))
}

# Test fail
test_fail() {
    local message=$1
    local details=${2:-""}
    echo -e "${RED}✗ FAIL${NC}: $message"
    if [ -n "$details" ]; then
        echo -e "${RED}  Details: $details${NC}"
    fi
    FAILED=$((FAILED + 1))
}

# Test skip
test_skip() {
    local message=$1
    echo -e "${YELLOW}⊘ SKIP${NC}: $message"
    SKIPPED=$((SKIPPED + 1))
}

# Get canister ID
get_canister_id() {
    local name=$1
    local script_dir="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
    local canister_ids_file="$script_dir/../canister_ids.json"
    
    # Try dfx canister id first
    local canister_id=$(dfx canister id "$name" --network "$NETWORK" 2>/dev/null)
    
    # If that fails, try canister_ids.json
    if [ -z "$canister_id" ] && [ -f "$canister_ids_file" ]; then
        canister_id=$(jq -r ".[\"$NETWORK\"].\"$name\" // empty" "$canister_ids_file" 2>/dev/null | grep -v null || echo "")
    fi
    
    echo "$canister_id"
}

# Call canister query
call_query() {
    local canister=$1
    local method=$2
    local args=${3:-""}
    
    if [ -n "$args" ]; then
        dfx canister call --network "$NETWORK" "$canister" "$method" "$args" --query 2>&1
    else
        dfx canister call --network "$NETWORK" "$canister" "$method" --query 2>&1
    fi
}

# Call canister update
call_update() {
    local canister=$1
    local method=$2
    local args=${3:-""}
    
    if [ -n "$args" ]; then
        dfx canister call --network "$NETWORK" "$canister" "$method" "$args" 2>&1
    else
        dfx canister call --network "$NETWORK" "$canister" "$method" 2>&1
    fi
}

# Extract balance from Motoko output (handles underscores)
extract_balance() {
    local result=$1
    # Handle numbers with underscores (Motoko format)
    echo "$result" | grep -oE '[0-9_]+' | head -1 | tr -d '_' || echo "0"
}

# Format balance with 8 decimals
format_balance() {
    local balance=$1
    # Convert to decimal format with 8 decimals
    if [ -n "$balance" ] && [ "$balance" != "0" ]; then
        printf "%.8f" $(echo "scale=8; $balance / 100000000" | bc 2>/dev/null || echo "0")
    else
        echo "0.00000000"
    fi
}

# Calculate difference between two numbers
calculate_diff() {
    local old=$1
    local new=$2
    echo "$((new - old))"
}

# Calculate percentage
calculate_percentage() {
    local part=$1
    local total=$2
    
    if [ "$total" -eq 0 ] 2>/dev/null; then
        echo "0.00"
    else
        printf "%.2f" $(echo "scale=2; ($part * 100) / $total" | bc 2>/dev/null || echo "0")
    fi
}

# Wait for completion
wait_for_completion() {
    local seconds=${1:-3}
    echo "Waiting ${seconds}s for completion..."
    sleep "$seconds"
}

# Save report to file
save_report() {
    local test_name=$1
    local report_content=$2
    local script_dir="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
    local reports_dir="$script_dir/../reports"
    local timestamp=$(date +"%Y%m%d_%H%M%S")
    local report_file="$reports_dir/${test_name}_${timestamp}.txt"
    
    mkdir -p "$reports_dir"
    echo -e "$report_content" > "$report_file"
    echo "Report saved to: $report_file"
}

# Print test summary
print_test_summary() {
    local test_name=$1
    local total=$((PASSED + FAILED + SKIPPED))
    
    echo ""
    echo "=========================================="
    echo "TEST SUMMARY: $test_name"
    echo "=========================================="
    echo -e "${GREEN}Passed: $PASSED${NC}"
    echo -e "${RED}Failed: $FAILED${NC}"
    echo -e "${YELLOW}Skipped: $SKIPPED${NC}"
    echo "Total: $total"
    echo "=========================================="
    
    if [ $FAILED -eq 0 ]; then
        echo -e "${GREEN}✓ All tests passed!${NC}"
        return 0
    else
        echo -e "${RED}✗ Some tests failed${NC}"
        return 1
    fi
}
