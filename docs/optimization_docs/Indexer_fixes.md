**Author:** Youssef (Software Engineer)

##  Section 1: Critical Security & Fund Loss Vulnerabilities
*This section covers severe vulnerabilities that would have directly resulted in irrecoverable loss of funds, permanent network paralysis, or unauthorized exploitation.*

### 1. ICRC-4 Batch Limit Protection (Infinite Loop & Paralysis Prevention)
- **The Problem:** A critical configuration mismatch existed between the Indexer's `max_per_tick` (set to 500 transactions) and the Token canister's strict ICRC-4 limit (`icrc4_maximum_query_batch_size` = 200 balances). Since a transfer involves two unique accounts, 500 transactions could require up to 1,000 unique balances in the worst-case scenario. The `step()` function was irresponsibly sending all accumulated balances to the standard's function in a single raw array.
- **The Impact (Infinite Loop):** If the required balances exceeded the 200 limit by even a single account (e.g., more than 100 unique P2P transfers in a round), the Token canister would immediately `revert` the call. This trapped the Indexer in a permanent infinite loop, continuously retrying and failing the exact same batch. Unsynced transactions would pile up indefinitely, completely paralyzing the entire platform. The system could not self-recover without a hard code fix and canister upgrade.
- **The Fix:** I completely rewrote the querying architecture in `step()` to chunk the accumulated balances into safe, paginated arrays of exactly 200. This isolates the Indexer's processing power from the Token canister's strict limits, guaranteeing the sync loop will never revert regardless of extreme transaction volumes.

### 2. Slippage & Sandwich Protection (Two Bugs Fixed)
- **Slippage Bug 1 (Swap Guard):** If the pool quote returned `null`, the code fell back to a `0` minimum output limit, executing the trade with zero protection. We now abort the swap early to prevent sandwich attacks.
- **Slippage Bug 2 (Withdrawal Trap):** The withdrawal step was using the estimated pre-swap `quoteAmount` instead of the actual received amount. If price shifted slightly, the withdrawal failed with `InsufficientFunds`. We now use the exact amount returned by the swap (`txIdOrAmount`).

### 3. Zero-Balance Memory Leak (State Bloat)
- **The Issue:** When a user sells all their tokens (balance drops to 0), the system correctly ignores them for rewards, but completely fails to delete their account from the internal memory (`balances` map).
- **The Risk (Financial Leak & System Paralysis):** As users buy and sell, the memory silently bloats with "dead" accounts:
  - **At 5,000 - 30,000 dead accounts:** The system suffers a severe financial leak, burning millions of unnecessary Cycles (gas) just to loop over empty accounts, causing noticeable UI timeouts and lag for the admin dashboard.
  - **At 50,000+ dead accounts (Breaking Point):** The overhead of skipping them *(at roughly ~10,000 Wasm instructions per account evaluation)* and the resulting Garbage Collection pressure will completely exhaust the `40 Billion` WebAssembly Update Instruction Limit. Once this happens, the `distribute_rewards_impl` function will trap every single time it runs, permanently paralyzing the platform's ability to pay out rewards.
- **The Fix:** Implement strict garbage collection in the sync loop to explicitly call `balances.remove(account)` the moment a balance hits zero, keeping the memory lean and infinitely scalable.

### 4. Trap Prevention & Auto-Pause in Background Sync
- **The Issue:** The background sync timer is unprotected against WebAssembly "Traps" (crashes triggered if the external Token Canister delays its response or fails). A trap forces the timer to instantly abort without logging an error. More dangerously, if the sync process goes down but the distribution timer keeps running, the system will distribute rewards based on outdated balances.
- **The Impact (Financial Discrepancy):** Distributing out-of-sync rewards causes a massive financial disaster: buyers get nothing, and sellers steal rewards they no longer own.
- **The Fix (The "Diamond Hands" Auto-Pause Policy):** Wrap the `step()` sync logic in a standard `try/catch` block to handle external timeouts and push errors to the event logs. Crucially, implement an **Auto-Pause Mechanism**: if the sync fails 3 consecutive times, automatically halt the Distribution Timer to protect the platform's financial integrity. 
  - *Business Policy:* During this downtime, the Token Canister continues to operate and collect taxes, causing the Reward Pool to grow significantly. Once the sync recovers and the Distribution Timer un-pauses, the entire swollen pool is distributed at once. This natively enforces a "Diamond Hands" protocol: short-term speculators who trade during the downtime lose their snapshot, while long-term holders receive a massive, multiplied reward upon recovery.

### 5. `fetch_and_analyze` Architectural Overhaul (A Minefield of Traps)
- **The Issue:** The `fetch_and_analyze` function is a ticking time bomb. It attempts to process the entire token history and filter unique accounts in a single blocking execution, forcing the system to walk through a minefield of distinct crashes: 
  1) **Mine 1 (2MB Inter-canister Limit Trap):** It attempts to fetch the entire ledger history in a single request. If the Token canister does not manually truncate the response, the massive payload will exceed the strict 2MB message limit, causing the IC replica to instantly Trap the execution.
  2) **Mine 2 (Wasm Instruction Limit Trap):** If it survives Mine 1, it enters a nested loop (`AccountUtils.addUnique`) to filter accounts. *Due to its $O(N^2)$ algorithm, processing just 2,000 transactions requires ~2,000,000 memory iterations (2000 * 1999 / 2). At roughly 1,000 instructions per array comparison, this instantly burns 2 Billion Wasm instructions*, rapidly exhausting CPU cycles and Trapping the execution.
  3) **Mine 3 (ICRC-4 Batch Limit Trap):** If it somehow survives Mine 2, it sends the full, unpaginated array of accounts to `icrc4_balance_of_batch`. If there are more than 200 accounts, the Token canister will instantly `revert` the call, causing a final Trap.
  4) **Memory Reallocation Drain:** The developer commented that the buffer initializes with a "larger capacity", but inexplicably hardcoded it to only `16` slots. As thousands of accounts are added, the array is forced to dynamically resize and copy itself dozens of times, wasting massive amounts of CPU and memory.
- **The Risk (Breaking Point = 201 Users):** In a production environment, this function will completely stop working the moment the platform reaches just **201 unique users**, because it blindly violates the strict 200-account ICRC-4 batch limit (Mine 3). Furthermore, even if that limit was magically bypassed, the function would exhaust WebAssembly instruction limits (Mine 2) and trap at around **3,000 to 5,000 users** *(the exact point where the $O(N^2)$ iterations exceed the 5-40 Billion instruction ceiling)*.
- **The Fix:** The entire function must be rewritten from scratch to implement strict pagination for fetching transactions (e.g., 500 per chunk), utilize a `Trie` or `HashMap` for O(1) deduplication, and correctly chunk the balance queries into arrays of maximum 200 accounts (batch limit).

### 6. Double Vulnerability in `ICP → ICG` Swap Direction (Stranded Funds & Missing Withdraw)

#### System Context: Why There Are Two Swap Directions

The Indexer operates two distinct swap flows, each serving a different purpose:

```
ICG Tax accumulates in Indexer
         ↓
┌─────────────────────┐
│     ICG → ICP       │  ← Automatic (every 3 minutes)
│  (Auto Swap Timer)  │    Converts tax to ICP for distribution to holders
└─────────────────────┘
         ↓
┌─────────────────────┐
│     ICP → ICG       │  ← Manual (Admin-only)
│   (Manual Swap)     │    Buy ICG (Buyback) to support price, can be burned later
└─────────────────────┘
```

#### The Double Bug

In the manual `ICP → ICG` direction, the canister uses `depositFromAndSwap` — a single "smart" call that internally pulls ICP from the canister and executes the Swap.

However, two critical bugs were discovered in this single function:

1. **Bug A (Missing Rollback on Failure):**
   If the Swap fails (e.g., due to price slippage), the Pool keeps the ICP in the caller's internal balance and does **not** auto-revert. The `#err` case in the code simply logged the error without calling `execute_swap_rollback`.
   * **Impact:** Every failed swap permanently stranded ICP inside the ICPSwap Pool.

2. **Bug B (Missing Withdraw on Success):**
   If the Swap *succeeds*, the `depositFromAndSwap` function deposits the purchased ICG into the Pool's internal balance. However, the developer forgot to call `poolSvc.withdraw(...)` in the `#ok` case to actually pull the ICG back to the Indexer's wallet.
   * **Impact:** Even when the Buyback succeeded, the purchased ICG remained forever stranded in the ICPSwap Pool instead of reaching the canister's treasury. This completely nullified the "Indirect Burn" effect of the Buyback.

#### The Fix

We implemented a complete structural overhaul of the `ICP → ICG` block:
1. **Added Rollback:** Inserted `await execute_swap_rollback(...)` in the initial `swapResult` `#err` block.
2. **Added Withdraw & Nested Switch:** Added a `poolSvc.withdraw` call upon successful swap, followed by a nested `switch(withdrawResult)` to verify success.
3. **Double Safety:** If the `withdraw` itself fails after a successful swap, we call `execute_swap_rollback` a second time specifically for the purchased ICG to rescue it.

### 7. Unrestricted Access to `check_and_topup_cycles` (Access Control Vulnerability)

#### How the Cycle Top-Up System Works

The Indexer maintains its own operational health by automatically converting ICP from its treasury into Cycles (the IC's gas) when needed. The function `check_and_topup_cycles` is the entry point for this operation — it checks the current Cycle balance and, if it is below a minimum threshold, spends real ICP to purchase more Cycles.

#### The Bug

The function is declared as a fully public `shared` function with **no caller validation**:

```motoko
// Line 1658 — open to the entire internet
public shared func check_and_topup_cycles() : async Result.Result<...> {
  // No assert_owner(caller) here!
```

Any person or bot on the ICP network can call this function at will, as many times as they want, at zero cost to themselves.

#### Why It Is Not Catastrophically Dangerous

The function contains an internal threshold guard (line 1688). If the Cycle balance is already above the minimum, the function exits immediately without spending any ICP. This means:

- The first unauthorized call (if Cycles are low) **will** spend ICP.
- All subsequent calls while Cycles remain above the threshold will simply return `no top-up needed` instantly.

So a mass spam attack of 1,000 calls cannot drain the treasury in a single burst — only the first call in a low-cycle window would succeed.

#### Why It Still Must Be Fixed

> [!WARNING]
> While a single unauthorized top-up does not bankrupt the canister, the attack surface is real. A determined adversary can monitor the Cycle balance, and every time it dips below the threshold, trigger an immediate unauthorized top-up. This forces the canister to spend ICP on Cycles **at the attacker's chosen moment**, bypassing any admin scheduling or ICP price strategy. Over time, this represents unauthorized control over the canister's financial operations.

Furthermore, exposing any state-changing financial function to the public internet is a severe violation of the **Principle of Least Privilege** and will raise immediate red flags in any third-party security audit.

#### The Fix

Two minimal changes — add the `caller` parameter to the function signature, then assert ownership on the first line:

```motoko
// BEFORE
public shared func check_and_topup_cycles() : async Result.Result<...> {

// AFTER
public shared ({ caller }) func check_and_topup_cycles() : async Result.Result<...> {

    // [SECURITY FIX]: Restrict access to the canister owner only.
    // This prevents unauthorized callers from triggering cycle top-ups,
    // protecting the canister's ICP treasury and preventing Wasm execution spam.
    assert_owner(caller);
```

### 8. Double Vulnerability in Manual Swap — Missing Rollback & Missing Withdraw (`ICP → ICG`)

#### Context
The Indexer supports two swap directions. The **manual** direction (`ICP → ICG`) is an admin-only Buyback operation used to purchase ICG from the open market to support the token price.

#### Bug A: Missing Rollback on Swap Failure
- **The Issue:** When calling `depositFromAndSwap`, if the Swap failed (e.g., due to price slippage), the Pool retained the deposited ICP in the caller's internal balance and did **not** auto-revert. The `#err` case simply logged the error without calling `execute_swap_rollback`.
- **The Impact:** Every failed manual swap permanently stranded real ICP inside the ICPSwap Pool with no automated recovery. The admin had no way to retrieve these funds without manual intervention.
- **The Fix:** Added `await execute_swap_rollback(...)` inside the `#err` block of `swapResult` to automatically retrieve stranded ICP immediately upon any swap failure.

#### Bug B: Missing Withdraw on Swap Success
- **The Issue:** If the Swap *succeeds*, `depositFromAndSwap` deposited the purchased ICG into the Pool's internal balance. However, `poolSvc.withdraw(...)` was never called in the `#ok` case to pull the ICG back to the Indexer's wallet.
- **The Impact:** Every successful Buyback left the purchased ICG permanently stranded inside the ICPSwap Pool. The "Indirect Burn" mechanism of the Buyback was completely nullified — the canister spent ICP but never received the ICG it purchased.
- **The Fix:** Added `poolSvc.withdraw(...)` call upon successful swap, wrapped in a nested `switch(withdrawResult)`. If the withdraw itself fails after a successful swap, `execute_swap_rollback` is called a second time to rescue the purchased ICG.

### 9. Silent ICP Loss in `topup_canister_with_icp` (Missing Block Index Persistence)

#### The Bug
When converting ICP to Cycles, the function makes two sequential async calls:
- **Step 3:** Transfer ICP to the CMC (Cycles Minting Canister) → returns a `blockIndex`
- **Step 4:** Call `notify_top_up` with that `blockIndex` to finalize the conversion

If the canister **traps or the network fails** between Step 3 and Step 4, the `blockIndex` is lost from memory. The ICP has already left the treasury but the Cycles were never minted — **permanent, silent money loss with no recovery path.**

#### The Fix
Added two `stable var` fields to persist the recovery state atomically before the second await:
```motoko
stable var pending_topup_block_index : ?Nat = null;
stable var pending_topup_target : ?Principal = null;
```
- **On ICP transfer success:** Immediately write `blockIndex` and `targetCanister` to stable state.
- **On `notify_top_up` success:** Clear both fields — conversion complete.
- **On `notify_top_up` failure:** Leave fields intact. Admin can call `admin_retry_pending_topup()` to retry the notification using the saved block index, fully recovering the ICP.

### 10. Unrestricted Public Access to `get_can_cycles`

#### The Bug
The function `get_can_cycles` was declared as a fully public function with no access control:
```motoko
public func get_can_cycles(canister_id : Principal) : async Result.Result<Nat, Text> {
  return await get_canister_cycles(canister_id);
};
```
Any external caller could query the live Cycle balance of any canister on the network for free, leaking operational intelligence about the canister's health and treasury.

#### The Fix
Added `assert_owner(caller)` to the function signature to restrict access to the canister owner only, preventing public cycle balance probing and spam:
```motoko
// BEFORE
public func get_can_cycles(canister_id : Principal) : async Result.Result<Nat, Text> {

// AFTER
public shared ({ caller }) func get_can_cycles(canister_id : Principal) : async Result.Result<Nat, Text> {
    assert_owner(caller);
```

### 11. Stranded Funds Prevention in Automatic Swap (`swap_icg_for_icp_internal`)

- **The Issue:** The automatic tax conversion swap (ICG → ICP) was susceptible to a severe vulnerability where ICG tokens would be burned and ICP would be converted to cycles **even if the ICP withdrawal from the swap pool failed**. This resulted in "stranded funds" where user taxes were collected and burned, but the Indexer never actually received the corresponding ICP from the pool.
- **The Fix:** We restructured the asynchronous sequence to enforce strict dependency. The code for burning ICG and converting cycles has been explicitly moved **inside** the success block of the `withdrawResult`.

### 12. CPU Instruction Limit Trap (DoS) in Timer Loop (`get_distribution_timer_info`)
- **The Issue:** To calculate the next distribution countdown, the system used a sequential `while` loop that incremented the timestamp interval by interval until it caught up to the current time.
- **The Risk (Permanent Paralyzation):** If the canister was ever stopped for maintenance, or if distributions were paused for a long period, the gap between the last distribution and the current time would become massive. Upon resuming, the `while` loop would have to run hundreds of thousands of times. This would instantly exceed the strict WebAssembly CPU instruction limits, causing the function to Trap (crash). The timer would be permanently paralyzed, requiring a complete code rewrite to fix.
- **The Fix:** Replaced the dangerous `while` loop with an $O(1)$ mathematical calculation (`elapsed / interval`). This ensures the next distribution time is calculated instantly in a single instruction, regardless of how long the canister was paused, completely eliminating the DoS vulnerability.

---

##  Section 2: High Severity Architectural & Logic Bugs
*This section covers severe logical flaws that would have caused incorrect financial calculations, data loss during upgrades, or race conditions.*

### 13. Precision Reward Calculation (`calculate_estimated_rewards`)
- **The Problem:** The core reward estimation calculator contained a severe logical flaw where it mistakenly utilized the `taxCollectedUSD` variable directly instead of calculating the equivalent ICP value.
- **The Impact (Severe UX & Trust Disruption):** The frontend calculator would have displayed astronomically incorrect values to users, presenting dollar amounts as raw ICP tokens (e.g., showing a $100 expected return as 100 ICP). This would have severely misled investors, destroyed user trust, and completely broken the platform's economic transparency.
- **The Fix:** I rewrote the formula to correctly calculate `taxCollectedICP` based on the exchange rate, and strictly enforced `e8s` precision math (multiplying by 10^8) to guarantee accurate calculator readouts for the frontend UI.

### 14. Reward Distribution Fixes (`distribute_rewards_impl`)
I rewrote the core distribution engine to fix 4 major logic bugs:
- **Off-by-One Round Bug:** Fixed an issue where `distribution_round` was incremented *before* saving the snapshot. The logs and historical records now show the correct round number.
- **Partial Failures (False Success):** The system previously ignored individual transfer failures (e.g., if the Indexer ran out of funds) and falsely marked the entire batch as "Successful". Because the round was marked complete, the system never rolled over the unpaid debts to the next round. This caused the failed users to permanently lose their rightful rewards. We fixed this to accurately detect, isolate, and log "partial failures".
- **Admin Dashboard Metrics Corruption:** The issue where accounts with a zero-reward balance were skipped during processing, but the total loop counter wasn't decremented. 
- **The Impact:** The `batchTransferCount` became completely desynced from the actual processed array. The admin logs displayed mathematically impossible results (e.g., "50 transfers attempted: 30 Success, 0 Failed").
- **The Fix:** Refactored the logging metrics to strictly validate that `Success + Failed = Attempted` at the end of every batch.

#### Deep Dive: The `distribute_rewards_impl` Phase 1 Fixes
To fully document the architectural improvements made during Phase 1, here is an inside look at how the **"False Success"** vulnerability was patched directly in the `distribute_rewards_impl` engine.

> [!NOTE]
> **The Code "Screenshot": Loop Escape Fix**
```motoko
// OPTIMIZATION: Use cached balance instead of checking each batch
if (currentBalance < feePerTransfer) {
	log_event(
	  #DistributionFailed({ error = "Insufficient balance to continue" }),
	  ?("Batch " # Nat.toText(batchNumber) # ": Remaining balance too low"),
	  null
	);
	// [THE FIX]: Loop Escape Vulnerability (Permanent Loss)
	// Previously, the loop would just 'break' and ignore remaining users,
	// falsely logging 100% success for them. We now accurately count the ignored
	// users as 'Failed' so the Admin Dashboard shows a 'Partial Failure' alert.
        failed += (totalAccounts - offset);
        break BatchLoop;
      };
```

* **Why this fix is critical:** Without `failed += (totalAccounts - offset)`, if the Indexer ran out of funds, the remaining users were skipped without a trace. Now, the system explicitly calculates every single user left in the queue and flags them as a failure to the Admin. *(Note: Phase 2 will implement the Pending Rewards Ledger to ensure these failed users are fully repaid).*

### 15. Concurrency Race Condition in ICG Burn (`swap_icg_for_icp_internal`)
- **The Problem:** The canister fetched its live ICG balance *after* the swap completed and burned that entire amount. Any new taxes collected during the asynchronous swap pause were accidentally burned.
- **The Fix:** Refactored the burn phase to strictly use the pre-calculated, static `burnNetAmount` snapshot, protecting newly arrived tax tokens.

### 16. Swap Failure Rollback Integration
- **The Problem:** If intermediate swap steps failed (e.g., Step 3 Swap), the transferred ICG tokens remained trapped in the pool's subaccount.
- **The Fix:** Integrated `execute_swap_rollback` inside the `#err` block of Step 3 to automatically refund the indexer.

### 17. Timer Update Deferral (`last_swap_timestamp`)

#### How the Swap Scheduler Works

Every time the auto-swap function fires, its very first action is to check whether enough time has passed since the last **successful** run:

```motoko
// Line 1929 — the scheduler's "Gate"
if (last_swap_timestamp > 0 and (now - last_swap_timestamp) < intervalNanos) {
  return; // Not time yet — exit immediately
};
```

With `swap_interval_minutes = 3`, this gate enforces a **3-minute cooldown** between swap cycles. If the elapsed time is less than 3 minutes, the function refuses to execute and returns immediately — regardless of whether funds are stranded or an emergency is occurring.

#### The Bug: Premature Clock Stamp

The canister was updating `last_swap_timestamp` immediately after **Step 3 (Swap)** succeeded — before **Step 4 (Withdraw)** had even been attempted:

```
Step 3: Swap ✅  →  last_swap_timestamp = now  ← stamped here (BUG)
Step 4: Withdraw ❌ FAILED
   └─ ICP is now stranded inside the Pool
   └─ Canister goes to sleep for 3 minutes
```

#### The Impact: Self-Imposed Lockout

Because the timestamp was already stamped, the scheduler's gate now blocks **all** recovery attempts for the next 3 minutes:

- The canister believes it completed successfully and sleeps.
- The admin tries to force a recovery swap — **the gate rejects it** (`now - last_swap_timestamp < 3 min`).
- The ICP remains stranded in the Pool with no automatic or manual recovery possible until the cooldown expires.
- In the worst case, if the withdrawal consistently fails on each retry, the stranded ICP accumulates across multiple failed cycles.

#### The Fix

Moved `last_swap_timestamp := now` to the **final line of the successful withdrawal block** — the canister only stamps the clock after it has confirmed the ICP physically arrived in its own wallet:

```
Step 3: Swap ✅
Step 4: Withdraw ✅  →  last_swap_timestamp = now  ← stamped here (FIXED)
```

If the withdrawal fails, the timestamp is never updated. The scheduler's gate remains open, allowing the very next tick (or an immediate admin retry) to attempt recovery without any artificial delay.

### 18. Unfair Reward Loss on Failed Transfers (Missing Pending Rewards Ledger)
- **The Issue:** When a transfer fails during distribution (e.g., the Indexer temporarily runs out of ICP), the owed reward is not saved anywhere. In the next distribution round, the remaining ICP in the canister (which includes the unpaid amount) is redistributed proportionally to **all** users, not specifically back to the user who was owed it.
- **The Impact (Reward Theft by Dilution):** A user who was owed 100 ICP in Round 1 will only receive a fraction of it in Round 2, because their unpaid debt was silently diluted across the entire user base. Users who received their full rewards in Round 1 effectively receive a bonus funded by users who received nothing. This is a systematic, silent theft of rewards from the most vulnerable users (those who failed to receive payment) to the benefit of everyone else.
- **The Fix:** Implement a `pending_rewards` ledger (`HashMap<Account, Nat>`) to permanently track unpaid debts per user. When a transfer fails, the owed amount is written to this ledger instead of being lost. In the next distribution round, the engine first pays out all pending debts before calculating new proportional rewards, guaranteeing every user eventually receives exactly what they are owed.

### 19. Failsafe Recovery for Swap Rollbacks (`execute_swap_rollback`)

#### The Bug
We previously implemented `execute_swap_rollback()` to automatically rescue funds stranded in the DEX pool when a swap fails. However, if the rollback **transaction itself fails** (e.g., network error or pool rejection), the canister had no mechanism to remember the stranded funds — they would be silently lost forever.

#### The Fix
Added four `stable var` fields to persist the rollback state:
```motoko
stable var pending_rollback_pool   : ?Principal = null;
stable var pending_rollback_token  : ?Principal = null;
stable var pending_rollback_amount : ?Nat       = null;
stable var pending_rollback_fee    : ?Nat       = null;
```

- **On rollback failure:** Write the pool, token, amount, and fee to stable state before returning the error.
- **On rollback success:** Clear all fields.
- Added a new admin function `admin_retry_rollback()` so the admin can manually retry the rescue operation using the saved state.

### 20. Race Condition in `purge_untracked_balances` (Ghost User Data Loss)

#### The Bug
`purge_untracked_balances()` was called at the **beginning of `distribute_rewards_impl()`**. This created a race condition window:
1. The balance sync timer updates a user's balance (e.g., they just bought tokens).
2. `distribute_rewards_impl()` fires concurrently and calls `purge_untracked_balances()`.
3. The newly-updated account gets evicted before its reward is calculated.
4. The user loses their rightful reward for that round.

Additionally, zero-balance accounts that still had **pending rewards** were being incorrectly purged as "ghost users", wiping their owed ICP before it was ever paid.

#### The Fix
- **Moved** `purge_untracked_balances()` from `distribute_rewards_impl()` to the **end of `balance_sync_timer_callback()`**, so purging only happens after a clean, settled sync — never during distribution.
- **Added a pending rewards guard:** An account with `pending_rewards > 0` is never evicted, even if its token balance is zero.

### 21. Data Loss on Upgrade (`postupgrade` — Missing Pending Rewards Restoration)

#### The Bug
The `preupgrade` hook correctly backed up `pending_rewards` to a stable array snapshot. However, `postupgrade` **never rebuilt the `pending_rewards` HashMap from that snapshot**. On every single canister upgrade, all pending owed rewards were silently wiped from memory, permanently stealing ICP from users who had failed transfers in previous rounds.

Additionally, `postupgrade` called `purge_untracked_balances()` immediately after restoring balances, which is **unsafe**: any bug in `should_track_account()` at upgrade time would wipe all user balances with no rollback possible.

#### The Fix
- Added the missing `pending_rewards` HashMap restoration from its stable snapshot in `postupgrade`.
- **Removed** `purge_untracked_balances()` from `postupgrade`. Purging now runs safely inside the balance sync timer after each successful sync cycle.
- Fixed `Iter.size(Iter.fromArray(...))` → `.size()` in 3 places to eliminate unnecessary O(n) traversal when computing snapshot sizes.

### 22. Team Fee Distribution Math Fix in Automatic Swap
- **The Issue:** During the swap conversion process, the team fee was being transferred out of the pool successfully, but it was **not being deducted** from the final `icpForDistribution` tally. This meant the Indexer was trying to internally distribute more ICP than it actually retained, leading to severe accounting errors.
- **The Fix:** We updated the distribution calculation formula to correctly subtract the `actualTeamFee` before keeping the remainder for user distribution (`let icpForDistribution = icpReceived - actualTeamFee - icpForCycles`).

### 23. Concurrency Race Conditions in Cycle Top-ups (`token_cycle_check_callback`)
- **The Issue:** The background timer that monitors and tops up the canister's cycles (`token_cycle_check_callback`) was completely asynchronous and lacked any locking mechanism. If the network was slow or the timer ticked multiple times before the first top-up completed, multiple parallel instances of the function would execute simultaneously.
- **The Risk (Cycle Drain & Treasury Depletion):** Without a lock, overlapping executions would blindly read the same "low cycle balance" and trigger duplicate, redundant ICP purchases and cycle top-ups. This race condition could rapidly drain the Indexer's ICP treasury into cycles that weren't actually needed.
- **The Fix:** Implemented a `transient var token_topup_in_progress` Mutex lock. The function now instantly rejects any new ticks if a top-up is already actively running, completely eliminating the overlapping execution risk.

### 24. Cycle Minting Rejection due to Math Truncation (`calculate_icp_for_cycles`)
- **The Issue:** When calculating how much ICP is needed to buy a specific amount of cycles, the Motoko division operator (`/`) defaults to truncation (rounding down). 
- **The Risk (Failed Minting Requests):** Because the math rounded down, the Indexer would frequently send a microscopic fraction of an `e8s` *less* than what the Cycles Minting Canister (CMC) demanded. The CMC strictly rejects under-funded requests, causing legitimate cycle top-ups to fail repeatedly, putting the entire platform at risk of halting operations due to running out of gas.
- **The Fix:** Implemented a standard "Ceiling Division" formula `(numerator + denominator - 1) / denominator`. This forces the fraction to mathematically round up, ensuring the Indexer always sends the exact required ICP, completely eliminating CMC rejection errors.

---

##  Section 3: Medium Severity & Operational Fixes
*This section covers UX, logging, and administrative issues that hindered monitoring and analytics.*

### 25. Reward Blacklist Mechanism (Historical)
**Historical note:** This mechanism existed in an earlier revision. The current Indexer removed it and no longer exposes `admin_blacklist_add` or `admin_blacklist_remove`.

- **Feature:** The earlier revision used a Trie-backed state management system to exclude accounts from receiving rewards.
- **Optimization:** Ensured that duplicate blacklist additions fail gracefully without crashing the entire batch process.
- **Testing:** Wrote and executed a dedicated test script to verify the integrity of the reward exclusion logic before integration.

### 26. Logging Architecture Refactor (Resolving Silent Failures)
- **The Problem:** The background sync timer (`balance_sync_timer_callback`) and the manual admin trigger (`admin_tick`) were blindly executing the `step()` function and completely ignoring its return metrics. 
- **The Impact (Blind Administration & False Success):** Admins were being blinded by "false success messages" even when the sync process had completely failed. Because the system was operating in the dark, any failure to fetch transactions or update balances went completely unnoticed. Developers had no way to detect or trace the origin of a failure, making production debugging impossible.
- **The Fix:** I implemented the `step()` function to strictly return the true synchronization results (`{ accountsSynced, transactionsProcessed }`) instead of ignoring them. Now, both the automated timer and manual triggers consume these results, ensuring that any failure in fetching transactions or updating balances is immediately visible in the logs. This allows admins to detect sync issues directly and reliably monitor true system health.

### 27. Blind System Execution (Missing Event Logs)
- **The Issue:** The canister previously executed critical financial operations (like `distribute_rewards_impl`, `step()`, and token swaps) "blindly", using standard console print statements or dropping errors completely. 
- **The Impact:** If the Indexer trapped, failed to transfer ICP, or synced an incorrect amount of transactions, the Admin had zero visibility into the historical state of the canister. Troubleshooting a failed round required manually querying the external ICP ledger.
- **The Fix:** Implemented a persistent, on-chain **Structured Event Logging System** (`LoggingHelpers.mo`). 
  - Created a strict `EventType` enum (`#DistributionStarted`, `#BalanceSyncCompleted`, `#DistributionFailed`, etc.).
  - The system now natively stores an immutable history of the last `10,000` events directly in state (`event_log : [Event]`). 
  - The Admin Dashboard can now instantly pull precise analytics (e.g., how many users succeeded vs failed per specific round).

### 28. Gross vs. Net Reward Discrepancy & Broken Pagination
- **The Issue:** The `get_rewards_preview` API calculates "gross" rewards without deducting the network transfer fee (`10,000 e8s`). Additionally, it contains a hardcoded bug that returns empty data when `limit = 0`, completely breaking frontend pagination.
- **The Impact (Admin Dashboard Corruption):** If an admin attempts to preview a distribution batch, they will see highly inflated, mathematically impossible payout numbers. If they attempt to scroll or paginate through the users, the UI will freeze or show blank pages. This makes it impossible to safely verify who is getting paid what before executing the distribution.
- **The Fix:** Refactor the calculation to return "net" rewards (deducting fees and safely filtering out "dust" accounts whose rewards don't cover the fee), and fix the pagination return structure so the dashboard can render thousands of users seamlessly.

### 29. Inflated Distribution Estimate in Admin Logs (`icpForDistribution`)

#### How the Swap Proceeds Are Split

After a successful ICG → ICP swap, the received ICP is split between three parties before the remainder is distributed to holders:

```
icpReceived (Total)
    ├── Team Fee (0.5% of tax)    → transferred to team wallet
    ├── Cycles (0.25% of tax)     → converted to Cycles (in cycle mode)
    └── Users (remaining)         → stays in Indexer for distribution
```

#### The Bug

The variable `icpForDistribution` is calculated as follows (line 2335):

```motoko
let icpForCycles = (icpReceived * 25) / 475;
let icpForDistribution = icpReceived - icpForCycles; // ← BUG: missing teamICPShare
```

The team fee (`teamICPShare`) has already been physically transferred out of the canister by this point, but `icpForDistribution` does not subtract it. This causes the variable to overstate the amount available for users.

#### Impact: Misleading Admin Dashboard

> [!NOTE]
> This is a **logging and accounting bug**, not a financial theft bug. The actual distribution reads the canister's real ICP balance, so users receive the mathematically correct amount. However, the admin logs will display a number for "available for distribution" that is inflated by the full team fee amount — making it impossible for an admin to reliably audit or verify the distribution breakdown from the logs alone.

For example, if `icpReceived = 1,000,000 e8s`, `teamICPShare = 105,000 e8s`, and `icpForCycles = 52,000 e8s`:
- **What the log reports:** `948,000 e8s for distribution` *(incorrect — team fee not subtracted)*
- **What users actually receive:** `843,000 e8s` *(correct real balance)*

#### The Fix

Once the bracket restructuring (Bug #1) is complete and `actualTeamFee` is in scope, the fix is a single line change:

```motoko
// BEFORE
let icpForDistribution = icpReceived - icpForCycles;

// AFTER
// [LOGGING FIX]: Deduct actualTeamFee to prevent inflated distribution
// numbers from appearing on the admin dashboard.
let icpForDistribution = icpReceived - actualTeamFee - icpForCycles;
```

### 30. Cycle Accounting Desync & False Success Logs
- **The Issue:** When sending cycles to the target Token Canister, the Indexer assumed 100% success the moment it fired the message, logging a "Token topped up" event and adding the requested gross amount to the `total_token_cycles_sent` analytics dashboard.
- **The Risk (Blind Operations & Corrupted Analytics):** If the Token Canister rejected the cycles (e.g., due to reaching its capacity limit), it would "refund" them back to the Indexer. Because the Indexer ignored this refund, it generated false-positive success logs and permanently corrupted the admin dashboard metrics, showing millions of cycles "spent" that were actually refunded.
- **The Fix:** Integrated the `ExperimentalCycles.refunded()` check. The system now mathematically calculates the `actualSent` (Requested Amount - Refunded Amount). It only logs a success and updates the analytics if the target genuinely accepted the cycles, guaranteeing 100% accurate dashboard metrics.

### X. Persistent Deadlock in Automated Cycle Top-Up (`token_cycle_check_callback`)

``` bash
$ dfx canister call indexer get_token_cycle_status --network ic
(
  record {
    failures = 0 : nat;
    auto_topup_enabled = true;
    timer_running = true;
    token_canister_id = opt principal "5r7wr-syaaa-aaaae-agydq-cai";
    topup_amount = 50_000_000_000 : nat;
    min_threshold = 600_000_000_000 : nat;
    total_cycles_sent = 50_000_000_000 : nat;
    last_topup = 1_785_103_029_701_707_946 : int;
    topup_count = 1 : nat;
    last_check = 1_785_103_029_701_707_946 : int;
  },
)
```

- The logs proved the timer was actively running, but the code was silently returning on line 1 without updating the `last_check` timestamp because it was blocked by the "ghost" lock.
- **The Impact (Permanent System Paralysis):** Because the lock variable was declared as `transient`, it would retain its `true` (locked) state indefinitely despite the crash. This created a permanent deadlock where the system could never top up cycles again. The automation was permanently paralyzed, and the only way to recover was a hard code deployment (canister upgrade) to force-clear the transient memory.
- **The Fix (The "Lease Pattern"):** We completely removed the dangerous boolean lock and replaced it with a self-expiring Lease Pattern (`token_topup_lock_expires : Int`). When the timer fires, it now sets the lock to an absolute expiration timestamp (e.g., 5 minutes in the future). If the canister freezes or traps mid-operation today, the lock automatically expires and clears itself after 5 minutes, allowing the system to self-heal and seamlessly resume automated top-ups without any manual intervention or upgrades.

---
##  Section 4: Codebase Cleanup & Optimizations
*This section covers pure code hygiene and performance improvements.*

### 31. Codebase Cleanup (`get_team_fee_config`)
- **Refactoring:** Removed bloated, over-engineered `if-else` chains from the `get_team_fee_config` logic to reduce Wasm instruction overhead and improve code maintainability.

### 32. Codebase Cleanup: Removed Redundant Middleman (`distribute_rewards_internal`)

#### The Issue
The distribution system had a redundant private middleman function `distribute_rewards_internal()` that simply called the core implementation `distribute_rewards_impl()`. While it was correctly marked as `private` (preventing external attacks), it added unnecessary abstraction and complexity to the timer callback execution path.

#### The Fix
Removed the `distribute_rewards_internal` middleman function entirely. The distribution timer now calls `distribute_rewards_impl()` directly, streamlining the execution flow and cleaning up the codebase.
