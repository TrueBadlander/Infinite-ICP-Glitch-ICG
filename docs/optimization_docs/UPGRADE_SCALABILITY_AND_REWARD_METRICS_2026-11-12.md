# Upgrade scalability and wallet reward metrics

- **Author:** Youssef Rady
- **Started:** 2026-11-12
- **Scope:** `src/backend/src/Indexer.mo` and `src/backend/src/Types.mo`
- **Status:** Description of the current source; upgrade behavior still requires validation against the exact deployed stable state.

## Changes in this source

| Area | Implementation | Limit |
| --- | --- | --- |
| Event history | New `#DistributionCompleted` events keep the stable `recipients` field but store `[]`. | Older events retain their existing data until normal event retention removes them. |
| Snapshot retention | `Array.tabulate` creates one exact-size array of at most `max_snapshots` entries per round. | This still copies up to 100,000 snapshots per round: O(number of retained snapshots), not constant time or constant total memory. |
| Wallet totals | A hash map stores `{ total; lastRound; lastAmount }` per principal. The top-five list is updated when an actual payment is confirmed. | A map lookup is average O(1); the full wallet map is serialized in `preupgrade` and restored on upgrade. |
| Upgrade history | The previous unconditional `event_log` backfill loops are absent from `postupgrade`. | Upgrade cost can still grow with balances, pending rewards, and wallet totals. No guarantee against every possible upgrade memory failure. |
| Public queries | `get_wallet_rewards` reports lifetime net rewards, latest-round reward, last paid round, and pending reward for the default account. | The new record format cannot recover a legacy wallet's last paid round from lifetime totals alone. |
| Owner query | `get_unknown_transfers` reports transfers awaiting a result and transfers requiring manual review. | Only the owner can call it. |

## Event and snapshot storage

The `recipients` field remains in `Types.EventType` so existing stable event records keep their shape. Future distribution events set it to an empty array. Paid recipients are still held temporarily within the active distribution round for accounting, the top-ten snapshot, and wallet-total updates. The code does not retain a full recipient list in each new event.

Snapshot retention uses `Array.tabulate` to keep the newest `max_snapshots` entries. This removes the intermediate buffers used by the old implementation, but each round still allocates a new array and copies the retained references. The memory cost is proportional to the number of retained snapshots.

## Wallet record upgrade

The legacy stable variable `rewarded_wallet_totals_snapshot : [(Principal, Nat)]` keeps its original type. A separate `rewarded_wallet_records_snapshot : [(Principal, WalletRewardRecord)]` stores the new records. When the new snapshot is nonempty, the transient map is reconstructed from it; otherwise, the legacy `(Principal, Nat)` values are converted to records with the same `total` and `lastRound = lastAmount = 0`.

`preupgrade` writes the new record snapshot and empties the legacy snapshot. That preserves the legacy variable's **type** for forward compatibility, but it does **not** keep legacy totals populated for a direct rollback to older Wasm. A rollback needs its own stable-compatibility and data-restoration check.

The current `postupgrade` does **not** scan `event_log` to fill `lastRound` or `lastAmount`. Wallets converted from the legacy format can therefore report zero last-payment metadata until a later confirmed reward updates them. Historical lifetime `total` is preserved by the conversion. Existing record snapshots preserve both the totals and last-payment metadata. Historical migration must be completed before deploying this version; this cleanup does not repair missing historical records.

### Net total initialization

If `total_net_rewards_distributed == 0` and the existing gross total is positive, `postupgrade` sums the wallet records' `total` fields into the net counter. That is O(number of rewarded wallets) at upgrade time. It is accurate only to the extent that the wallet totals contain complete historical net rewards. The code does not use the ledger as an independent check. This one conditional wallet-map scan must not be confused with the removed unconditional event-log backfills.

## Query behavior and completeness

`get_wallet_rewards(wallet)` reads the wallet record by principal. `total` is the net amount credited over recorded payments; `thisRound` is `lastAmount` only when `lastRound == distribution_round`; `pending` is read for `{ owner = wallet; subaccount = null }`.

Both reward queries retain the `complete` response field for interface compatibility and always return `true`. They read the persisted wallet records immediately, including after an upgrade and before the next payout. They do not perform a historical-completeness check.

The retired `reward_totals_initialized`, `reward_totals_complete`, and `reward_last_payment_backfilled` stable declarations are retained for upgrade compatibility only. The queries no longer use their values, and the obsolete first-round initialization block is removed. A stale false flag can no longer hide valid persisted rewards. `get_top_rewarded_wallets()` returns the stored top five and their last-payment metadata even if a previous installation stored false flags. This relies on the deployment prerequisite above; `complete = true` is **not an independent ledger audit** of all historical payouts.

Removing these stable declarations is excluded from this change. Motoko 0.14.14 rejects implicit deletion; a separate explicit migration would need to account for predecessor versions with different fields and subsequent upgrades. The declaration-removal decision remains separate from the query cleanup.

The owner-only `get_unknown_transfers()` exposes stable `pending` and `needs_manual_check` arrays. Public reward queries use the existing query guard to reject inter-canister callers; they can be called without wallet authentication by a user-supplied principal.

## Verification boundary

A source review establishes the control flow above, not the contents of a particular live canister. A safe release check should compile the exact candidate, validate Motoko stable-type compatibility from the deployed version, exercise an upgrade with representative stored wallet totals, and compare post-upgrade totals to the pre-upgrade values. Historical `lastPaidRound` cannot be inferred from a legacy total-only snapshot without an explicit migration or another trusted historical source.

`tests/test_top_rewarded_wallets_local.py` generates fixtures for both legacy total-only snapshots and already-migrated wallet records. Both retain false values for the retired flags. After upgrading to the candidate, rewards must be visible before another payout; upgrading again must preserve totals and the available last-payment metadata. The expected totals come from local ledger balance changes, independently of distribution events. These fixtures exercise storage behavior but do not establish the contents of a live canister.
