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

Complete the historical reward migration before deployment. The query returns empty `wallets` and `lastPaid` arrays when `complete = false`. The wallet query still exposes stored values with the completeness flag.

A legacy total-only snapshot preserves the totals when converted to records. Its last-payment fields start at zero and update after a confirmed payment.

## Local test

Run this test from the repository root after installing the pinned Mops dependencies. It creates a disposable local replica and leaves the repository's local canister state alone:

```bash
python3 tests/test_top_rewarded_wallets_local.py
```

The test compares rewards against local ledger balance changes. It checks that upgrades preserve stored totals, last-payment metadata, and the completeness flag before the next payout.
