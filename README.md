<p align="center">
  <img src="docs/icg-banner.jpeg" alt="Infinite ICP Glitch banner" width="600">
</p>

<p align="center">
  <a href="https://icg.money/">Website</a> ·
  <a href="https://x.com/ICPGlitch">X (Twitter)</a> ·
  <a href="https://t.me/+x65KFeI6pexkNjQ0">Telegram</a>
</p>

ICG is a Motoko token on the Internet Computer. A 5% tax on trades through configured DEX pools funds ICP rewards for holders. The Indexer swaps the reward share into ICP and sends it to eligible wallets automatically. Distribution runs on a configurable timer, set to five minutes by default; holders do not need to stake or claim.

## How it works

1. The Token canister handles ICRC transfers and collects tax on qualifying DEX buys and sells.
2. The Indexer syncs holder balances, then swaps the reward share of collected ICG for ICP through the configured pool. The other shares go toward burns, the team fee, and cycle funding when needed.
3. The Indexer distributes available ICP in proportion to eligible balances. It skips payouts below the configured threshold and saves rewards from failed transfers for later rounds.

Distribution snapshots and paged events make the rounds and swap outcomes inspectable.

## Code

- `src/backend/src/Token.mo` — ICG token canister.
- `src/backend/src/Indexer.mo` — balance tracking, swaps, and reward distribution.
- `canisters/icg_ledger.did` — token Candid interface.
- [`icg-council/`](icg-council/README.md) — wallet verification, linked balances, and Telegram access for the Badlands Council.
- `tests/` — local and integration tests.
- `docs/` — design notes, deployment notes, and incident reports.

## Build locally

Install `dfx` and `mops`, then run:

```sh
mops toolchain init  # one-time setup
mops install
./scripts/setup_dfx.sh
dfx build --check --all
```

`dfx.json` and `canister_ids.json` are local files and are ignored by Git. `setup_dfx.sh` creates `dfx.json` for the two canisters using the source and Candid files in this repository. It leaves an existing file untouched.

The tests under `tests/` use a local replica or explicitly configured test identities. Read each script before running it; some integration scripts target the IC network.

## Deployment

`scripts/deploy.sh` is an interactive **IC mainnet** deployment script. On a fresh setup it creates canisters, deploys code, mints the initial supply, and configures the Indexer. Review its settings and use the intended dfx identity before running it. If a local `canister_ids.json` already names the canisters, the script requires an extra confirmation before reusing those IDs.

More detailed implementation notes are in [`docs/optimization_docs/`](docs/optimization_docs/) and [`docs/reports/`](docs/reports/).
