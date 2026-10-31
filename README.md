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
- `tests/` — local and integration tests.
- `docs/` — design notes, deployment notes, and incident reports.

More detailed implementation notes are in [`docs/optimization_docs/`](docs/optimization_docs/) and [`docs/reports/`](docs/reports/).
