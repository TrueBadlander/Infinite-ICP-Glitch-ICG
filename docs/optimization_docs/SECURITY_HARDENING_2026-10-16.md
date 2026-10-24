Author: Youssef Rady
**Date:** 2026-10-16, updated 2026-10-20 | **Status:** Implemented

---

| #   | Fix                                   | Canister       | Impact                                |
| --- | ------------------------------------- | -------------- | ------------------------------------- |
| 1   | Ingress pre-check (`inspect_message`) | Indexer        | Stops cycle drain on admin calls      |
| 2   | Ingress pre-check (`inspect_message`) | Token          | Stops cycle drain on admin calls      |
| 3   | Owner gate on manual `swap`           | Indexer        | Prevents unauthorized treasury swaps  |
| 4   | Owner gates on sync/preview           | Indexer        | Prevents spamming paid methods        |
| 5   | Removed test helpers                  | Indexer        | Shrinks attack surface                |
| 6   | Made rewards calc a query             | Indexer        | Saves consensus cost                  |
| 7   | Record stranded ICP for recovery      | Indexer        | Prevents permanent fund loss          |
| 8   | Removed ICP approval memo             | Indexer        | Fixes ICP→ICG swap direction          |
| 9   | Candid interface hiding               | —              | Tried, reverted (won't work with dfx) |
| 10  | Query method DOS protection           | Indexer, Token | Blocks forced update calls            |
| 11  | Inter-canister query guard (`guard_query`) | Indexer   | Stops canisters running paid queries |

Before: 43 admin methods checked `caller == owner` _inside_ the method. The canister paid for the check, even when it failed. Anyone could loop calls and drain cycles. With auto top-up on, that cost comes from the rewards meant for token holders.

The Internet Computer provides `inspect_message`, which runs on the receiving replica _before_ consensus. Returning `false` rejects the message before normal update execution. Sections 1 and 2 use it against both vectors: queries forced as updates, and unauthorized admin calls.

## 1. Block both DOS vectors: queries forced as updates + early rejections before consensus

### 1.1 The DOS vector: queries can be forced through consensus

Query methods are normally free (run on one replica). But the `--update` flag forces them through consensus — expensive. An attacker spams these:

```bash
dfx canister call <canister-id> status --update --network ic
dfx canister call <canister-id> get_events_count --update --network ic
```
Each forced call is rejected after the canister pays. Small per-call cost, but uncapped.

1.2 The defense: inspect_message rejects before consensus

Both canisters now implement is_query_method() in inspect_message. When a query arrives as an update, it's rejected before consensus at zero cost.

Indexer: 21 protected queries (status, get_events, get_recent_events, calculate_estimated_rewards, etc.) — free for anyone; all updates require owner or controller.

Token: 30 protected queries (all ICRC-1/3/4/10/106 reads, public getters) — free for anyone; admin calls require the owner.

Validation: Script check-query-dos-protection.sh extracts every public ... query ... func from both sources and confirms it's in the protect list.

Impact: Query DOS attacks cost zero cycles to reject. Legitimate query calls via the correct path are unaffected. Clients annotating their calls ['query'] see no change.

Without it: Stranger can burn cycles by hammering queries with the --update flag.

### 1.3 Third vector: queries called by other canisters (`guard_query`, #12)

`inspect_message` only runs for messages from users. A call from another canister skips it, and a query called from a canister runs on the indexer as a replicated call that the indexer pays for. Any canister could loop over the largest query (`get_events(null, null, variant { Yes })`, up to 2 MiB per reply) at our cost.

**The fix:** every indexer query starts with `guard_query(caller)`:

```motoko
// Queries are free only when called from a wallet; calls from other canisters are paid by us
private func guard_query(caller : Principal) {
  if (not Principal.isAnonymous(caller) and is_canister_principal(caller)) {
    D.trap("Inter-canister query calls are not allowed");
  };
};
```

- **Allowed:** anonymous callers (the landing page) and user principals (29 bytes: Plug, Internet Identity, `dfx` identities).
- **Rejected:** canister principals (shorter than 29 bytes).
- **Coverage:** 20 of the 21 indexer queries. The 21st, `get_nonzero_accounts_page`, is owner-only (`assert_owner`), which already rejects canisters that are not controllers.

**Impact:** a rejected call is not free, because `inspect_message` can't run first. It stops after one check, so the expensive part (running the query and building the reply) is never paid. Users and the landing page see no change.

**Token: no guard on purpose.** ICPSwap and other canisters must keep reading balances and metadata from the token.

**Validation:** `check-query-dos-protection.sh` has a `check_query_guards` step that fails if any indexer query lacks `guard_query(caller)` or `assert_owner(caller)`. Checked on a local replica (2026-10-20): `get_events_count` as anonymous and as `alice` works. Through the local cycles wallet (a canister) it fails with `IC0503 … 'Inter-canister query calls are not allowed'`.

**Without it:** any canister can make the indexer pay for its biggest queries, with no limit.


<div style="page-break-before: always;"></div>

---
## 2. Early Rejection of Unauthorized Calls

### Indexer `inspect_message`

Added a hook that identifies every public method. Queries and `calculate_estimated_rewards` are available to everyone. Other methods require the caller to be the owner or a controller.

**Why:** Prevents unauthorized callers from consuming cycles by repeatedly invoking administrative methods. Rejections happen before consensus.

**Impact:** The owner and operators see no change. Unauthorized callers receive `canister_inspect_message explicitly refused` instead of an `Unauthorized` response after normal update execution. The landing page is unaffected.

**Without it:** Anyone could burn the Indexer's cycles by spamming admin calls, each incurring a small cost.
### Token `inspect_message`

The Token uses the same mechanism. ICRC reads remain available to everyone, while protected methods are restricted to authorized callers.

**Why:** Moves rejection ahead of consensus, matching the authorization logic already in the code.

**Impact:** Wallets see no change. Public reads remain accessible as before.

**Without it:** Unauthorized callers could repeatedly invoke protected administrative methods and consume the Token canister's cycles.

<div style="page-break-before: always;"></div>

## 3. Owner Gates on Admin Methods

### Manual `swap`

Added `assert_owner` to the public `swap` method.

**Why:** It had no check. Anyone could call `swap(#ICGToICP, amount)` and push treasury ICG through ICPSwap at whatever price. Only the owner can trigger manual swaps. The 3-minute timer runs normally. The method is kept for recovery operations.

**Without it:** An attacker can't steal funds directly, but can force bad timing, front-run the pool, or trigger stuck-ICP failures at will.

### Sync and Preview Methods

Added `assert_owner` to `fetch_and_analyze`, `admin_tick`, `get_rewards_preview`, and `get_nonzero_accounts_page`.

**Why:** These methods do real work (ledger calls, iteration over all holders) and are paid for by the Indexer. Operators use these methods from the owner identity. No consumer change.

**Without it:** Anyone could repeatedly call these methods to force the canister to perform paid work.

---
## 5. Removed test helpers

**What:** Deleted `get_icp_balance` and `get_swap_quote_test`.

**Why:** Both were test conveniences that made inter-canister calls at indexer expense. Nothing internal used them. The indexer's balance is public on the ICP ledger; the pool's quotes are public on ICPSwap.

**Without it:** Dead code on the attack surface.

## 6. Made rewards calc a query

**What:** `calculate_estimated_rewards` is now `public shared query` (was update).

**Why:** Pure math, no state writes, no calls. No reason to run through consensus.

**Impact:** Free for callers, fast. Still open to everyone.

**Without it:** Every reward calc call burns cycles and goes through consensus for nothing.

---
### 7. Recover Stranded ICP from Failed Swaps

**What:** Added `record_stranded_pool_funds` to record the pool, token, amount, and fee in `pending_rollback_*` and log a `RollbackFailed` event. It's called from both the manual `swap` and timer's `swap_icg_for_icp_internal` paths. Repeated failures for the same pool and token are summed, not overwritten.

**Why:** The ICG-to-ICP flow is transfer → deposit → swap → withdraw. If the final withdraw fails, the ICP remains in the pool's unused balance for the Indexer's account. Previously, both paths only logged the failure without recording the rollback state, leaving `admin_retry_rollback` with nothing to retry. Since the pool account belongs to the Indexer, recovery required a canister upgrade.

**Impact:** `get_recent_events` shows the stranded amount, and the owner can call `admin_retry_rollback` once the cause is fixed. The timer leaves `last_swap_timestamp` unchanged, allowing retries on the next tick.

**When it matters:** Whenever a withdraw fails after a successful swap, due to an incorrect ICP fee, a pool-side error, or a transient failure. The reviewer reproduced this on a test pool. Repeated timer retries could strand additional ICP each time.

---
## 8. Fix ICP approval memo

**What:** In `SwapHelpers.mo`, ICP approvals now use `null` memo. ICG approvals keep the descriptive text.

**Why:** The old memo was 46–52 bytes. ICP ledger rejects ICRC memos >32 bytes. 
ICG allows 64 bytes, so the same code worked for ICG but broke for ICP.
 
The ICP→ICG swap direction now works. Nothing else changes.

**Without it:** ICP→ICG swaps trap with `memo field is too large`. This direction has never executed on mainnet (timer only sells ICG), but the fix costs nothing and helps recovery.

<div style="page-break-before: always;"></div>

## 10. Candid interface hiding

Tried to hide admin method names from the public Candid interface, but reverted the change.

**Reason:** Motoko doesn't support hiding individual methods like Rust does. I also tried pointing `dfx.json` to custom Candid interfaces with admin methods removed, but the build failed because dfx requires the override to be a subtype of the actual interface. Candid allows adding methods through an override, but not removing existing ones.

Setting the Indexer's interface to `visibility: private` would also hide public transparency queries from Candid UI and explorers, harming public verifiability.

**Decision:** Both canisters publish their full interfaces. Admin methods are protected by `inspect_message` and in-body authorization checks, so hiding their names adds little security. Security through obscurity isn't ideal; open-source code and transparent development align with blockchain's culture of public verifiability. If needed later, post-build `ic-wasm` rewrites could strip the interface metadata.

---
## Verification

| Check | Result |
|-------|--------|
| `dfx build --check indexer` | ✓ |
| `dfx build --check icg_ledger` | ✓ |
| ICP ledger memo limit | 46-byte rejects, 10-byte accepts |
| Candid subtype direction | Extra method ✓, removed method ✗ |
| Mainnet event log | 0 ICP→ICG swaps ever executed |
| `scripts/check-query-dos-protection.sh` (incl. `check_query_guards`) | ✓ (2026-10-20) |
| `guard_query`, local replica: anonymous / user / canister caller | works / works / refused |

---
## Post-deployment checks

1. From non-owner: call any admin method → `canister_inspect_message explicitly refused`
2. From owner: same call → success
3. Anonymous: call `status`, `get_recent_snapshots` → normal results (landing page still works)
4. Any identity: call `icrc1_balance_of` on token → normal results 
5. Call an indexer query through a cycles wallet (`dfx canister --network ic call indexer get_events_count --wallet <wallet-id>`) → `Inter-canister query calls are not allowed`. The same query without `--wallet` still works.
6. **Optional recovery test:** Set wrong ICP fee → wait for timer swap to fail at withdraw → confirm `get_recent_events` shows `RollbackFailed` with amount → restore fee → call `admin_retry_rollback` → confirm ICP arrives in indexer
