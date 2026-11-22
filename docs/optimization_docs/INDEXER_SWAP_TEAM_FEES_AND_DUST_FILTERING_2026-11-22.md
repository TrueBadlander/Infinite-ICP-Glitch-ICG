# Indexer Swap Accounting, Team Fee Recovery & Dust Balance Filtering

**Author:** Youssef Rady | **Date:** 2026-11-22 | **Canister:** Indexer (`src/backend/src/Indexer.mo`)

**Status:** Implemented and tested locally. This report describes the five commits below; it does not certify the deployed canister.

---

## Overview

These changes address three parts of the Indexer's payment flow: the amount available inside an ICPSwap pool after deposit fees, ICP reserved for unpaid team fees, and holder balances retained for reward calculations. They also expose whether a reward distribution is currently running.

The changes preserve the distinction between **funds available for new rewards**, **amounts already owed**, and **payments whose outcome is still unknown**. Removing a small ICG balance from the holder cache does not cancel an existing ICP reward debt.

| § | Area | Before | After | Commit |
| --- | --- | --- | --- | --- |
| 1 | ICPSwap deposit accounting | Quotes, swaps and rollback requests used the amount before the pool deposit fee. | ICG sells use the amount credited after that fee; ICP buys keep the combined operation's full input. | `d9dd7a2` |
| 2 | Pending team fees | Holder reward calculations could include ICP already owed to the team. | Both previews and distributions subtract the pending team liability. | `274c3d2` |
| 3 | Team fee recovery | Automatic and manual sends had separate paths without a persistent transfer identity. | Both paths share a stable transfer journal, identical retries and a concurrency lock. | `90fb31d` |
| 4 | Distribution status | The existing distribution lock was not exposed through a dedicated query. | `is_distribution_in_progress()` returns its current state. | `a9bdca3` |
| 5 | Dust balances | Small positive balances stayed cached; zero balances with pending rewards could also remain. | Sync and purge remove balances below a separate ICG cutoff while preserving pending rewards. | `9679863` |

**Implementation:** [Indexer.mo](../../src/backend/src/Indexer.mo)

---

## 1. ICPSwap Deposit Fee Accounting

### Problem

In the separate deposit-and-swap path, the pool credits the deposited amount minus its deposit fee. Passing the amount before that deduction to `swap` requests more than the available internal pool balance and can produce `Illegal deposit balance in pool`.

Using the same excessive amount for rollback also asks the pool to withdraw more than it credited.

### Fix

`execute_automated_swap` calculates the spendable ICG amount after the deposit fee:

```motoko
let actualSwapAmount = if (swapNetAmount > icg_token_fee) {
  swapNetAmount - icg_token_fee
} else {
  0
};
```

The automatic path uses this amount for:

1. `get_swap_quote`, so the minimum output is based on the amount that can actually be swapped.
2. `poolSvc.swap`, through `amountIn`.
3. `execute_swap_rollback`, when the swap returns an error after a successful deposit.

`admin_execute_swap` applies the corresponding deduction with `tokenInFee` for an ICG-to-ICP sale. An ICP-to-ICG purchase uses `depositFromAndSwap`; its quote and combined request retain the full input for that operation.

For example, a deposit request of `1,000,000` token units with a `10,000`-unit deposit fee leaves `990,000` units available inside the pool. The subsequent swap or rollback request must use that credited amount. A rollback withdrawal may itself incur its applicable fee.

### Verification

[test_swap_deposit_fees_local.py](https://github.com/TrueBadlander/Infinite-ICP-Glitch-ICG/blob/fix/swaps-and-payouts/tests/test_swap_deposit_fees_local.py) checks automatic and manual ICG sells, successful withdrawals, failed-swap rollback amounts, and the full input used by manual ICP buys. The pool fixture rejects requests exceeding its credited balance.

These tests use explicit pool and ledger mocks. They verify request accounting, not live AMM pricing or token taxation. The change does not automatically recover balances stranded by earlier swaps.

---

## 2. Reserve Pending Team Fees Before Holder Distribution

### Problem

`pending_team_fee_balance` records ICP owed to the team when payment is delayed, fails or remains below the automatic payment threshold. That ICP may still be present in the Indexer's ledger balance.

Previously, subtracting only unknown holder transfers left the team's pending share available for allocation to holders.

### Fix

Both `get_rewards_preview` and `distribute_rewards_inner` reserve the same liabilities:

```motoko
let reservedICP = reserved_unknown_icp() + pending_team_fee_balance;
let availableICP = if (ledgerBalance > reservedICP) {
  ledgerBalance - reservedICP
} else {
  0
};
```

Existing pending holder rewards are then accounted for before allocating new proportional rewards. For example, with `10 ICP` in the ledger, `2 ICP` owed to the team, `1 ICP` reserved for unknown holder transfers and `3 ICP` of pending holder claims, only `4 ICP` remains for new proportional awards, before their transfer fees.

If the reserved amount equals or exceeds the ledger balance, available ICP is zero. The subtraction cannot underflow.

The team transfer journal described below is already included in `pending_team_fee_balance`; it is not added as a second reservation.

### Verification

[test_team_fee_reservation_local.py](https://github.com/TrueBadlander/Infinite-ICP-Glitch-ICG/blob/fix/swaps-and-payouts/tests/test_team_fee_reservation_local.py) checks preview amounts against actual local holder payments, reservations equal to or greater than the ledger balance, retrying unpaid holder rewards, and reservation persistence across an upgrade.

This protects future allocations. It does not reconstruct or recover a team share that an earlier version already distributed to holders.

---

## 3. Team Fee Transfer Journal, Retries & Concurrency

### Problem

A ledger call can execute a payment even if the caller never receives its result. Sending again with a new timestamp, amount or destination can create a second payment instead of confirming the original one.

There were two additional risks: automatic payments and manual flushes could overlap, and clearing the entire pending balance after an awaited payment could erase fees accrued during that wait.

### Stable transfer identity

Automatic payments and `admin_flush_pending_team_fee` now call `send_pending_team_fee`. Before dispatch, the helper saves a `TeamFeeTransfer` in the stable `pending_team_transfer` field.

| Saved data | Purpose |
| --- | --- |
| Ledger and recipient account | Retry against the original ledger and destination, even after configuration changes. |
| Net amount and ledger fee | Preserve the exact payment and its gross liability. |
| Memo and `created_at_time` | Reuse the original transaction identity for ledger deduplication. |
| Round, fee percentage and pre-fee ICP amount | Retain the original context for the confirmation record. |
| `needs_manual_check` | Stop automatic resubmission after an unknown transfer becomes too old to retry. |

`last_team_transfer_timestamp` is also stable. A fresh payment uses a timestamp greater than the previous one, even if the current clock reading has not advanced. Retrying an existing payment keeps its saved timestamp.

### Result handling

| Ledger result | Action |
| --- | --- |
| `#Ok` or `#Err(#Duplicate(_))` | Confirm once, update team counters, subtract the captured gross payment and clear its journal entry. |
| The awaited call throws | Keep the original attempt and its reserved balance for a later retry. |
| Definite `#Err` on a first attempt | Clear the attempted transfer record, but retain the unpaid team debt. |
| `#Err` while retrying an unknown attempt | Keep the saved attempt. A retry error does not establish that the original payment failed. |
| `#TooOld` while retrying an unknown attempt | Set `needs_manual_check`, retain the reservation and block further sends pending ledger review. |

The owner-only `get_pending_team_transfer()` query exposes the saved attempt, including its manual-review status. This change does not add an administrative resolution method for a transfer marked for manual review.

### Preserve fees accrued during a payment

On confirmation, the helper subtracts only the captured payment:

```motoko
let gross = transfer.amount + transfer.fee;
pending_team_fee_balance -= gross;
total_team_fees_collected += gross;
total_team_fees_distributed += transfer.amount;
pending_team_transfer := null;
```

If `2 ICP` is being sent and another swap accrues `0.5 ICP` during the await, confirming the original payment leaves `0.5 ICP` pending. It does not reset the whole balance to zero. Gross counters include the ledger fee; net counters record what the team receives.

### Shared lock and upgrades

The transient `team_transfer_in_progress` lock covers both automatic and manual sends and is released in `finally`. A second send cannot dispatch while the first one is awaiting the ledger.

The lock itself is not persistent. The transfer journal is stable, so an upgrade retains the arguments needed to retry an unresolved payment. An existing attempt is resolved before a later call can send newly accrued fees, and changing or removing the current team account does not change the saved destination.

### Verification

[test_team_fee_recovery_local.py](https://github.com/TrueBadlander/Infinite-ICP-Glitch-ICG/blob/fix/swaps-and-payouts/tests/test_team_fee_recovery_local.py) exercises lost replies, retry errors, duplicate confirmation, upgrades and configuration changes, overlapping automatic/manual sends, fees accrued during an outstanding payment, and expired attempts.

The journal protects attempts recorded by this implementation. It cannot reconstruct an unknown team payment made before the journal existed. Automatic resolution also depends on the ledger's deduplication window; an expired unknown attempt requires ledger evidence before deciding whether another payment is owed.

---

## 4. Expose Reward Distribution Progress

### Problem

Clients could query reward data without a dedicated way to tell whether a distribution was still running. This matters when a round remains active across multiple ledger calls.

### Fix

The new public query exposes the existing distribution lock:

```motoko
public query ({ caller }) func is_distribution_in_progress() : async Bool {
  guard_query(caller);
  distribution_in_progress;
};
```

The method is registered in the existing ingress checks and uses `guard_query`. It returns `true` while a distribution is active and `false` when it is idle.

The concurrency guard predates this commit. This addition exposes its state; it does not introduce a second distribution lock. The result is a running/idle indicator, not a completion percentage or confirmation that every payment succeeded. A finished round may still have unpaid or unknown transfers.

### Verification

[test_distribution_progress_local.py](https://github.com/TrueBadlander/Infinite-ICP-Glitch-ICG/blob/fix/payouts-and-sync/tests/test_distribution_progress_local.py) checks owner and anonymous queries before, during and after a held payout. It also checks that an overlapping request does not clear the active lock, and that rejected payments return the query to idle while preserving debt for the next round.

---

## 5. Filter Dust Balances Without Losing Pending Rewards

### Problem

Very small positive ICG balances stayed in the holder cache and continued to participate in scans. Zero-balance accounts could also remain solely because they had an unpaid reward.

Cache membership and reward debt serve different purposes: the cache supplies holdings for new proportional awards, while `pending_rewards` stores ICP already owed. Keeping an old cached holding because a debt exists can incorrectly give that account a share of new rewards after its actual holding falls below the cutoff.

### Separate ICG and ICP thresholds

```motoko
stable var min_reward_threshold : Nat = 10_000;
stable var min_holder_balance : Nat = 10_000;
```

| Field | Unit | Purpose |
| --- | --- | --- |
| `min_reward_threshold` | ICP e8s | Threshold used by ICP payout checks. |
| `min_holder_balance` | ICG e8s | Minimum token balance retained in the holder cache. |

The ICG cutoff is `10,000` base units, or **0.0001 ICG**. The two values are independent despite sharing the same initial number. This change does not add an owner setter for the holder cutoff.

### Sync, purge and re-entry

During `step()`, a refreshed balance is stored only when the account passes `should_cache_account` and its balance is at least `min_holder_balance`. Otherwise, its cached entry is removed, including when a pending reward exists.

The purge pass also removes zero and below-threshold balances and adjusts the tracked-account count. An account exactly at the cutoff remains cached.

Once removed, that holding no longer contributes to the cached eligible-balance denominator or receives fresh proportional rewards. `pending_rewards` remains separate, and the existing pending-only payout path can still pay an eligible account's debt, subject to available ICP and the normal payout checks.

A later token transaction can cause the account to be read again. If its current balance reaches the cutoff, it re-enters the cache and can receive new proportional rewards. Removal does not change or burn tokens on the ledger.

### Upgrade and performance behavior

The cutoff is stable. Existing cached dust is removed when the relevant balances are refreshed or a purge runs; `postupgrade` restores and recounts the cache without purging it. Idle timer ticks can skip cleanup, while `admin_tick` and `fetch_and_analyze` run the purge path.

This reduces the number of retained accounts. It does not replace full-map scans with a different algorithm: purge and distribution still scale with the accounts they process. No memory, instruction or cycle benchmark is claimed here.

### Verification

[test_dust_balances_local.py](https://github.com/TrueBadlander/Infinite-ICP-Glitch-ICG/blob/optimize/indexer-queries/tests/test_dust_balances_local.py) covers eight distribution scenarios, including balances below, at and above the cutoff, removal after a failed payout, pending debt after zero-balance eviction, later re-entry and upgrade persistence. The upgrade scenario starts with an already-filtered cache and verifies that the cache and pending debt survive.

The test compares actual local ICP ledger balance changes with expected net payments and wallet reward totals. It verifies that a removed holder receives its existing debt without receiving a new share based on stale holdings.

---

## Local Regression Tests

All five scripts passed against the corresponding commit's source snapshot. Each runs on a disposable local replica; none targets mainnet.

| Test script | Main coverage | Result |
| --- | --- | --- |
| `test_swap_deposit_fees_local.py` | Credited swap inputs, quotes, rollback withdrawals and manual ICP buys | Passed |
| `test_team_fee_reservation_local.py` | Preview/payout agreement, insufficient funds, holder debt and upgrades | Passed |
| `test_team_fee_recovery_local.py` | Lost replies, identical retries, locking, accrual and manual-review state | Passed |
| `test_distribution_progress_local.py` | Idle/running queries, overlapping requests, rejection and recovery | Passed |
| `test_dust_balances_local.py` | Threshold boundaries, cache removal, debt-only payments and re-entry | Passed |

Run from the repository root with Python 3.11+, `dfx`, and the compiler and Mops dependencies specified by `mops.toml` already cached locally:

```bash
python3 tests/test_swap_deposit_fees_local.py
python3 tests/test_team_fee_reservation_local.py
python3 tests/test_team_fee_recovery_local.py
python3 tests/test_distribution_progress_local.py
python3 tests/test_dust_balances_local.py
```

The swap suite uses mock pool and ledger actors and a temporary entry hook for the automatic swap. Team reservation and recovery suites use temporary setup/entry hooks to exercise the production accounting and transfer helper. Distribution-progress and dust tests run the production Token and Indexer unchanged against a controlled ICP ledger.

These tests cover the local failure paths and representative upgrade state. They do not establish that the deployed canister matches these commits, certify an upgrade from the exact mainnet state, or validate live ICPSwap behavior.

See [Local Indexer regression tests](../../tests/README.md#local-indexer-regression-tests) for the test setup and individual scope.

## Related Reports

- [Distribution payout hardening and reconciliation](DISTRIBUTION_PAYOUT_HARDENING_AND_IDEMPOTENCY_2026-11-12.md): holder transfer recovery and pending reward accounting.
- [Upgrade scalability and wallet reward metrics](UPGRADE_SCALABILITY_AND_REWARD_METRICS_2026-11-12.md): persisted wallet totals, round metadata and net/gross reward metrics.
- [Query and algorithm performance optimization](QUERY_AND_SYNC_PERFORMANCE_OPTIMIZATION_2026-10-23.md): cached account counts and sync behavior. Section 5 of this report updates the earlier zero-balance retention behavior.
