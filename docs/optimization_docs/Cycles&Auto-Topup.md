**Author:** Youssef (Software Development Engineer)

**Historical record:** The blacklist commands below describe a previous mainnet deployment. The current Indexer no longer exposes these methods, and the Token no longer exposes a public `mint` method.

### The Four Indexer Timers:
| Timer | Interval | Function |
|---------|--------|---------|
| **Balance Sync Timer** | 3 mins | Syncs Token balances (Self-Call) |
| **Swap Timer** | 3 mins | Swaps ICG → ICP, buys Cycles if balance is low |
| **Distribution Timer** | 2 mins | Distributes ICP to Holders |
| **Token Cycle Timer** | 60 secs | Tops up Token with Cycles if needed |

## Complete Session Sequence

### Phase 1: Auto-Topup Setup

**Goal:** Enable auto-topup for cycles.

#### Executed Commands:

```bash
dfx identity use deployer
# Using identity: "deployer"
```

```bash
dfx canister call indexer admin_set_auto_topup_enabled '(true)' --network ic
# () — Auto-Topup enabled for Indexer
```

```bash
dfx canister call indexer admin_set_token_auto_topup '(true)' --network ic
# () — Auto-Topup enabled for Token
```

```bash
dfx canister call indexer admin_set_min_cycles_threshold '(30_000_000_000_000 : nat)' --network ic
# () — Threshold set to 30 Trillion
```

> **Analysis:**
> - Threshold was set too high (30T).
> - Indexer balance was only ~187B.
> - Indexer was perpetually below the threshold, but lacked operating cycles to execute top-ups.
> - **Result: Deadlock loop #1.**

---
#### Initial Status Check:

```bash
dfx canister status indexer --network ic
```
```
Balance: 187_523_011_463 Cycles
Idle cycles burned per day: 3_442_344_153 Cycles
```

> **Analysis:**
> - Current balance: 187B cycles.
> - Idle burn rate: 3.4B cycles/day.
> - Estimated active burn (swap + distribution + sync): 10-20B cycles/day.
> - **Conclusion:** Balance is critically low for sustained operations without auto-topup.

---
### Phase 2: First Discovery — Timers Already Running

```bash
dfx canister call indexer admin_start_token_cycle_timer '()' --network ic
# ("Token cycle timer already running")
```

```bash
dfx canister call indexer admin_start_swap_timer '()' --network ic
# Error: 'swap timer already running'
```

> **Analysis:**
> - Timers are confirmed running.
> - System is active but failing to yield expected results.
> - Root cause is still unknown.

---
### Phase 3: Balance Check & Initial Diagnosis

```bash
dfx canister call token icrc1_balance_of "(record { 
  owner = principal \"44rs7-5qaaa-aaaae-agyea-cai\"; 
  subaccount = null })" --network ic
# (52_500_000_000_000 : nat)
```

> **Observation:**
> - Indexer current balance: **525,000 ICG**.
> - The increase (25,000 ICG) represents the 5% tax deducted from previous transfers and sent to the treasury.
> - **Conclusion:** Tax mechanism is functioning correctly.

---
### Phase 4: Reading Events — The Big Discovery

```bash
dfx canister call indexer get_events '(opt 20, null)' --network ic > events.txt
```

**Event log analysis revealed:**

```
Balance sync failed: IC0207: Canister 44rs7-5qaaa-aaaae-agyea-cai is out of cycles
Balance sync failed: IC0207: out of cycles (×8 times)
Balance sync failed: could not perform remote call (×200+ times)
Balance sync failed: could not perform self call (×70+ times)
Distribution AUTO-PAUSED: sync failed 3 consecutive times (×281 times)
```

> **Root Cause Analysis:**
> - **Timeline of events:**
>   1. The Indexer completely depleted its cycles balance.
>   2. Balance Sync failed, returning error `IC0207: out of cycles`.
>   3. After 3 consecutive failures, the Distribution Timer was auto-paused (Safety mechanism).
>   4. After a partial gas addition, Sync continued to fail with `could not perform remote call` (repeated 281 times).
> - **Architecture Mechanism:**
>   - The Balance Sync operation relies on a Self-Call to update balances.
>   - Severe cycle depletion causes the Self-Call to fail, incrementing the `sync_fail_streak` counter.
>   - Upon reaching 3 failures, the Distribution Timer is paused to prevent distributing rewards based on outdated data.

---
### Phase 5: Restartig Distribution Timer

```bash
dfx canister call indexer admin_start_distribution_timer '()' --network ic
# ()
```

```bash
dfx canister call indexer admin_set_min_cycles_threshold '(500_000_000_000 : nat)' --network ic
# () — Threshold adjusted from 30T -> 500B (more logical)
```

> **Analysis:**
> - Lowered threshold from 30T -> 500B.
> - 30T is practically unreachable in the short term.
> - 500B provides a realistic early-warning buffer achievable via Swap profits.

---
### Phase 6: Second Discovery — Swap Not Working

```bash
dfx canister status indexer --network ic
# Balance: 187_377_369_802 Cycles
```

> **Analysis:**
> - Balance dropped by ~150M cycles only (normal idle burn).
> - Swap timer is NOT executing ICG sales.
> - **Hypothesis:** The Indexer lacks the required cycle buffer to perform inter-canister calls to ICPSwap, causing the operation to abort silently.

---

### Phase 7: Adjusting Token Auto-Topup Settings

**Checking Token cycles balance:**

```bash
dfx canister call token get_cycles_balance --network ic
# (476_489_358_964 : nat)
```

**Setting top-up parameters:**

```bash
dfx canister call indexer admin_set_token_topup_amount '(50_000_000_000 : nat)' --network ic
# () — Top-up amount = 50B cycles
```

```bash
dfx canister call indexer admin_set_token_min_cycles '(600_000_000_000 : nat)' --network ic
# () — Token min threshold = 600B cycles
```

```bash
dfx canister call indexer admin_set_min_cycles_threshold '(100_000_000_000 : nat)' --network ic
# () — Indexer threshold lowered to 100B (less than its current 187B balance)
```

> **Logic Check:**
> - Token balance (476B) < threshold (600B) -> **Eligible for top-up** 
> - Top-up amount = 50B
> - **Code top-up condition:** `Indexer_balance >= topup_amount + 100B_buffer`
> - `187B >= 50B + 100B = 150B` -> **Condition passed!**
> 
> Conditions met theoretically, but it's still not executing.

---

### Phase 8: Third Discovery — token_canister_id = null!

```bash
dfx canister call indexer get_token_cycle_status --network ic
```
```
record {
  failures = 0;
  auto_topup_enabled = true;
  timer_running = true;
  token_canister_id = null;  <- The Issue!
  topup_amount = 50_000_000_000;
  min_threshold = 600_000_000_000;
  total_cycles_sent = 0;
  last_topup = 0;
  topup_count = 0;
  last_check = 0;
}
```

> **Observation:** The timer runs every 60 seconds, checks the settings, encounters `token_canister_id = null`, and returns immediately without executing.
> 
> **Why null?** In the code, `token_canister_id` (the variable for the Cycle Timer) is **completely separate** from the Principal used in the Swap! It must be explicitly defined.

**Fix: Set the correct Principal:**

```bash
dfx canister call indexer admin_set_token_canister_id '(principal "5r7wr-syaaa-aaaae-agydq-cai")' --network ic
# ()
```

---

### Phase 9: Fourth Discovery — last_check Still 0

```bash
dfx canister call indexer get_token_cycle_status --network ic
```
```
token_canister_id = opt principal "5r7wr-syaaa-aaaae-agydq-cai";  
last_check = 0;  <- Still hasn't executed!
```

**Restarting the timer:**

```bash
dfx canister call indexer admin_stop_token_cycle_timer '()' --network ic
# ("Token cycle timer stopped")

dfx canister call indexer admin_start_token_cycle_timer '()' --network ic
# ("Token cycle timer started")
```

**Checking after a few minutes: last_check is still 0.**

> **Root Cause:** The timer triggers, enters the callback, passes the `token_auto_topup_enabled` check... but returns at:
> ```motoko
> if (token_topup_in_progress) { return };
> ```
> **The variable `token_topup_in_progress` was stuck on `true`!**
> 
> **Why?** When the canister ran out of gas during a top-up operation, the async call was interrupted midway. The variable was set to `true` (operation start), but the cleanup code (setting it back to `false`) never ran. The canister "died" while holding the lock!
> 
> **Why didn't it self-correct?** Because `token_topup_in_progress` is a `transient var`. In Motoko, transient variables are only reset **upon Upgrade**, not during restarts or delays. The canister hadn't been upgraded since the issue occurred.

---

### Phase 10: Upgrading to Reset Transient Variables

**Attempted Upgrade — Failed due to low gas:**

```bash
dfx deploy indexer --network ic --mode upgrade
```
```
Error: Canister 44rs7-5qaaa-aaaae-agyea-cai is out of cycles: 
please top up with at least 216_508_970_861 additional cycles
```

> **Problem:** The Upgrade itself requires cycles! And the Indexer doesn't have enough.
> 
> **Attempting with Wallet Cycles:**

```bash
dfx canister deposit-cycles 500000000000 indexer --network ic
# Error: InsufficientFunds { balance: Nat(217720000000) }
```

> The Wallet only contained 217B, which is less than 500B.

**Final Fix: Top-up via ICP directly:**

```bash
dfx ledger top-up 44rs7-5qaaa-aaaae-agyea-cai --amount 0.5 --network ic
# Transfer sent at block height 37602592
# Canister was topped up with 800000000000 cycles!
```

> 0.5 ICP converted to 800B Cycles. New Balance = ~187B + 800B = **~987B cycles**

**The Upgrade:**

```bash
dfx deploy indexer --network ic --mode upgrade
# Success!
```

> **Retained (stable variables):** All Holders, ICG balances, Events, Config, DEX registration, Liquidity Pool settings.
> 
> **Reset (transient variables):** `token_topup_in_progress = false`, `swap_in_progress = false`, and other locks.

---

### Phase 11: Restarting Timers

```bash
dfx canister call indexer admin_start_swap_timer '()' --network ic
# 'swap timer already running'

dfx canister call indexer admin_start_distribution_timer '()' --network ic
# 'distribution timer already running'

dfx canister call indexer admin_start_token_cycle_timer '()' --network ic
# ("Token cycle timer already running")
```

> **System Behavior:** Timers are still running post-Upgrade. This is expected because Timer IDs are preserved in stable variables and restored by the IC during the `postupgrade` hook. Meaning, an Upgrade does not halt the timers.

---

### Phase 12: Final Verification

```bash
dfx canister call indexer get_token_cycle_status --network ic
```
```
record {
  failures = 0;
  auto_topup_enabled = true;
  timer_running = true;
  token_canister_id = opt principal "5r7wr-syaaa-aaaae-agydq-cai";
  topup_amount = 50_000_000_000;
  min_threshold = 600_000_000_000;
  total_cycles_sent = 50_000_000_000;   <- 50B sent!
  last_topup = 1_785_103_029_701_707_946; <- Topped up!
  topup_count = 1;                       <- 1 successful run
  last_check = 1_785_103_029_701_707_946; <- callback executed!
}
```

```bash
dfx canister call token get_cycles_balance --network ic
# (520_468_409_922 : nat)
```

```
Token balance before: 476B cycles
Token balance after: 520B cycles
Difference: +44B cycles (50B topup - normal idle burn)
```

---

### Phase 13: Blacklist Verification & Edge Case Testing

**Goal:** Ensure blacklisted bot accounts are strictly excluded from reward distributions.

#### Live Mainnet Verification:
We performed an extensive, real-world test directly on the Mainnet to validate the blacklist logic in a live production environment.
1. **Identified Actors:** 
   - `Alice` (Normal User)
   - `Bob` (Blacklisted account)
2. **Setup:** Both Alice and Bob held ICG tokens to qualify for rewards.
3. **Execution:**

```bash
# 1. Add Bob to the Blacklist (Duplicate prevention was also tested and verified)
dfx canister call indexer admin_blacklist_add '(vec { principal "<BOB_PRINCIPAL>" })' --network ic
# Output: ()

# 2. Reward Injection (Mint/Transfer to Indexer)
dfx canister call token mint "(record { to = record { owner = principal \"$(dfx canister id indexer --network ic)\"; subaccount = null }; amount = 50_000_000_000 : nat; memo = null; created_at_time = null })" --network ic

# 3. Trigger Distribution
dfx canister call indexer distribute_rewards --network ic
```

> **Validation Results:**
> - **Alice's Balance:** Increased successfully, receiving her proportionate share of the rewards.
> - **Bob's Balance (Bot):** 🛑 **Remained completely unchanged. We explicitly verified that NO rewards were distributed to him.** The system's `is_blacklisted()` check successfully purged his account from the temporary tracking buffer (`purge_untracked_balances()`) before calculating the reward fractions.
> - **Error Handling:** Attempting to add an already blacklisted principal returns the explicit error `Principal already blacklisted`.

```bash
# 4. Remove Bob from Blacklist (Cleanup)
dfx canister call indexer admin_blacklist_remove '(vec { principal "<BOB_PRINCIPAL>" })' --network ic
# Output: ()
```

---
### 1. The Bootstrap Problem (Most Important Lesson)
The system is designed to be Self-Sustaining, but requires an initial "seed" with sufficient Cycles. If it starts with a deficit, it enters a **Deadlock**:

```
Insufficient Cycles for Swap
  ↓
Fails to acquire ICP
  ↓
Cannot purchase Cycles
  ↓
Insufficient Cycles for Swap (Loop)
```

---

### Phase 14: Canister Function Verification & Freezing Threshold Investigation

**Date:** August 3, 2026

**Goal:** Verify the remaining untested canister functions and resolve the persistent `streakSyncFails` issue discovered during testing.

| # | Function | Identity Used | Result | Evidence |
|---|----------|--------------|--------|----------|
| 1 | `check_and_topup_cycles` — unauthorized caller | `bob` | ✅ PASSED | `Canister called ic0.trap: 'Unauthorized'` |
| 2 | `admin_retry_rollback` — no pending rollback | `deployer` | ✅ PASSED | `(variant { err = "No pending rollback to retry" })` |
| 3 | `admin_retry_pending_topup` — no pending topup | `deployer` | ✅ PASSED | `(variant { err = "No pending top-up to retry" })` |
| 4 | `distribute_rewards` — live Mainnet | `deployer` | ⚠️ LIMITED | Ran successfully, `availableICP = 4` (insufficient for transfers) |
| 5 | `swap` (ICGToICP) — manual trigger | `deployer` | ⚠️ EXPECTED | `"Insufficient ICG balance. Available: 0"` |
| 6 | `admin_blacklist_add` + `admin_blacklist_remove` | `deployer` | ✅ PASSED | Both returned `()` on Mainnet |

---

#### 14.2 Access Control Verification (Test 1)

`check_and_topup_cycles` is protected by `assert_owner(caller)`. Any non-owner principal receives an immediate trap.

```bash
dfx identity use bob
dfx canister call indexer check_and_topup_cycles '()' --network ic
# Error: Canister called ic0.trap with message: 'Unauthorized' (IC0503)
```

The same behavior was confirmed for `admin_retry_rollback` when called from a non-owner identity.

---

#### 14.3 Failsafe Functions (Tests 2 & 3)

Both failsafe functions return well-formed error variants when no recoverable state exists.

```bash
dfx canister call indexer admin_retry_rollback '()' --network ic
# (variant { err = "No pending rollback to retry" })

dfx canister call indexer admin_retry_pending_topup '()' --network ic
# (variant { err = "No pending top-up to retry" })
```

This confirms the failsafe guards are active and functioning.

---

#### 14.4 Historical Blacklist Remove Test (Test 6)

The earlier deployment accepted the blacklist remove call on Mainnet. This does not establish balance restoration in the current Indexer.

```bash
# Add
dfx canister call indexer admin_blacklist_add \
  '(vec { principal "lcscl-ccloh-upwjr-xxeeb-a26jw-k6zsk-2o2hm-pwexr-ynx7z-vlwkz-jqe" })' \
  --network ic
# ()

# Remove
dfx canister call indexer admin_blacklist_remove \
  '(vec { principal "lcscl-ccloh-upwjr-xxeeb-a26jw-k6zsk-2o2hm-pwexr-ynx7z-vlwkz-jqe" })' \
  --network ic
# ()
```

Both calls returned `()` on the earlier deployment. The current Indexer has no blacklist removal operation.

---

#### 14.5 Discovered Issue: `streakSyncFails = 124` — Freezing Threshold

During testing, the status query revealed an unexpected finding:

```
streakSyncFails = 124
distributionTimerRunning = false  ← auto-paused by safety mechanism
```

**Investigation Steps:**

```bash
# Confirmed Token canister has only 35 total transactions, no archives
dfx canister call 5r7wr-syaaa-aaaae-agydq-cai get_transactions \
  '(record { start = 0; length = 1 })' --network ic
# log_length = 35, archived_transactions = vec {}

# Confirmed external call to Indexer's step() works
dfx canister call indexer admin_tick '()' --network ic
# ()  ← SUCCESS

# Confirmed Indexer cycles balance
dfx canister call indexer get_can_cycles \
  '(principal "44rs7-5qaaa-aaaae-agyea-cai")' --network ic
# (variant { ok = 499_562_684_103 })
```

**Root Cause:**

The IC's **Freezing Threshold** mechanism. When a canister's cycle balance drops close to the freezing threshold, it is prohibited from making **outgoing** inter-canister calls from timer callbacks. Incoming calls continue to function normally, which is why:

- `admin_tick` (external call) → **succeeds**
- Balance Sync Timer (internal outgoing call to Token canister) → **fails** with `"could not perform remote call"`

The Indexer was at **499B cycles**, which had dropped below the threshold required for timer-initiated outgoing calls. The Token canister itself (746B cycles) was fully healthy throughout.

**Effect Chain:**

```
Cycles drop below Freezing Threshold
  ↓
Balance Sync Timer cannot make outgoing call to Token canister
  ↓
"could not perform remote call" every 3 minutes
  ↓
sync_fail_streak += 1 (per failure)
  ↓
streak >= 3 → Distribution Timer auto-pauses
  ↓
Manual restart → pauses again after next 3 sync failures
  ↓
Loop repeats until Indexer is topped up
```

**Fix:**

```bash
dfx canister deposit-cycles 3000000000000 indexer --network ic
```

Minimum recommended: **3T cycles** to remain safely above the Freezing Threshold given the Indexer's stable memory footprint.

**Note:** The Freezing Threshold grows over time as the Indexer accumulates more stable data (events, balances, pending rewards). Regular cycle monitoring is required.

