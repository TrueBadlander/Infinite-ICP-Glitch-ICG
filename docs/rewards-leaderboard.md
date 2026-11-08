# Rewarded wallets leaderboard

The Indexer query `get_top_rewarded_wallets()` returns:

```candid
record {
  complete : bool;
  wallets : vec record { text; nat };
}
```

`wallets` contains at most five `(principal, total)` pairs, ordered by cumulative ICP rewards received. The amount is in e8s (`100,000,000` e8s = `1 ICP`). Rewards sent to different subaccounts of the same principal are combined. Totals include only successful ICP transfers and transfers confirmed as already completed by a ledger `Duplicate` response. They exclude the ICP ledger transfer fee, failed transfers, and rewards still pending.

The Indexer updates each wallet's cumulative total when a distribution completes and keeps the five highest totals cached. The query reads that cache; it does not scan or sort the full event history on each request. The cumulative totals and ranking survive canister upgrades through a stable snapshot.

On the first upgrade that introduces this cache, the Indexer rebuilds earlier totals once from the full recipient lists in `DistributionCompleted` events. Distribution snapshots contain only selected recipients and cannot supply a complete backfill. If the recorded event history is incomplete, the query returns `complete = false` and `wallets = []`, rather than presenting partial totals as an all-time ranking. A client should hide the ranking or label it unavailable in that case.

## Local test

Run this test from the repository root after installing the pinned Mops dependencies. It creates a disposable local replica and leaves the repository's local canister state alone:

```bash
python3 tests/test_top_rewarded_wallets_local.py
```
