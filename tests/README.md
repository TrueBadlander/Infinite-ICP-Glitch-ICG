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

All scripts default to the `ic` network and **require** `CONFIRM_MAINNET=1` to mutate state. Set `NETWORK=local` to exercise the same flow against a replica.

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

## Notes

- Ensure the user identity is not the minting account (use `alice` as configured).
- Balances and tax deltas are logged to stdout for audit purposes.
- Extend or duplicate scripts for staging/local networks as required.

