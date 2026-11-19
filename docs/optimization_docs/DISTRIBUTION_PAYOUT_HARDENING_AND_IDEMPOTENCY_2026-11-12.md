# Distribution payout hardening and reconciliation

- **Author:** Youssef Rady
- **Started:** 2026-11-12
- **Scope:** `src/backend/src/Indexer.mo` and `src/backend/src/Types.mo`
- **Status:** Description of the current source; this document does not certify the deployed canister.

## What changed

| Area | Current behavior |
| --- | --- |
| Concurrent rounds | `distribution_in_progress` rejects a second distribution while one is running. The transient lock is released in `finally`. |
| Transfer identity | Each round captures `round` and `roundCreatedAt` once. Immediate retries and later settlement reuse the original destination, amount, fee, memo, and timestamp. |
| Dispatch failure | A transfer call that throws before returning a promise restores that account's calculated reward and fee to `pending_rewards`; the batch stops sending further transfers. |
| Unknown result | A rejected await is retried with identical arguments. If the first result remains unknown, the transfer is recorded in stable `unknown_transfers` instead of being treated as unpaid. |
| Partial payment | When the attempted amount is smaller than the calculated entitlement, pending debt retains `item.reward - actualReward`, including if the attempted transfer is still unresolved. A future transfer fee is deducted from this remaining gross claim. |
| Late settlement | Confirmed transfers update wallet totals and emit `#UnknownTransferSettled`, including the original and settlement round numbers. |
| Reward accounting | `total_user_rewards_distributed` counts ICP sent **including ledger fees**; `total_net_rewards_distributed` counts ICP actually credited to recipients. |
| Excluded holders | An account in the owner-managed reward exclusion list remains in the balance cache, but is omitted from both the eligible ICG denominator and this round's recipients. Removing the exclusion restores eligibility from the cached balance without a new token transaction. A pre-existing pending debt stays reserved while the account is excluded and may be paid after eligibility returns. |

## Unknown transfer state machine

An exception while awaiting `icrc1_transfer` does not prove whether the ledger executed it. The immediate retry therefore uses exactly the original transfer arguments:

- `#Ok` or `#Err(#Duplicate(_))`: count the payment once as confirmed.
- A second exception: store the attempt in `unknown_transfers`.
- `#Err(_)` from the retry **after the first await threw**: the earlier attempt is still unknown, so store it in `unknown_transfers` too. A failed retry alone cannot establish that the first attempt failed.

At the start of a later distribution, `settle_unknown_transfers` retries each stored transfer with its original arguments. `#Ok` or `#Duplicate` confirms payment and updates the cumulative totals. `#TooOld` moves it to `unresolved_transfers` for manual ledger review; it is not automatically repaid. A thrown call or any other `#Err` leaves the record in `unknown_transfers` for a later attempt. The owner-only `get_unknown_transfers()` query exposes both queues.

This relies on the ledger's duplicate handling while the original transaction remains inside its deduplication window. Transfers that pass that window require a manual decision based on ledger evidence. The implementation does not claim that every unknown outcome can be resolved automatically.

### Original round history after late settlement

`#UnknownTransferSettled` records the late confirmation and wallet totals are updated. The original `#DistributionCompleted` event and `DistributionSnapshot` are **not rewritten**, so their `successful`, `distributedICP`, and top-recipient fields can differ from the eventual paid total for that round. Consumers reconciling historical rounds must include settlement events. Wallet metadata attributes the payment to its original round; if that wallet has since been paid in a newer round, its `lastPaidRound` remains the newer round.

## Gross and net metrics

For a completed transfer with net amount `amount` and ledger fee `fee`, the gross debit is `amount + fee`. During a round, the Indexer adds `distributedICP` to the gross total and `distributedICP - successful * feePerTransfer` to the net total. A transfer confirmed in a later settlement adds its stored `amount + fee` to gross and `amount` to net. `get_distribution_stats()` exposes both as `totalDistributedICP` and `netDistributedICP` in e8s.

On an upgrade where the new net counter is zero but the existing gross counter is positive, `postupgrade` initializes the net counter by summing `WalletRewardRecord.total` across the rewarded-wallet map. This is a **wallet-map scan**, not an `event_log` scan. Its accuracy depends on those wallet totals already containing the full historical net payouts; the code does not independently reconcile them against the ledger. Do not describe the new field as independently verified against mainnet without checking the deployed version and ledger history.

## Scope of verification

The source shows the handling above. Before deploying a new version, validate the exact candidate with local tests for successful, duplicate, rejected, unknown, expired, and partial transfers, plus an upgrade from a copy of the relevant stable state. A read-only mainnet query can inspect current counters and queues, but cannot exercise these failure paths or prove that they have never occurred.
