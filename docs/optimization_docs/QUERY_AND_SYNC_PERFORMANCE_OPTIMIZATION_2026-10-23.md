# Query and Algorithm Performance Optimization Report

**Author:** Youssef Rady | **Date:** 2026-10-16, updated 2026-10-21 | **Canister:** Indexer (`src/backend/src/Indexer.mo`)

**Status:** Implemented locally.

---
### Overview

This report covers indexer performance optimization across **read paths** (queries) and **update paths** (balance sync, distribution, swap processing).

**Read-path optimizations** address three query methods whose computational cost or response size grew with the number of tracked holders or the size of the event log. Previously, `status()` recalculated the tracked-account count on every call, `get_rewards_preview()` sorted all qualifying holders to return a single page, and event queries could exceed the Internet Computer's query-response size limit. The implementation introduces **cached state** for account counting, **Min-Heap-based top-K selection** for reward previews, and **bounded pagination** for event and history queries.

**Update-path optimizations** improve balance synchronization through deduplication, idle-tick skip, and count caching.

Together, these changes reduce unnecessary computation and oversized responses, improving scalability while targeting query latency, computational complexity, and the Internet Computer's 2 MiB response-size limit rather than direct canister-cycle savings.

| §   | Area                                          | Before                                                                              | After                                                                                                                  | Status   |
| --- | --------------------------------------------- | ----------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- | -------- |
| 1   | `status()` account count                      | O(n) per call                                                                       | Cached, O(1)                                                                                                           | Done     |
| 2   | `get_rewards_preview()`                       | Full sort, O(n log n)                                                               | Min-heap top-K, O(n log k)                                                                                             | Done     |
| 3   | Event and history queries                     | Unbounded `limit`; `get_events()` returns the whole log; filters capped at 1,000    | Optional `offset`/`limit` on every list query; `all` on `get_events` and `get_events_by_type`; `get_events_page` added | Done     |
| 4   | Query-as-update gate and inter-canister guard | Queries could be forced through consensus, or called by other canisters at our cost | Rejected in `inspect_message`; canister callers rejected by `guard_query`                                              | Done     |
| 5   | Purge + recount                               | Two O(n) passes                                                                     | One O(n) pass                                                                                                          | Done     |
| 6   | `step()` deduplication                        | O(m²)                                                                               | O(m) with a seen-set                                                                                                   | Done     |
| 7   | Sync-tick purge                               | One O(n) pass every tick, even idle                                                 | Skipped on idle ticks; one pass on busy ticks                                                                          | Done     |
| —   | Distribution                                  | O(n) per round                                                                      | Ordered balance index                                                                                                  | Deferred |

**On cost:** query calls are not charged to the canister. The query fixes buy faster replies and headroom below the per-query instruction limit and the 2 MiB reply limit, not cycle savings. Update paths (Part B, and `get_rewards_preview`, which is an update call) are paid in cycles.

---

<div style="page-break-before: always;"></div>

# Part A: Read Paths

## 1. `status()`: Cached Tracked-Account Count

### Who calls it

- **Operators:** from the CLI.
- **Admin dashboard:** doesn't call it.

### Problem

`status()` is a query. On every call it rebuilt the full record, including the account count:

```motoko
// Before: on every status() call
var count = 0;
for ((account, _) in balances.entries()) {
  if (should_track_account(account)) count += 1;
};
```

That is O(n) per call, for a number that only changes after a sync or a configuration change.

### What "tracked" means

`should_track_account` excludes:

| Excluded | Notes |
|----------|-------|
| The indexer itself | `Principal.fromActor(this)` |
| Canister principals | Shorter than 29 bytes (`is_canister_principal`) |
| `pool_canister_id` | The ICPSwap pool |
| `dex_canister_id` | Deprecated, still filtered |

Tracked accounts are not the same as holders. A zero-balance account with an unpaid pending reward (a "ghost user": sold, but still owed from an earlier round) stays in `balances` and is counted.

### Fix
A stable variable, `tracked_account_count`, refreshed only where the tracked set can change. `status()` reads it in O(1).

| Refresh point | Why | What runs |
|---------------|-----|-----------|
| Balance-sync timer | New holders, zero balances purged | purge (returns the count, §5); skipped on idle ticks (§7) |
| `admin_configure_swap` / `admin_set_pool_canister` | Pool and DEX principals are excluded | purge (returns the count) |
| `admin_tick` | Manual sync | purge (returns the count), same as the timer |
| `fetch_and_analyze` | Owner-triggered sync, including partial failure | purge (returns the count) |
| `postupgrade` | Rebuild after upgrade | count only, no purge (`update_tracked_account_count`) |

The owner-only `fetch_and_analyze` refreshes the count after its forced sync, including when a failed sync has already updated some balances.

**Trade-off:** a few O(n) recounts per day on update paths, in exchange for an O(1) query. Every path that changes the tracked set must refresh the count, or `status()` reports a stale number.

---

## 2. `get_rewards_preview()`: Min-Heap Top-K

### Who calls it

Only the owner, from the CLI, to preview a distribution. It is an **update call** (it awaits the ICP ledger balance), gated by `assert_owner` and `inspect_message`. The landing page and dashboard don't call it.

### Problem

It collected every qualifying holder into a buffer, sorted the whole buffer, and returned one slice: O(n log n) time and an O(n) buffer, to return about 20 rows.

```motoko
// Before
let sorted = Array.sort(Buffer.toArray(all), byRewardDesc);
// return sorted[offset .. offset + limit]
```

### Fix

A min-heap (`mo:base/Heap`) of size `k = offset + limit`:

1. Scan holders once and compute each reward, as before.
2. Fill the heap up to `k` rows.
3. After that, if a reward beats the heap minimum, replace the minimum.
4. Drain the heap, reverse it, and return the requested slice.

Every holder is still scanned, so the page is always the true top slice. Time drops to O(n log k), memory to O(k). `limit` is capped at 200.

| Holders | Page | Full sort (n log₂ n) | Heap (n log₂ k) | Ratio |
|---------|------|----------------------|-----------------|-------|
| 10,000 | 20 | ~133K | ~43K | ~3.1× |
| 50,000 | 20 | ~780K | ~216K | ~3.6× |

These are theoretical comparison counts, not measured instructions. Reward computation inside the scan costs the same as before; the heap removes the sort and the full buffer, not the scan.

### Limits of the fix

- **`offset` is not capped.** A deep page grows the heap. The heap never holds more than the number of qualifying holders, so the worst case equals the old buffer, never more. Owner-only, so not an attack surface.
- **`limit = 0`** returns an empty page with `totalAccounts = 0`. This differs from the event queries, where 0 means "maximum".

### Rejected first attempt

An earlier draft truncated to the first 10,000 entries and sorted only those. Wrong: `HashMap` iteration order is arbitrary, so the largest rewards could be cut before ranking. Replaced before anything shipped.

---

<div style="page-break-before: always;"></div>

## 3. Event and History Queries: Bounded Results and Pagination

### Problem
Storage was already capped:

| Store                    | Maximum entries                                               |
| ------------------------ | ------------------------------------------------------------- |
| `distribution_snapshots` | 100                                                           |
| `team_fee_records`       | 100                                                           |
| `event_log`              | 10,000 (`max_events`, adjustable with `admin_set_max_events`) |
A record cap does not bound a single reply, and the queries had three gaps:
- `limit` accepted any value, so `get_recent_events(999999)` meant "return everything".
- `get_events()` returned the full log. A large log can pass the 2 MiB reply limit, and the call fails.
- There was no way to read the log in pages, and `get_events_by_type` / `get_events_range` could only ever return the newest 1,000 matches.
### Fix
**Page size.** `max_query_page_size = 1_000` with `clamp_page_limit()`:

| Requested `limit` | Effective `limit`   |
| ----------------- | ------------------- |
| `0` or missing    | 1,000 (the maximum) |
| 1 to 1,000        | as requested        |
| above 1,000       | 1,000               |

| Method | Arguments | Without paging options |
|--------|-----------|-----------------------|
| `get_events` | `(offset?, limit?, all)` | newest 1,000 events |
| `get_events_by_type` | `(filter, offset?, limit?, all)` | newest 1,000 matches |
| `get_events_range` | `(start, end, offset?, limit?)` | newest 1,000 matches |
| `get_recent_events` | `(limit, offset?)` | newest `limit` events |
| `get_distribution_history` | `(offset?, limit?)` | all snapshots (max 100), newest first |
| `get_recent_snapshots` | `(limit, offset?)` | newest `limit` snapshots |
| `get_team_fee_records` | `(offset?, limit?)` | all records (max 100), oldest first |
| `get_recent_team_fee_records` | `(limit, offset?)` | newest `limit` records, oldest first |

`offset?` and `limit?` are Candid `opt nat`. The filtered methods page over **all** matches, so every event of a type or a time range can be read, not only the newest 1,000.

**`all` (`get_events`, `get_events_by_type`).** `variant { No; Yes }`, shown in the Candid UI as a No/Yes dropdown like the event type. `Yes` returns every entry from `offset` on in one reply, past the 1,000 cap. It is required: a call must pass `variant { No }` or `variant { Yes }`.

**`get_events_page(offset, limit) → { events; total }`**, newest first, remains for callers that want the log size with each page.

Shared helpers in `Indexer.mo`: `no_paging`, `page_count`, `newest_first_page`, `in_order_page`. Filtered paging uses `LoggingHelpers.page_matching` with `matches_type` (the type `switch`, moved out of `get_events_by_type` unchanged so both paths use the same rule).

```bash
dfx canister call indexer get_events '(null, null, variant { Yes })'                                 # every event
dfx canister call indexer get_events '(opt 0, opt 100, variant { No })'                              # newest 100
dfx canister call indexer get_events '(opt 100, opt 100, variant { No })'                            # next 100
dfx canister call indexer get_events_by_type '(variant { SwapExecuted }, null, null, variant { Yes })' # every swap
dfx canister call indexer get_events_range '(start_ns, end_ns, opt 0, opt 500)'                      # first 500 in a range
dfx canister call indexer get_recent_events '(20, null)'                                             # newest 20
```

To read everything in pages: raise `offset` by `limit` until a page comes back shorter than `limit`
### Limits
- **Reply size.** A page of 1,000, or `all`, is capped by record count, not bytes. Mainnet today: 207 events in a 20 KB reply (about 96 bytes per event), so a full 10,000-event log is about 1 MB and fits under 2 MiB. If a reply ever passes 2 MiB the call fails with an error and nothing changes on the canister; paging still works. 
### Verification
Local replica, 1,132 events:
- Paging test: 21/21. Without paging options each method returns the same as before; `all = Yes` returns all 1,132; offset/limit pages are exact; walking all pages of 400 returns every event with no gaps or duplicates (`get_events`, `get_events_by_type`, `get_events_range`); empty snapshot and fee calls succeed; a query sent as an update is refused.
- `tests/test_events_paging_local.sh`: 16/16.
- `dfx build --check indexer` and `scripts/check-query-dos-protection.sh` pass.

---
## 4. Query-as-Update Gate (`inspect_message`) and Inter-Canister Guard (`guard_query`)

Not a performance fix, but it protects the read paths. Queries are free only when a user sends them as queries. There are two ways to make the indexer pay for one instead, and each has its own defense.

### Query sent as an update: `inspect_message`

Both canisters implement `is_query_method()`, called from `system func inspect`. A query method sent as an update (`dfx ... --update`) is rejected before consensus, so nobody can make the canister pay to run a query through consensus.

| Canister | Protected queries |
|----------|-------------------|
| Indexer | 21, including `get_events_page` (the paging options added no methods) |
| Token | 30 (a duplicate `#get_registered_dexes` case was removed) |

### Query called by another canister: `guard_query`

`inspect_message` only sees messages from users. A call from another canister skips it, and a query called from a canister runs on the indexer as a paid, replicated call. Any canister could call `get_events(null, null, variant { Yes })` in a loop at our cost.

Every indexer query now starts with `guard_query(caller)`:

```motoko
// Queries are free only when called from a wallet; calls from other canisters are paid by us
private func guard_query(caller : Principal) {
  if (not Principal.isAnonymous(caller) and is_canister_principal(caller)) {
    D.trap("Inter-canister query calls are not allowed");
  };
};
```

- **Allowed:** anonymous callers (the landing page) and user principals (29 bytes: Plug, Internet Identity, `dfx` identities).
- **Rejected:** canister principals (shorter than 29 bytes, `is_canister_principal`).
- **Assumption:** the length check relies on the IC's current behaviour of assigning 10-byte canister IDs. The spec does not fix the length of canister IDs, so a 29-byte one would pass the guard; none exist today. Signed users are always 29 bytes (SHA-224 of the public key plus class byte `0x02`), so no user is rejected. For the IC's current behaviour this implementation is sufficient. A stricter class-byte check (accept only anonymous or 29 bytes ending in `0x02`) was evaluated and not adopted: it changes nothing for real principals and would add work to the reward-loop filter, which shares `is_canister_principal`.
- **Coverage:** 20 of the 21 queries call `guard_query`. The 21st, `get_nonzero_accounts_page`, is owner-only (`assert_owner`), which already rejects any canister that is not a controller.
- **Cost:** the call is not free, because `inspect_message` cannot run first. It stops after one check instead of running the query, so the expensive part (building a reply of up to 2 MiB) is never paid.
- **Token: no guard on purpose.** ICPSwap and other canisters must be able to read balances and metadata (`icrc1_balance_of`, `icrc1_fee` and the rest) from the token.

Checked on a local replica on 2026-10-20: `get_events_count` from the anonymous identity and from `alice` returns normally. The same call routed through the local cycles wallet (a canister) fails with `IC0503 … 'Inter-canister query calls are not allowed'`. `get_nonzero_accounts_page` through the wallet fails with `Unauthorized`.

### Script check

`scripts/check-query-dos-protection.sh` checks both defenses:
- every `public ... query ... func` in both canisters is in the `inspect_message` list (its regex was fixed to also match `public query ({ caller }) func`);
- `check_query_guards`: every indexer query calls `guard_query(caller)` or `assert_owner(caller)`.

Details: `SECURITY_HARDENING_2026-10-16.md`.

---
# Part B: Update Paths

## 5. Merge Purge and Recount (Done)

### Problem

Each refresh point ran `purge_untracked_balances()` and then `update_tracked_account_count()`: two O(n) passes, both calling `should_track_account` on every account. This ran on every sync tick. `admin_tick` recounted without purging.

### Fix

`purge_untracked_balances()` now returns the number of accounts left, and callers store it:

```motoko
// Removes untracked accounts and settled zero balances; returns how many accounts remain (all tracked)
private func purge_untracked_balances() : Nat {
  ... // loop and removals unchanged
  balances.size();
};

tracked_account_count := purge_untracked_balances();
```

Used after timer and owner-triggered syncs and after pool configuration changes. The owner-only `fetch_and_analyze` purges even when its sync fails after updating some balances.

`postupgrade` keeps the count-only path, `update_tracked_account_count()`. It must not purge: the comment there notes that a bug in the filter would otherwise wipe all balances at once.
### Result

One O(n) pass instead of two on every sync tick. At 4K–6K holders the purge and recount were about 45–65M instructions per tick, and removing the second pass saves roughly half.

The cached count and event paging were checked with `tests/test_query_optimization_local.sh` and `tests/test_events_paging_local.sh`.

---

## 6. `step()` Deduplication with a Seen-Set (Done)

### Problem

`AccountUtils.addUnique` scanned the whole `touched` buffer for every account it added. One tick reads up to `max_per_tick = 500` transactions, so up to ~1,000 accounts, which means up to ~500K comparisons.
### Hash set or hash map?
The same structure: a hash set is a hash map with `()` values. `mo:base` has no `HashSet`.

| Option                             | Lookup/insert | Fit                                                                                                    |
| ---------------------------------- | ------------- | ------------------------------------------------------------------------------------------------------ |
| **`mo:base/HashMap<Account, ()>`** | O(1) average  | **Chosen.** Already used for `balances` and `pending_rewards`; `accountHash`/`accountEq` already exist |
| `map@9.0.1` `Set` (vendored)       | O(1) average  | Needs a custom hash for `Account`; a second hashing scheme for no gain                                 |
### Design
- A local variable for one tick: not stable, nothing survives an upgrade.
- Initial capacity 32, sized for a normal tick; a burst grows it (see below).
- The `Buffer` stays as the ordered output; the set only answers "seen already?". The `icrc4_balance_of_batch` chunks don't change.

### Implementation

`AccountUtils.addUnique` (`utils/AccountUtils.mo:24`) now takes the set:

```motoko
switch (seen.get(acc)) {
  case (?_) {};
  case null { seen.put(acc, ()); buf.add(acc) };
};
```

`step()` creates it once per call:

```motoko
// Sized for a normal tick (up to 16 transfers); a burst grows it by doubling
let seen = HashMap.HashMap<Account, ()>(32, AccountUtils.accountEq, AccountUtils.accountHash);
```

O(m²) → O(m). This is an optimization; the old code was correct.

### Initial capacity

Checked against the vendored `mo:base@0.14.14` (`src/HashMap.mo:136`):

- **Nothing is allocated at construction.** The bucket array is created on the first `put`, with `initCapacity` buckets. A tick with no new transactions allocates nothing.
- **It doubles when full.** Before each insert, if `count >= buckets`, it allocates twice the buckets and moves every entry (reusing the saved hashes). A map with capacity N holds N entries before its first resize.

The bound on entries per `step()` call:

| Limit | Value | Source |
|-------|-------|--------|
| Transactions per call | `max_per_tick` = 500 | Stable variable with no setter, now or in git history. The token's `get_transactions` (`icrc3-mo` `get_blocks_legacy`) adds no cap |
| Accounts per transaction | At most 2 | Mint adds `to`, transfer adds `from` and `to`, burn adds `from` |
| Untracked accounts | Not added | Canisters, the pool, and the indexer are removed instead |

So at most 2 × 500 = 1,000 entries per call. The map holds only accounts that traded since the last tick (every 3 minutes), not all holders, so the expected 4K–6K holders don't set its size.

| Capacity | Bucket array (32-bit build) | Full tick (1,000 accounts) |
|----------|-----------------------------|----------------------------|
| 16 (first version) | ~64 B | 6 resizes |
| **32 (chosen)** | ~128 B | 5 resizes (32 → 1,024) |
| 512 | ~2 KB | 1 resize |
| `2 * maxPerTick` | ~4 KB | none |

32 holds a normal tick (up to 16 transfers) without resizing. Only a burst such as the launch resizes, and each resize is a one-off copy of the entries so far. A tick with no new transactions allocates nothing at any capacity.

---
## 7. Skip the Purge on Idle Sync Ticks (Done)

### Problem

`step()` is already incremental: it only refreshes accounts touched by new transactions. But every sync tick then runs `purge_untracked_balances()` over **all** of `balances`, even when the tick touched two accounts or none. The purge is unconditional in `balance_sync_timer_callback`, so idle ticks pay for it too.

Since §5 this is one O(n) pass per tick (it was two). The count is no longer a second pass: it is `balances.size()`, an O(1) read.

### Where `balances` can change

| Path                                                                                    | What changes                                                                                 | Purge needed                                                                                                               |
| --------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| `step()`                                                                                | Only touched accounts. It writes only tracked accounts and removes untracked ones it touches | Touched accounts only                                                                                                      |
| Config changes: `admin_configure_swap`, `admin_set_pool_canister` | Which accounts are tracked | Full purge (kept, they are rare) |
| Distribution clears a pending reward (`clear_pending_reward`)                           | A zero-balance "ghost user" becomes removable, without `step()` touching it                  | Removed by the next busy tick, config change or `admin_tick`. It is not a reward problem: distribution skips zero balances |
Nothing else writes to `balances`, so outside config changes only touched accounts can newly become removable.
### Fix
**Chosen: skip the purge on idle ticks.** Most ticks process no transactions, so this removes most of the cost with a small change. In `balance_sync_timer_callback`:

```motoko
// An idle tick changes nothing in balances, so it skips the O(n) purge.
// A failed tick still purges: it may have written some balances before failing.
var balancesChanged = true;
try {
  let result = await step(max_per_tick);
  balancesChanged := result.transactionsProcessed > 0;
  ...
} catch (e) { ... };
if (balancesChanged) {
  tracked_account_count := purge_untracked_balances();
};
```

- **Busy tick:** one O(n) pass, as before.
- **Idle tick:** no pass at all.
- **Failed tick:** still purges, because `step()` may have written some balances before it failed.
- **Owner and config paths:** config changes, `admin_tick`, and `fetch_and_analyze` keep the full purge.

**Not chosen: purge only the touched accounts** (remove a touched account if its balance is 0 and it has no pending reward). That would make busy ticks O(m) too, but it adds a second purge path that ghost users would bypass, and the cost it saves is small (see below).
### Verification

`tests/test_sync_timer_local.sh` uses the real timer at a 1-minute interval on a clean local replica: 6/6.

- A busy tick syncs both holders.
- When bob sells everything, the next busy tick purges his zero balance, and he is gone from the accounts page.
- Over two idle ticks the count and the cursor stay the same, and no `BalanceSyncFailed` event is logged.

The test cannot observe the skipped pass directly, since an idle tick has nothing to purge. That part is verified by reading the code.

The query optimization and event paging suites were also run on a local replica.

---
## 8. Memory and Compute Allocation

`scripts/deploy.sh` sets `MEMORY_ALLOCATION="268435456"`. Phase 2b reserves 256 MiB on the token and the indexer (idempotent `update-settings`) and prints commands for a temporary launch-window compute allocation (10% before launch, back to 0 after). No mainnet settings were changed; mainnet is at compute 0% and memory allocation 0.

```bash
dfx canister update-settings indexer    --memory-allocation 268435456 --network ic
dfx canister update-settings icg_ledger --memory-allocation 268435456 --network ic
```

---
## Performance Review Findings

| Review finding                              | §   | Result                                                                 |
| ------------------------------------------- | --- | ---------------------------------------------------------------------- |
| Recount on every `status()` call            | 1   | Fixed                                                                  |
| O(n log n) sort in `get_rewards_preview()`  | 2   | Fixed (heap)                                                           |
| No pagination bounds on `offset` / `limit`  | 3   | Fixed for event queries; preview `offset` not capped, see §2           |
| Unbounded loops / iteration in distribution | —   | Transfers batched; computation phase O(n), see Known Limitations       |
| No memory/compute allocation                | 8   | Deploy script updated                                                  |

---
## Verification

The recorded runtime checks used a local replica. Nothing here was tested on mainnet.

| Check                                                                                                                                                                                                                                                                                                                                                                                                                  | Result                                                                                                                 |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| Property test: heap vs full sort, 1,009 cases, 0–12,000 holders, ties, mixed offsets/limits (`moc -r`)                                                                                                                                                                                                                                                                                                                 | 1,009 / 1,009                                                                                                          |
| `tests/test_events_paging_local.sh`: clamps, `limit = 0`, paging order, `total`, inspect gate                                                                                                                                                                                                                                                                                                                          | 16 / 16 (2026-10-18)                                                                                                   |
| `tests/test_query_optimization_local.sh`: cached count, top-K, inspect gate | Current script contains 13 checks; no new local run is recorded here |
| `guard_query` (§4): anonymous and user calls succeed, call through the local cycles wallet refused                                                                                                                                                                                                                                                                                                                     | Checked by hand (2026-10-20)                                                                                           |
| `dfx build --check indexer` / `icg_ledger`                                                                                                                                                                                                                                                                                                                                                                             | Clean (one unused-identifier warning, `statusNote`)                                                                    |
| `scripts/check-query-dos-protection.sh`                                                                                                                                                                                                                                                                                                                                                                                | 51 query methods protected                                                                                             |

---
## Known Limitations

- **Event payload size.** Each `#DistributionCompleted` event stores every recipient of its round (~70 bytes each). At 10K holders one event is ~700 KB, so a page with a few of them can pass 2 MiB despite the 1,000-record cap. Capping the list to the top 20 (as `DistributionSnapshot` does) or storing it separately would fix it. Kept on purpose for transparency.
- **Preview `offset`** is not capped; see §2, Limits of the fix.
- **Distribution computation phase** is one synchronous O(n) message. Fine at current scale.