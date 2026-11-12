# Wallet reward records and net ICP metrics

- **Author:** Youssef Rady
- **Started:** 2026-11-12
- **Scope:** `src/backend/src/Indexer.mo` and `src/backend/src/Types.mo`
- **Status:** Description of the wallet-metrics changes; upgrade behavior still requires validation against the exact deployed stable state.

## Changes in this source

| Area | Implementation | Limit |
| --- | --- | --- |
| Wallet records | A hash map stores `{ total; lastRound; lastAmount }` per principal. Confirmed payments update the record and the stored top-five list. | A map lookup is average O(1); the full wallet map is serialized in `preupgrade` and restored on upgrade. |
| Public wallet query | `get_wallet_rewards` reports lifetime net rewards, latest-round reward, last paid round, and pending reward. | Lifetime totals aggregate all subaccounts for a principal; pending rewards are queried for the default account only. |
| Leaderboard query | `get_top_rewarded_wallets` includes the latest distribution round and each top wallet's last paid round and amount. | Reads stored rewards directly; historical migration must already be complete. |
| Wallet-total initialization | Stored records replace the event-log scan that previously initialized cumulative wallet totals. | The existing gross-total and unique-wallet event-log backfills remain in this version. |

## Data architecture: stable migration to `WalletRewardRecord`

The legacy stable variable `rewarded_wallet_totals_snapshot : [(Principal, Nat)]` keeps its original type. A separate `rewarded_wallet_records_snapshot : [(Principal, WalletRewardRecord)]` stores the new records. When the new snapshot is nonempty, the transient map is reconstructed from it; otherwise, the legacy `(Principal, Nat)` values are converted to records with the same `total` and `lastRound = lastAmount = 0`.

`preupgrade` writes the new record snapshot and empties the legacy snapshot. That preserves the legacy variable's **type** for forward compatibility, but it does **not** keep legacy totals populated for a direct rollback to older Wasm. A rollback needs its own stable-compatibility and data-restoration check.

This version does **not** scan `event_log` to fill `lastRound` or `lastAmount`. Wallets converted from the legacy format can therefore report zero last-payment metadata until a later confirmed reward updates them. Historical lifetime `total` is preserved by the conversion. Existing record snapshots preserve both the totals and last-payment metadata. Historical migration must be completed before deploying this version; this cleanup does not repair missing historical records.

Each recorded payment increases the wallet's lifetime total. Payments attributed to the same round accumulate in `lastAmount`; a newer round replaces the last-payment metadata. The record-update function also preserves newer metadata if it is given an older round. Durable unknown-transfer recovery is introduced separately and is not part of this version.

## Public queries and completeness

`get_wallet_rewards(wallet)` reads the record by principal. `total` is the net amount credited over recorded payments; `thisRound` equals `lastAmount` only when `lastRound == distribution_round`; `lastPaidRound` identifies the most recent recorded payment round. `pending` is read for `{ owner = wallet; subaccount = null }`.

Both reward queries retain the `complete` response field for interface compatibility and always return `true`. They read the persisted wallet records immediately, including after an upgrade and before the next payout. They do not perform a historical-completeness check.

The `reward_totals_initialized`, `reward_totals_complete`, and `reward_last_payment_backfilled` stable fields remain declared for upgrade compatibility, but no longer control either reward query. The unused first-round initialization block is removed. A stale false flag can no longer hide valid persisted rewards. `get_top_rewarded_wallets()` returns the stored top five and their last-payment metadata even if a previous installation stored false flags. This relies on the deployment prerequisite above; `complete = true` is **not an independent ledger audit** of all historical payouts.

Public reward queries use the existing query guard to reject inter-canister callers. A user can query a supplied principal without authenticating as that wallet. This version does not include the owner-only `get_unknown_transfers()` query.
