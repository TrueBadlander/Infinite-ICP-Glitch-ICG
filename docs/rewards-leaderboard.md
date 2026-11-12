# Rewarded wallets leaderboard

The Indexer query `get_top_rewarded_wallets()` returns:

```candid
record {
  complete : bool;
  wallets : vec record { text; nat };
  latestRound : nat;
  lastPaid : vec record { text; nat; nat };
}
```

`wallets` contains at most five `(principal, total)` pairs, ordered by cumulative ICP rewards received. The amount is in e8s (`100,000,000` e8s = `1 ICP`). Rewards sent to different subaccounts of the same principal are combined. Totals include only successful ICP transfers and transfers confirmed as already completed by a ledger `Duplicate` response. They exclude the ICP ledger transfer fee, failed transfers, and rewards still pending.

The Indexer updates each wallet's cumulative total when a distribution completes and keeps the five highest totals cached. The query reads that cache; it does not scan or sort the full event history on each request. The cumulative totals and ranking survive canister upgrades through a stable snapshot.

`lastPaid` contains `(principal, round, amount)` for each ranked wallet. A wallet's latest-round reward is its last-paid amount only if that round equals `latestRound`; otherwise it received zero in the latest round.

Historical reward migration must already be completed before deploying this version. The query reads the persisted records directly and always returns `complete = true`; this compatibility field is not a check of historical completeness. Unused migration flags remain declared for upgrade compatibility, but no longer hide valid stored rewards. This version does not reconstruct wallet totals or last-payment metadata from events. A legacy total-only snapshot preserves the totals when converted to records, but its last-payment fields start at zero until a later confirmed payment updates them.

## Local test

Run this test from the repository root after installing the pinned Mops dependencies. It creates a disposable local replica and leaves the repository's local canister state alone:

```bash
python3 tests/test_top_rewarded_wallets_local.py
```

The test compares rewards against actual local ledger balance changes, then checks upgrades from both legacy totals and migrated wallet records with unused migration flags set to false. Stored rewards must be visible before another payout, and repeated upgrades must preserve totals and last-payment metadata.
