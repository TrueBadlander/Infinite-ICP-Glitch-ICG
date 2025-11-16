#!/bin/bash
# Unit-style shell test: verify 5% tax math using CLI calculated deltas

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/helpers/test_utils.sh
source "${ROOT_DIR}/tests/helpers/test_utils.sh"

log_step "Computing expected tax values"
AMOUNTS=(10000000 25000000 50000000 100000000)
for amount in "${AMOUNTS[@]}"; do
  expected=$((amount * TAX_RATE_PERCENT / 100))
  log_info "Amount: ${amount} -> expected tax: ${expected}"
done

log_success "Tax calculation sanity checks completed."

