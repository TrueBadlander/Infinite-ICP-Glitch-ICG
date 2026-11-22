# Swap Tax Test Suite

## Overview

This folder contains shell-based tests for verifying the 5 % taxation behaviour on the live canisters.

```
tests/
├── helpers/            # Shared configuration and utils
├── unit/               # Lightweight sanity checks / placeholders
└── integration/        # End-to-end flows (mint, swap, verify tax)
```

## Safety

The swap-tax shell scripts default to the `ic` network and **require** `CONFIRM_MAINNET=1` to mutate state. Set `NETWORK=local` to exercise the same flow against a replica.

Example mainnet run:

```bash
export NETWORK=ic
export CONFIRM_MAINNET=1
./tests/integration/test_swap_tax_flow.sh
```

## Dependencies

- `dfx` CLI configured with `ADMIN_IDENTITY` and `USER_IDENTITY`
- jq, python3, bc (all standard on macOS)
- PocketIC not required

## Scripts

- `helpers/test_config.sh` – central config (canister IDs, identities, tax rate)
- `helpers/test_utils.sh` – common logging, balance queries, assertions
- `integration/test_swap_tax_flow.sh` – performs both swap directions and confirms 5 % tax
- `integration/test_tax_configuration.sh` – validates treasury/DEX setup
- `integration/test_edge_cases.sh` – basic failure-mode scenario
- `unit/*.sh` – placeholders for narrower tests (extend as needed)

## Local Indexer regression tests

These Python scripts require Python 3.11+, `dfx`, and the Mops dependencies and
compiler pinned by `mops.toml` already cached locally. They use disposable,
project-local replicas, never target mainnet, and stop the replicas afterward.
Each script can be run independently from the repository root.

### Dust balances

Run `python3 tests/test_dust_balances_local.py`.

Checks balances below, at and above the ICG cutoff, pending payouts after dust
or zero-balance eviction, subsequent rounds without stale holdings, eligibility
restored by an incoming transaction, and cache/debt persistence across upgrades.
The production Token and Indexer run unchanged. Assertions compare actual local
ICP balance changes with expected net payments and wallet reward totals.

### Distribution progress

Run `python3 tests/test_distribution_progress_local.py`.

Checks owner and anonymous progress queries before, during and after a held
payout, overlapping rounds, rejected transfers and the next successful retry.
The production Token and Indexer run unchanged against a controlled ICP ledger.

## Notes

- Ensure the user identity is not the minting account (use `alice` as configured).
- Balances and tax deltas are logged to stdout for audit purposes.
- Extend or duplicate scripts for staging/local networks as required.

## Archive indexing (local only)

Run `python3 tests/test_archive_indexing_local.py` with Python 3.11+, `dfx`,
and the pinned Mops dependencies installed. The script creates an ephemeral
local network and test canisters in a temporary directory, then stops them.
It does not use the project's deployment configuration or call mainnet.

The test verifies the archive callback's Candid interface against the pinned
ICRC-3 library, account discovery from archived mint/transfer/burn transactions,
partial and empty archive pages, unordered archive references, missing ranges,
archive and balance-query failures, retries, nonzero cursors, and the per-tick
transaction limit. Live transactions cannot move the cursor past an unread archive.

The fix preserves the current sync cursor. If older indexing skipped archived
history, the owner can call `admin_reset_sync_index` and resume normal sync ticks
to discover those accounts; resetting the cursor does not clear balances.

