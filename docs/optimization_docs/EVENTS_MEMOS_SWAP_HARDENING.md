# Events, Ledger Memos and Swap Hardening

**Author:** Youssef Rady  
**Date:** 2026-Oct-21 → 2026-Oct-24
## 1. Summary

| # | Change | Type | Files |
|---|---|---|---|
| 1 | Users could not transfer or sell ICG on the mainnet token | Bug fix | `Token.mo` |
| 2 | One rejected reward transfer stopped the whole distribution round | Bug fix | `Indexer.mo` |
| 3 | Swap flow: errors after the swap are caught and logged with the state of the funds | Bug fix | `Indexer.mo` |
| 4 | Event fixes: repeated IDs, wrong labels, wrong event types | Bug fix | `Indexer.mo` |
| 5 | Other canisters can no longer call indexer queries at our cost | Hardening | `Indexer.mo`, `scripts/check-query-dos-protection.sh` |
| 6 | Memos on every outgoing indexer transfer and on tax transfers | Feature (auditing) | `utils/Memos.mo` (new), `Indexer.mo`, `swap/SwapHelpers.mo`, `Token.mo` |
| 7 | Token cycle check logs only problems, not every healthy check | Optimization | `Indexer.mo` |
| 8 | Duplicate check in balance sync: linear scan replaced by a hash set | Optimization | `Indexer.mo`, `utils/AccountUtils.mo` |

---

## 2. Bug fixes

### 2.1 Token: users could not transfer (verified on mainnet)

**Background: what `inspect` does.** On the Internet Computer, a canister can define an `inspect` function. When a **wallet** (a user, not another canister) calls the token, `inspect` runs first and returns true (accept) or false (refuse). If it refuses, the call never reaches the method and the wallet gets error IC0503. Calls from **other canisters** skip `inspect` entirely.

The token uses `inspect` to stop strangers from calling admin methods. It works like a list of rules, checked top to bottom:

| Rule | Methods | Who is accepted |
|---|---|---|
| Default (`case _`) | every method | owner only |

**Reason for the bug.** The default rule was written to lock all the admin methods in one line. But the public methods that every holder needs, `icrc1_transfer` (send tokens) and `burn`, were not listed above it. So they fell into the default rule and were locked to the owner as well. Nothing inside `icrc1_transfer` was wrong; the calls were refused before they reached it.

**Effect.** Any action where a wallet calls the token directly was refused. Actions where a canister calls the token still worked, because canister calls skip `inspect`:

| Action | Who calls the token | Worked on mainnet |
|---|---|---|
| Buy on ICPSwap | pool canister sends ICG to the buyer | yes |
| Sell on ICPSwap | user wallet sends ICG to the pool | **no** |
| Wallet-to-wallet send | user wallet | **no** |
| Indexer swap, burn, rewards | indexer canister | yes |

So users could buy ICG but not sell it. The token has no ICRC-2 (approve and transfer-from), so the only way to sell on ICPSwap is for the wallet to call `icrc1_transfer` to the pool; there was no workaround.

**How it was confirmed.** Test calls on the mainnet token `f7vq3-fyaaa-aaaap-quzqq-cai`: `icrc1_transfer` from an anonymous caller and from a normal test wallet were both refused with IC0503, `burn` was refused, and the same transfer from the owner was accepted.

**Fix (`Token.mo:324-326`).**
```motoko
        case (#icrc1_transfer _) { true };
        case (#burn _) { true };
        case (#deposit_cycles _) { true };
```
These three lines are placed above the default rule, so the public methods are accepted from any wallet. This does not remove any protection: bot blocking and the 5% tax are all checked inside `icrc1_transfer` itself, not in `inspect`. `icrc4_transfer_batch` stays owner-only. The fix needs a token upgrade to reach mainnet.

### 2.2 Distribution: a rejected transfer stopped the round

**Background: how a round works.** Every 5 minutes the indexer pays ICP rewards to holders. A round runs in this order:

1. Build the list of holders and their rewards. Rewards left unpaid from earlier rounds ("pending") are added to the list and **removed from the pending table**, because they are about to be paid.
2. Send the transfers in batches of 50 (`parallel_transfer_limit`): fire all 50, then wait for each answer.
3. After all batches, write the round's snapshot (who was paid, how much). The website reads these snapshots.

**Background: two kinds of failure.** When the indexer waits for a transfer's answer, it can get:

| Answer | Meaning | Handled before? |
|---|---|---|
| `#Ok` | Paid | yes |
| `#Err` | The ledger answered and refused (for example, bad fee). No ICP moved. | yes: the reward goes back to pending and is paid next round |
| Rejected call (an exception, no answer) | The call itself failed, for example the ledger was overloaded or unreachable. The indexer does not know whether ICP moved. | **no** |

**Reason for the bug.** `#Err` is a normal return value, and the code checked for it. A rejected call is not a return value; it is an exception. The line that waited for the answer (`await promiseInfo.promise`) had no `try ... catch`, so the exception stopped the whole function at that point. What that meant:

- Holders in the batches after the failure were never paid in that round.
- Their pending rewards had already been removed in step 1, so that money was not recorded anywhere to pay later.
- Step 3 never ran, so the round had no snapshot and the website showed nothing for it.

One temporary network error during a round was enough to cause all three.

**Fix (`distribute_rewards_impl`).**
1. **Catch the exception.** The wait is now inside `try ... catch`, so a rejected call no longer stops the round.
2. **Retry once.** On a rejected call, the same transfer is sent again. If the retry also fails, the reward is saved back to pending (like an `#Err`) and the round continues with the next holder.
3. **Never pay twice.** A rejected call does not tell us whether the first transfer went through, so a blind retry could pay the holder twice. To prevent this, every transfer in a round now carries the same `created_at_time` (set once when the round starts) plus the round memo. The ICP ledger remembers transfers for 24 hours: if it receives a transfer identical to one it already executed, it does not send ICP again and answers `#Duplicate`. So:
   - first attempt failed → retry is executed normally → `#Ok`
   - first attempt actually succeeded → retry is recognised → `#Duplicate`, counted as paid

Before this change `created_at_time` was empty, and the ledger only detects duplicates when it is set.

### 2.3 Swap flow (`swap_icg_for_icp_internal`)

- **Errors after the swap are caught.** Withdraw, team fee and burn run in `try ... catch`. The logged event says what state the funds are in:

| Failed step | State in the event |
|---|---|
| Withdraw | ICG sold, ICP in the pool, withdraw outcome unknown. Recorded for `admin_retry_rollback()`. |
| Team fee | ICP in the indexer, team fee outcome unknown, burn not done. |
| Burn | ICP in the indexer, team fee done, burn outcome unknown. |

- **Underflow guarded.** In cycle mode, `icpReceived - teamFee - icpForCycles` could trap after the last `await`, rolling back the `SwapExecuted` event. It now stops at 0.
- **Dead code removed.** An unreachable `D.trap("ICP canister not configured")` that would have rolled back its own error event.

### 2.4 Events

| Problem | Fix |
|---|---|
| `admin_clear_events` reset event IDs to 0, so IDs could repeat | IDs keep counting |
| Partial distributions logged "All transfers succeeded" | Text starts with `Partial: N failed` or `All succeeded` |
| Sync failures logged as generic `#Error` | Logged as `#BalanceSyncFailed` |
| `PoolWithdrawCompleted` repeated `SwapExecuted`, and its `swapTxId` held the ICP amount | `swapTxId` is the ICG ledger block; each event carries different details |
| Manual swap event labelled an amount as `TxID` | Label changed to `amount out` |

Old events keep their old values.

---

## 3. Hardening and auditing

### 3.1 Inter-canister query calls rejected

**Problem.** Another canister can call indexer queries as paid calls, and the indexer pays. The heaviest scan up to 10,000 events.

**Fix.** `guard_query(caller)` is the first line of 20 queries. It rejects canister callers but allows anonymous callers (the website queries anonymously). The Candid interface is unchanged. `scripts/check-query-dos-protection.sh` fails if any indexer query lacks `guard_query` or `assert_owner`.

### 3.2 Ledger memos

All memo texts are in `utils/Memos.mo`. `<n>` is the distribution round. The longest is about 22 bytes; the ICP ledger limit is 32.

| Transfer | Memo |
|---|---|
| Holder reward | `ICG:RWD:R<n>` |
| Team fee / team fee flush | `ICG:TEAM:R<n>` / `ICG:TEAM:FLUSH:R<n>` |
| Swap (auto / manual) | `ICG:SWAP:R<n>` / `ICG:SWAP:MAN:R<n>` |
| Burn (auto / manual) | `ICG:BURN:R<n>` / `ICG:BURN:MAN:R<n>` |
| Buy / sell tax (`Token.mo`) | `ICG:TAX:BUY` / `ICG:TAX:SELL` |
| Approvals to the pool | `ICG:APPROVE:SET` / `ICG:APPROVE:CLEAR` |

Unchanged: the CMC top-up memo `TOPT` (required by the CMC), user and DEX transfers (the caller's memo passes through), and ICPSwap pool calls (no memo field).

### 3.3 Token cycle check logging

The health check fires every 60 seconds. Under the old behaviour every check emitted an event regardless of outcome, producing up to 1,440 events per day from this source alone. The Internet Computer caps a query response at 2 MB; at that rate the `get_events` response would eventually exceed the limit, making the event log unfetchable. The fix keeps the event log lean by suppressing noise while retaining full visibility into real problems.

The 60 s check interval, thresholds and top-up rules are unchanged. Only logging changed:

| Situation | Event |
|---|---|
| Healthy | none, except one heartbeat per day |
| Top-up | always |
| Problem | first failure, then every 5th in a row (about 5 min) |
| Recovered | one event |

`get_token_cycle_status` gained `last_result`, `consecutive_failures` and `last_token_balance`. The admin dashboard ignores the extra fields.

---

## 4. Optimization: balance sync duplicate check

### 4.1
`step()` checked for duplicate accounts with a linear scan, up to about 500,000 comparisons per sync at `max_per_tick` = 500. It now uses a hash set, one O(1) lookup per account.

#### 4.2 **Sell-error message.** 
`Token.mo` did not zero-pad the fractional part of the max-sell amount: 0.05 ICG printed as `0.5000000` (7 digits) instead of `0.05000000` (8 digits). Fixed in `Token.mo` (`icrc1_transfer`, lines 878–885): fractional digits are left-padded with `"0"` in a `while` loop until the string is exactly 8 characters. Output now reads `0.05000000`. Needs a token upgrade to reach mainnet.

---
## 5. Open items (not implemented)

**Backups.** No backup job. History lives only inside the canisters and is lost with them (cycles drained, controller lost). One controller each. Auto top-up is off on mainnet for both canisters. Recommendation: hourly off-chain export, a second offline controller, a cycles alert, and a tested restore runbook. The token restore needs a design.


---

## 6. Verification

| Check                                                                     | Result                                             |
| ------------------------------------------------------------------------- | -------------------------------------------------- |
| Token compiles (moc 0.14.14)                                              | pass                                               |
| Token stable compatibility with mainnet                                   | compatible                                         |
| `dfx build --check indexer`                                               | pass                                               |
| `scripts/check-query-dos-protection.sh`                                   | pass; removing one guard makes it fail as expected |
| Runtime: transfer fix, query guard, reward retry, swap catch paths, memos | passed                                             |

Build checks recorded in this report were run on 2026-10-19.

Mainnet data used: distribution round 21, 193 events over about 471 hours, 22 swaps.
