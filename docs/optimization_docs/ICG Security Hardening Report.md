- **Date:** 2026-10-16
- **Scope:** Indexer canister, Token canister
- **Status:** Implemented in the working tree, compiled, not yet deployed to mainnet

---
## 1. Summary

An external review tested the live canisters and reported three backend issues: a public swap method anyone could call, ICP getting stuck in the ICPSwap pool when a withdraw failed after a successful sell, and the ICP to ICG direction crashing on every attempt. Our own review of the indexer's public surface found a wider pattern: most admin methods were callable by anyone and only rejected after the canister had already paid for the call.

This report lists every change made in response, why it was made, what it affects, and when the underlying problem would have occurred.

| #   | Change                                                    | Canister / file   | Severity addressed                      |
| --- | --------------------------------------------------------- | ----------------- | --------------------------------------- |
| 1   | Ingress pre-check (`inspect_message`)                     | Indexer           | Cycle drain by strangers                |
| 2   | Ingress pre-check (`inspect_message`)                     | Token             | Cycle drain by strangers                |
| 3   | Owner gate on manual `swap`                               | Indexer           | Unauthorized treasury swaps             |
| 4   | Owner gates on sync and preview helpers                   | Indexer           | Cycle drain, data exposure              |
| 5   | Removed two unused test helpers                           | Indexer           | Attack surface                          |
| 6   | Rewards calculator made a query                           | Indexer           | Wasted consensus cost                   |
| 7   | Stranded ICP recorded for recovery                        | Indexer           | Permanent loss of swap proceeds         |
| 8   | ICP approval memo removed                                 | Indexer helper    | ICP to ICG direction unusable           |
| 9   | Candid interface hiding                                   | dfx.json          | Evaluated and reverted                  |
| 10  | Query method DOS protection (`is_query_method`)           | Indexer, Token    | Query-as-update DOS attacks             |
| 11  | Resource allocation (memory reserved, compute documented) | scripts/deploy.sh | Starvation under subnet load            |
| 12  | Bounded and paginated public queries                      | Indexer           | Oversized replies, unbounded query work |

---

## 2. Background: how an update call is charged

Every call to a canister is either a **query** or an **update**.

- A query runs on one replica, returns immediately, and costs the canister nothing.
- An update goes through consensus and is executed on every replica in the subnet. The canister pays for the ingress message and for the instructions it runs, even if the method immediately rejects the caller.

Before this work, the indexer had 54 update methods. 43 of them checked `caller == owner` inside the method body. That check is correct, but it runs *after* the canister has already paid. Anyone could loop calls to `admin_set_owner` or similar and the indexer would fund every rejection. With auto top-up enabled, that cost is ultimately paid from the ICP reward pool that belongs to holders.

The Internet Computer provides `inspect_message` for exactly this case. It runs on the receiving replica before consensus. Returning `false` drops the message at zero cost to the canister.

---

## 3. Changes in detail

### 3.1 Indexer `inspect_message` hook

**What changed.** A `system func inspect` was added to `Indexer.mo` directly after `assert_owner`. It names every public method. Query methods and `calculate_estimated_rewards` are allowed for any caller. Every update method requires the owner or a controller.

**Why.** Strangers could trigger paid rejections on 43 admin methods. The hook moves the rejection in front of consensus, where it is free.

**Impact.** No change for the owner, the dashboard, or the shell scripts, which already call as the owner identity. Anonymous or third-party principals now receive a `canister_inspect_message explicitly refused` error instead of an `Unauthorized` trap. The landing page is unaffected because its reads are queries.

**When it would have happened.** Any time, by anyone, with no precondition. The cost per call is small, so this is a slow drain rather than a sudden failure, but it is uncapped.

**Important detail.** `inspect_message` only sees ingress calls from users. Calls from other canisters bypass it. Every in-body `assert_owner` check therefore stays in place. The two layers are deliberate.

### 3.2 Token `inspect_message` hook

**What changed.** The same mechanism was added to `Token.mo`, mirroring each method's existing in-body check exactly:

- Open to everyone: all ICRC-1, ICRC-3, ICRC-4, ICRC-10 and ICRC-106 methods, `get_transactions`, `get_tip`, `burn`, `deposit_cycles`, and the public getters.
- Owner only: all `admin_*` methods, `mint`, the archive maintenance methods, and the two owner-only queries.
### 3.3 Owner gate on the manual `swap` method

**What changed.** `assert_owner(caller)` was added as the first line of the public `swap` method.

**Why.** The method had no caller check at all, and no internal code calls it. Anyone could call `swap(#ICGToICP, amount)` and push treasury ICG through ICPSwap at an amount of their choosing. The reviewer demonstrated this by pressing it four times concurrently.

**Impact.** Only the owner can trigger a manual swap. The 3-minute timer, which performs the production swaps, is unchanged. The method is kept rather than deleted because it is useful for recovery.

**When it would have happened.** Any time the treasury held ICG above the dust threshold. On mainnet this is the normal state between timer ticks. An attacker could not steal funds directly, but could force badly timed sells, front-run them on the pool, or trigger the stuck-ICP failure described in 3.7 at will.

### 3.4 Owner gates on sync and preview helpers

**What changed.** `assert_owner(caller)` was added to `fetch_and_analyze`, `get_rewards_preview`, `get_nonzero_accounts_page`, and `admin_tick`.

**Why.** `fetch_and_analyze` and `admin_tick` both force a ledger sync, which is an inter-canister round trip paid by the indexer and able to race with the timer's own sync. `get_rewards_preview` awaits the ICP ledger and iterates every holder on each call. 

**Impact.** No consumer change. Operators continue to use them from the owner identity.

**When it would have happened.** Any time. These were the cheapest methods for a stranger to spam because each one made the canister do real work.

### 3.5 Removed `get_icp_balance` and `get_swap_quote_test`

**What changed.** Both methods were deleted from `Indexer.mo`.

**Why.** Both were test conveniences that made an inter-canister call at the indexer's expense. Nothing internal used them, and no consumer called them. The indexer's balance is public on the ICP ledger anyway, and the pool's quote is public on ICPSwap.

### 3.6 `calculate_estimated_rewards` made a query

**What changed.** The method is now `public shared query`.

**Why.** It is pure arithmetic with no state writes and no inter-canister calls. As an update it went through consensus for nothing. the method is now free for the canister and faster for callers. It remains open to everyone and is the only non-query method in the indexer's public allow list.

### 3.7 Stranded ICP is now recorded for recovery

**What changed.** A new private helper `record_stranded_pool_funds` writes the pool, token, amount and fee into the existing `pending_rollback_*` state and logs a `RollbackFailed` event with an explanatory note. It is called from both places where a withdraw can fail after a successful swap: the manual `swap` ICG to ICP path and the timer's `swap_icg_for_icp_internal`. Repeated failures for the same pool and token are summed rather than overwritten.

**Why.** The ICG to ICP flow is transfer, deposit, swap, withdraw. If the final withdraw fails, the swap has already happened and the ICP sits in the pool's unused balance for the indexer's account. Before this change, both code paths only logged the failure. The rollback state was never written, so `admin_retry_rollback` had nothing to retry. The pool account belongs to the indexer canister, so no external identity can withdraw it either. In practice the ICP was recoverable only by writing new code and upgrading the canister.

fix: .** After a withdraw failure, `get_recent_events` shows a `RollbackFailed` entry naming the amount, and `admin_retry_rollback` pulls the ICP out of the pool once the underlying cause is fixed. The timer deliberately leaves `last_swap_timestamp` unchanged so it retries on the next tick, as before.

**When it would have happened.** Whenever ICPSwap's withdraw rejected the call after a successful swap. Known triggers are a wrong ICP fee configured on the indexer, a pool-side internal error, or a transient failure. The reviewer reproduced it on a test pool. Each timer retry that hit the same failure would have stranded more ICP.

### 3.8 ICP approval memo removed

**What changed.** In `SwapHelpers.mo`, `buildMemo` now returns `null` for ICP approvals. The descriptive text memo is kept for ICG approvals.

**Why.** The helper built a memo of the form `icg-approve:<phase>:amt=<n>:ts=<nanoseconds>`, which is 46 to 52 bytes. The ICP ledger rejects ICRC memos longer than 32 bytes. This was verified against mainnet from an identity holding no ICP: a 46-byte memo trapped with `the memo field is too large`, while a 10-byte memo passed validation and failed only on balance. The ICG token allows 64-byte memos, which is why the same helper worked for ICG.

**Impact.** The indexer's ICP to ICG direction now works. Nothing else changes.

**When it would have happened.** Only when the indexer itself bought ICG with ICP, which is the `#ICPToICG` branch of the manual `swap` method. The automated workflow never does this: the timer sells ICG for ICP, and users buy ICG directly from the pool without the indexer. The mainnet event log confirms this direction has never completed. The fix is correct but low urgency, and is kept because it costs nothing.

### 3.9 Candid interface hiding: evaluated and reverted

**What was tried.** The reviewer suggested hiding admin method names from the public Candid interface. dfx allows a per-canister `candid:service` metadata override pointing at a custom file. Stripped interfaces were generated for both canisters.

**Why it failed.** dfx requires the override to be a Candid *subtype* of the real interface. In Candid a service with more methods is the subtype, so an override may add methods but never remove them. This was confirmed experimentally: a file with one extra method built, a file with one method removed was rejected. Motoko has no per-method hidden attribute.

**What was done instead.** The indexer's interface was briefly set to `visibility: private`, which hides the entire interface from non-controllers. This was then reverted because it would also hide the transparency queries, such as distribution snapshots, from Candid UI and explorers, which works against the project's public-verifiability goal. Both canisters now publish their full interface, as they did before. Access control is provided by the `inspect_message` hooks and in-body checks, not by obscurity.

**If method hiding is wanted later.** The `ic-wasm` tool can rewrite the metadata section of the built wasm with no subtype check. That requires a small post-build script and installing with `dfx canister install --wasm`.

---
## 4. Verification performed

| Check | Result |
|-------|--------|
| `dfx build indexer --check` | 0 errors |
| `dfx build icg_ledger --check` | 0 errors |
| ICP ledger memo limit | 46-byte memo trapped, 10-byte memo accepted |
| Candid subtype direction | extra method accepted, removed method rejected |
| Mainnet event log | 0 ICP to ICG swaps ever executed |

Not performed: runtime test of the `inspect_message` rejection and of the stranded-ICP recovery. No local replica was running. Both are covered by the checks in section 6.

### 4.11 Query Method DOS Protection

**The Problem:** Query methods (read-only, normally free via the query ingress path) can be forced to run as update ingress calls using the `--update` flag in dfx. Update ingress calls go through expensive replicated execution (consensus). An attacker can DOS the canister by spamming these forced calls:

```
dfx canister call fww3h-tqaaa-aaaap-quzra-cai status --update --network ic
dfx canister call fww3h-tqaaa-aaaap-quzra-cai get_events_count --update --network ic
```

**The Solution:** Both canisters implement `is_query_method()` helper function called from `inspect_message`. When a query method is submitted as an update ingress call, `inspect_message` intercepts it (before consensus) and rejects it immediately at zero cost. Legitimate query calls using the correct query path are unaffected.

**Implementation:**
- **Indexer.mo:** private `is_query_method()` classifies the `inspect` message variant; `inspect` returns `false` for any query name and otherwise applies the owner/controller rule
- **Token.mo:** same pattern; the owner-or-master-wallet and owner-only rules for update methods are unchanged
- **Protected:** 51 query methods in total (21 in Indexer including the new `get_events_page`, 30 in Token including the ICRC-1/3/4/10/106 reads)
- **Validation:** `scripts/check-query-dos-protection.sh` extracts every `public ... query ... func` from both sources and confirms each one is listed in `is_query_method()`

**Result:** Query method DOS attacks are prevented at zero cycle cost to the canister.

---
## 6. Post-deployment checks

1. From a non-owner identity, call any indexer admin method. Expect a `canister_inspect_message explicitly refused` error.
2. From the owner identity, call the same method. Expect success.
3. From an anonymous agent, call `status` and `get_recent_snapshots`. Expect normal results. This confirms the landing page still works.
4. On the token, from any identity, call `icrc1_balance_of`. Expect a normal result. This confirms wallets still work.
5. Optionally exercise recovery: set a deliberately wrong ICP fee with `admin_set_token_fees`, wait for a timer swap to fail at withdraw, confirm `get_recent_events` shows the `RollbackFailed` note with the amount, restore the fee, then call `admin_retry_rollback` and confirm the ICP arrives in the indexer.

