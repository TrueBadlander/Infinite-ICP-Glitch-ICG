# Zero-Subaccount Alias Canonicalization

**Author:** Youssef Rady | **Date:** 2026-12-06 | **Scope:** `src/backend/src/utils/AccountUtils.mo` and `src/backend/src/Indexer.mo`

**Status:** Fixed and verified locally. This document describes the source fix and local replica tests; it does not certify the currently deployed mainnet canister until upgraded.

---

## Overview

Under the [ICRC-1 account standard](https://github.com/dfinity/ICRC-1/blob/main/standards/ICRC-1/TextualEncoding.md), an account with `subaccount = null` is equivalent to the same `owner` with an explicit 32-byte all-zero `subaccount`. Previously, `AccountUtils` compared optional subaccount blobs literally, allowing both forms to exist as separate keys in the Indexer's balance cache while querying the same ledger balance.

| § | Area | Before | After |
| --- | --- | --- | --- |
| 1 | Subaccount comparison | `accountHash` and `accountEq` treated `null` and 32 zero bytes as distinct keys. | `canonicalize` maps any 32-byte all-zero `subaccount` to `null` before hashing and equality checks. |
| 2 | Batch ingest (`Indexer.mo`) | `addUnique` inserted both forms into the touched-account set and `balances` map. | `addUnique` canonicalizes accounts before `should_cache_account`, deduplication, and cache removal. |
| 3 | Reward weight & payouts | A transfer to an explicit 32-byte zero subaccount could double-count one holder's balance. | Only one canonical cache entry exists per account; payouts remain proportional to actual holdings. |

---

## 1. Problem

- `icg_ledger` treats `{ owner = P; subaccount = null }` and `{ owner = P; subaccount = ?(<32 zero bytes>) }` as the same ICRC-1 account and returns the same `icrc1_balance_of` for both.
- In [AccountUtils.mo](../../src/backend/src/utils/AccountUtils.mo), `accountEq` compared `a.subaccount == b.subaccount` and `accountHash` hashed `Blob.hash(s)` vs `0` for `null`.
- When a holder with an existing `null`-subaccount balance received a transfer addressed to their explicit 32-byte zero subaccount, `Indexer.mo` (`addUnique`) added both forms to `touched`, queried the same ledger balance for each, and summed both in `calculate_total_user_balances()`.

---

## 2. Fix

### `src/backend/src/utils/AccountUtils.mo`

Added `isZeroSubaccount` and `canonicalize`, and applied `canonicalize` inside `accountHash`, `accountEq`, and `addUnique`:

- `isZeroSubaccount(s : Blob) : Bool`: returns `true` only when `s.size() == 32` and every byte is `0`.
- `canonicalize(a : Types.Account) : Types.Account`: rewrites `?s` where `isZeroSubaccount(s)` is `true` to `{ owner = a.owner; subaccount = null }`.
- `accountHash`, `accountEq`, and `addUnique`: canonicalize inputs before computing hashes, comparing keys, or inserting into `seen` / `buf`.

### `src/backend/src/Indexer.mo`

Updated `addUnique` to canonicalize incoming accounts before checking `should_cache_account`, delegating to `AccountUtils.addUnique`, or removing from `balances`:

```motoko
  private func addUnique(buf : Buffer.Buffer<Account>, seen : HashMap.HashMap<Account, ()>, acc : Account) : () {
    let canonical = AccountUtils.canonicalize(acc);
    if (should_cache_account(canonical)) {
      AccountUtils.addUnique(buf, seen, canonical);
    } else {
      ignore balances.remove(canonical);
    };
  };
```

> **Note:** Existing mainnet caches that have not been exposed to a 32-byte zero subaccount transfer (no matching alias was found in the retained live transaction log examined) are unaffected. If upgrading a state that already contains both keys, a one-time cache deduplication/rebuild should be run.

---

## 3. Verification

| Check | Command | Observed Result |
| --- | --- | --- |
| Motoko build | `dfx build --check indexer` | Exited `0` |
| Exclusion regression | `python3 tests/test_reward_exclusions_local.py` | Passed (`owner-only registry, exclusion, and balance restoration`; `registry and excluded balance survive local upgrade`) |
| Zero-subaccount alias regression | `python3 tests/test_zero_subaccount_alias_local.py` | `PASS: zero-subaccount alias canonicalized (alice_gain=49990000, bob_gain=49741243)` — `accounts == 3`, `totalUserBalances == 20_100_000_000` e8s |



---

## Stale Balance Distribution Fix (`2026-12-06`)

### Issue
`Indexer.mo` caps each `step(maxPerTick)` at `max_per_tick` (default `500` transactions). When a transaction burst exceeds `max_per_tick` (e.g., 501 transfers followed by a sale), a single `admin_tick()` leaves `lastProcessedIndex` behind the token ledger tip. Calling `distribute_rewards()` before catching up could pay rewards from the stale `balances` cache to a zero-balance seller.

### Fix
- **`src/backend/src/Indexer.mo` (`distribute_rewards_inner`)**: Before computing `totalUserBalances` and eligible payouts, loop `await step(max_per_tick)` until `transactionsProcessed == 0` (when `token_canister != null` and `max_per_tick > 0`) so the indexer drains any backlog to the current token ledger tip.

### Verification
- **`tests/test_stale_balance_distribution_local.py`**: Local PocketIC regression test reproducing a 501-transfer backlog followed by Alice selling her entire balance to a registered DEX, running one `admin_tick()`, and calling `distribute_rewards()`.
- Result: `PASS: stale balance distribution prevented (alice_gain=0, bob_gain=48545475)`.


---

## Taxed Transfer Deduplication Fix (`2026-12-06`)

### Issue
Taxed buy and taxed sell paths in `Token.mo` replaced `args.created_at_time` with `null` on both the tax leg and the recipient leg. Retrying an identical timestamped request after a lost reply executed and charged the transfer a second time instead of returning `#Duplicate`.

### Fix
- **`src/backend/src/Token.mo`**:
  - Added `taxed_op_key(caller, args)` to compute a stable operation key when `args.created_at_time` is present.
  - Added `taxed_tx_dedup` and `taxed_tx_partial` maps to track completed taxed transfers and partial-leg state (tax leg succeeded, recipient leg pending).
  - On retry of a completed timestamped taxed transfer, both buy and sell paths immediately return `#Err(#Duplicate { duplicate_of = ... })`. On retry after a partial failure, the already-completed tax leg is skipped before executing the recipient leg.

### Verification
- **`tests/test_taxed_transfer_dedup_local.py`**: Local PocketIC regression test verifying that identical `created_at_time` retries on plain transfers, taxed sells (Alice -> DEX), and taxed buys (DEX -> Bob) return `#Duplicate` and only debit/credit once.
- Result: `PASS: taxed transfer deduplication (alice_loss=1050020000, dex_gain=1000000000, bob_gain=949990000)`.


---

## Pool Deposit Failure Rollback Fix (`2026-12-06`)

### Issue
In both the automatic (`swap_icg_for_icp_internal`) and manual (`swap`) swap flows, a `pool.deposit` failure after the ledger transfer left the tokens stranded in the pool's deposit subaccount without calling `record_stranded_pool_funds`, causing `admin_retry_rollback()` to report `"No pending rollback"`.

*(Related: [SECURITY_HARDENING_2026-10-16.md](./SECURITY_HARDENING_2026-10-16.md) previously added `record_stranded_pool_funds` for `pool.withdraw` failures; this fix closes the same gap for `pool.deposit` failures.)*

### Fix
- **`src/backend/src/Indexer.mo`**: Added `record_stranded_pool_funds(...)` to the `#err` branch of `pool.deposit` in both `swap_icg_for_icp_internal` and `swap`.

### Verification
- **`tests/test_deposit_failure_rollback_local.py`**: Local PocketIC regression test using a `FaultDepositPool` fixture that rejects `deposit` and `withdraw` after the ICG transfer.
- Result: `PASS: deposit failure recorded pending rollback (retry_res={'err': 'Rollback retry failed again. Funds still stranded in pool: fiwjh-kx777-77774-qadja-cai'})`.


---

## Unknown Withdrawal Team Fee Reservation Fix (`2026-12-06`)

### Issue
In `swap_icg_for_icp_internal`, if `pool.withdraw` sent ICP to the Indexer and then returned `#err(...)` or threw an exception, `pending_team_fee_balance` was not incremented. A subsequent `distribute_rewards()` could distribute all received ICP to holders without reserving the team's share.

### Fix
- **`src/backend/src/Indexer.mo` (`swap_icg_for_icp_internal`)**: In both the `#err` and `catch` (`postSwapStep == "withdraw"`) branches of `pool.withdraw`, reserve `(icpReceived * 50) / swapPct` in `pending_team_fee_balance` when `team_fee_account != null`.

### Verification
- **`tests/test_unknown_withdraw_team_fee_local.py`**: Local PocketIC scenario test using `UnknownWithdrawPool` (transfers 1 ICP to the Indexer then returns `#err`).
- Result: `PASS: unknown withdraw reserved team fee (pending_team=11111111, alice_gain=44434444, bob_gain=44434444)`.


---

## Cross-Page Sync Balance Refresh Fix (`2026-12-06`)

### Issue
During `step()`, `Indexer.mo` fetches a historical transaction page (`get_transactions`) and then queries `icrc4_balance_of_batch` only for accounts touched by that page. A transfer occurring between those two calls could refresh the recipient's cached balance while leaving an untouched sender's old balance in cache, inflating total cached weight above real token supply.

### Fix
- **`src/backend/src/Indexer.mo` (`distribute_rewards_inner`)**: After draining `step(max_per_tick)`, refresh all currently cached accounts in `balances` via `icrc4_balance_of_batch` (in chunks of 1000) before computing `totalUserBalances`.

### Verification
- **`tests/test_cross_page_sync_local.py`**: Local PocketIC scenario test using a `DelayToken` proxy that holds `icrc4_balance_of_batch` while Bob transfers 100 ICG to Alice.
- Result: `PASS: cross-page sync prevented inflation (coordinated_share=0.6678, alice_gain=66767408, bob_gain=0, dex_gain=33212591)`.

---

## CMC Top-Up Pending Blocks Preservation Fix (`2026-12-07`)

### Issue
When `cmc.notify_top_up` returned `#Err(#Processing)`, `Indexer.mo` saved only a single `pending_topup_block_index`. A subsequent `check_and_topup_cycles()` call could send another ICP transfer and overwrite `pending_topup_block_index`, losing the earlier block from `admin_retry_pending_topup()`.

### Fix
- **`src/backend/src/Indexer.mo`**: Added `stable var pending_topup_blocks : [(Nat, Principal)] = []` to track all unresolved top-up blocks, and updated `admin_retry_pending_topup()` to retry every pending block in `pending_topup_blocks` without blocking new top-ups.

### Verification
- **`tests/test_cmc_topup_pending_blocks_local.py`**: Local PocketIC scenario test using `TopupCmc` (returning `#Err(#Processing)`) and `TopupLedger`.
- Result: `PASS: all pending top-up blocks preserved and retried (notifications=[0, 1, 0, 1])`.

---

## Manual Swap Team Fee Reservation Fix (`2026-12-07`)

### Issue
In `swap(#ICGToICP, amount)`, a successful manual withdrawal and burn returned without accruing the team's 0.5% share in `pending_team_fee_balance`, allowing `distribute_rewards()` to distribute the full proceeds to holders.

### Fix
- **`src/backend/src/Indexer.mo` (`swap`)**: In the `#ok(_)` branch of `withdrawResult`, reserve `(icpReceived * 50) / 450` in `pending_team_fee_balance` when `direction == #ICGToICP and team_fee_account != null`.

### Verification
- **`tests/test_manual_swap_team_fee_local.py`**: Local PocketIC scenario test using `ManualSuccessPool` sending 1 ICP to the Indexer.
- Result: `PASS: manual swap reserved team fee (pending_team=11111111, alice_gain=44434444, bob_gain=44434444)`.


---

## Multi-Token Pool Rollback Preservation Fix (`2026-12-07`)

### Issue
`Indexer.mo` stored only a single `pending_rollback_pool` / `pending_rollback_token` / `pending_rollback_amount` / `pending_rollback_fee`. A later failure for a different token overwrote the earlier recovery target, so `admin_retry_rollback()` could only retry the latest token.

### Fix
- **`src/backend/src/Indexer.mo`**: Added `stable var pending_rollbacks : [(Principal, Principal, Nat, Nat)] = []` and `upsert_pending_rollback(pool, token, amount, fee)` (called from `record_stranded_pool_funds` and `execute_swap_rollback`), and updated `admin_retry_rollback()` to retry all entries in `pending_rollbacks`.

### Verification
- **`tests/test_multi_token_rollback_local.py`**: Local PocketIC scenario test using `TwoStagePool` (first swap fails -> `withdraw(ICG)` fails; second swap succeeds -> `withdraw(ICP)` fails; `admin_retry_rollback()` retries both).
- Result: `PASS: multi-token rollback preserved both targets (log_after=['de6ze-57777-77774-qad6q-cai', 'dsorl-ep777-77774-qaeaa-cai', 'de6ze-57777-77774-qad6q-cai', 'dsorl-ep777-77774-qaeaa-cai'])`.


---

## Taxed Transfer Deduplication Hardening (`2026-12-07`)

### Issues
1. `Token.mo` recorded `taxed_tx_partial` after `icrc1().transfer_tokens(...)` returned `#trappable(...)` without checking whether the inner `ICRC1.TransferResult` was `#Ok(_)` or `#Err(_)`, allowing a failed tax leg (e.g. unfunded DEX) to be skipped on retry.
2. `taxed_tx_dedup` and `taxed_tx_partial` were transient `HashMap`s and were lost across canister upgrades.

### Fix
- **`src/backend/src/Token.mo`**:
  - Checked `#Ok(_)` on `_tax_result` before recording `taxed_tx_partial`, and returned `#Err(err)` immediately on inner transfer errors.
  - Added `stable var taxed_tx_dedup_entries` and `taxed_tx_partial_entries` with `preupgrade` / `postupgrade` hooks to persist both maps across upgrades.

### Verification
- **`tests/test_taxed_transfer_dedup_local.py`**: Added an unfunded-DEX failed buy followed by funding and retry (confirming tax is paid), plus an `icg_ledger` upgrade followed by retry (confirming `#Duplicate`).
- Result: `PASS: taxed transfer deduplication (alice_loss=1050020000, dex_gain=1000000000, bob_gain=949990000, treasury_gain_4=49990000)`.


---

## P1 Review Hardening Fixes (`2026-12-07`)

### Issues & Fixes
1. **Rollback Inflation & Cleanup (`src/backend/src/Indexer.mo`, `execute_swap_rollback`)**:
   - On `#ok(_)`, remove `(pool, token)` from `pending_rollbacks`.
   - On `#err(_)`, only insert `(pool, token, amount, fee)` into `pending_rollbacks` if not already present, preventing `A -> 2A` inflation on retries.
2. **Rollback Queue Preservation & Per-Token Fee (`src/backend/src/Indexer.mo`, `admin_retry_rollback`)**:
   - Stopped clearing `pending_rollbacks` before the `await` loop, wrapped each `execute_swap_rollback` call in `try/catch`, and selected `icg_token_fee` vs `icp_token_fee` based on the token.
3. **Deposit Subaccount Recovery (`src/backend/src/Indexer.mo`, `execute_swap_rollback`)**:
   - When `poolSvc.withdraw` returns `#err`, attempt `poolSvc.deposit` first (in `try/catch`) to credit internal pool balance before retrying `poolSvc.withdraw`.
4. **CMC Retry Concurrency (`src/backend/src/Indexer.mo`, `admin_retry_pending_topup`)**:
   - Iterated over a snapshot of `pending_topup_blocks` and removed only succeeded blocks from the live `pending_topup_blocks` array so newly added blocks during `await` are never overwritten.
5. **Legacy Pending Operations Migration (`src/backend/src/Indexer.mo`, `postupgrade`)**:
   - Migrated legacy `pending_topup_block_index`/`pending_topup_target` and `pending_rollback_*` into `pending_topup_blocks` and `pending_rollbacks` on upgrade.
6. **Canonical Account Hashing (`src/backend/src/utils/AccountUtils.mo`, `accountHash`)**:
   - Hashed `canonical.owner` and `canonical.subaccount` instead of `a.owner` / `a.subaccount` so `accountHash` matches `accountEq`.
7. **Post-Refresh Sync Drain (`src/backend/src/Indexer.mo`, `distribute_rewards_inner`)**:
   - Drained `step(max_per_tick)` after `process_in_chunks` to reconcile any transfers that occurred between refresh batches.

### Verification
- `python3 tests/test_multi_token_rollback_local.py`: `PASS: multi-token rollback preserved both targets`
- `python3 tests/test_deposit_failure_rollback_local.py`: `PASS: deposit failure recorded pending rollback`
- `python3 tests/test_cmc_topup_pending_blocks_local.py`: `PASS: all pending top-up blocks preserved and retried (notifications=[0, 1, 0, 1])`
- `python3 tests/test_zero_subaccount_alias_local.py`: `PASS: zero-subaccount alias canonicalized (alice_gain=49990000, bob_gain=49741243)`
- `python3 tests/test_cross_page_sync_local.py`: `PASS: cross-page sync prevented inflation (coordinated_share=0.6678, alice_gain=66767408, bob_gain=0, dex_gain=33212591)`


---

## Second-Review P1 Fixes (`2026-12-09`)

### Issues & Fixes
1. **Rollback Liability Accounting (`src/backend/src/Indexer.mo`, `execute_swap_rollback_with_mode`)**:
   - Separated new failed-swap rollbacks (`isRetry = false`, which add to `pending_rollbacks`) from retries (`isRetry = true`, which do not re-add on `#err` and subtract only the recovered `amount` on `#ok`).
2. **Deposit Fallback Withdrawal Amount (`src/backend/src/Indexer.mo`, `execute_swap_rollback_with_mode`)**:
   - After a successful fallback `poolSvc.deposit(amount)`, withdraw `amount - fee` instead of `amount` to match ICPSwap's credited balance.
3. **Pre-Policy Tax Deduplication (`src/backend/src/Token.mo`, `icrc1_transfer`)**:
   - Moved the `taxed_tx_dedup` check to the top of `icrc1_transfer` before bot-blocking, fee-exemption, and balance checks so retries return `#Duplicate` even if exemptions or balances change.
4. **Sync/Distribution Overlap Guard (`src/backend/src/Indexer.mo`, `admin_tick`)**:
   - Skipped `admin_tick()` while `distribution_in_progress` is `true` to prevent concurrent `step()` calls from overwriting refreshed reward balances.

### Verification
- `python3 tests/test_multi_token_rollback_local.py`: `PASS: multi-token rollback preserved both targets`
- `python3 tests/test_taxed_transfer_dedup_local.py`: `PASS: taxed transfer deduplication (alice_loss=1050020000, dex_gain=1000000000, bob_gain=949990000, treasury_gain_4=49990000)`
- `python3 tests/test_cross_page_sync_local.py`: `PASS: cross-page sync prevented inflation (coordinated_share=0.6678, alice_gain=66767408, bob_gain=0, dex_gain=33212591)`


---

## Third-Review P1 & P2 Fixes (`2026-12-09`)

### Issues & Fixes
1. **Fresh-Rollback Subtraction & Retry Mode (`src/backend/src/Indexer.mo`)**:
   - In `execute_swap_rollback_with_mode`, restricted `pending_rollbacks` subtraction and `pending_rollback_*` clearing to `isRetry == true`, so a successful fresh rollback never erases an older pending debt for the same pool and token.
   - Updated both `swap_icg_for_icp_internal` timer retries and the legacy `admin_retry_rollback` path to call `execute_swap_rollback_with_mode(..., true)` with the per-token fee (`icg_token_fee` vs `icp_token_fee`).
2. **Deposit-Stage Recovery & Exception Guard (`src/backend/src/Indexer.mo`)**:
   - Added `stable var pending_deposit_rollbacks` so only deposit-stage failures retry `poolSvc.deposit(amount)` first, and persist the reduced credited balance (`amount - fee`) and clear the deposit-pending flag before awaiting `poolSvc.withdraw`.
   - Wrapped `poolSvc.deposit` and manual `poolSvc.withdraw` calls in `try/catch` so rejected/trapped pool calls are recorded for recovery instead of bypassing rollback state.
3. **Sync/Distribution Concurrency Guard (`src/backend/src/Indexer.mo`)**:
   - Added `sync_epoch` and `step_internal(maxPerTick, fromDistribution)`, and guarded `balance_sync_timer_callback` and external `step` calls against `distribution_in_progress` and epoch changes so in-flight syncs abort before writing stale balances or advancing `lastProcessedIndex`.
4. **Reverse Policy Transition Deduplication (`src/backend/src/Token.mo`, `plain_transfer`)**:
   - Recorded completed timestamped `plain_transfer` operations in `taxed_tx_dedup`, preventing an account that loses fee exemption from re-executing an identical retry via the taxed path.
5. **Manual Withdraw-Failure Team Fee & CMC Idempotency (`src/backend/src/Indexer.mo`)**:
   - Reserved `(icpReceived * 50) / 450` in `pending_team_fee_balance` when manual `swap(#ICGToICP, ...)` fails at `withdraw`.
   - Guarded CMC cycle counting against concurrent confirmation of the same block (`wasPending`) and pruned permanent CMC errors (`#Refunded`, `#TransactionTooOld`, `#InvalidTransaction`) from `pending_topup_blocks`.

### Verification (All 9 Local PocketIC Scenario Tests Passed After Final Edit)
- `python3 tests/test_taxed_transfer_dedup_local.py`: `PASS: taxed transfer deduplication (alice_loss=1050020000, dex_gain=1000000000, bob_gain=949990000, treasury_gain_4=49990000)`
- `python3 tests/test_older_pending_recovery_survives_local.py`: `PASS: older pending recovery survived new successful recovery (retry_res={'ok': 'Rollback retry successful: funds recovered.'}, wlog=[8999970000, 8999970000, 8999970000])`
- `python3 tests/test_multi_token_rollback_local.py`: `PASS: multi-token rollback preserved both targets (log_after=['krfn5-mp777-77774-qafqa-cai', 'kyggb-2h777-77774-qafrq-cai', 'krfn5-mp777-77774-qafqa-cai', 'kyggb-2h777-77774-qafrq-cai'])`
- `python3 tests/test_deposit_failure_rollback_local.py`: `PASS: deposit failure recorded pending rollback (retry_res={'err': 'Rollback retry failed again for 1 pending entries.'})`
- `python3 tests/test_cmc_topup_pending_blocks_local.py`: `PASS: all pending top-up blocks preserved and retried (notifications=[0, 1, 0, 1])`
- `python3 tests/test_cross_page_sync_local.py`: `PASS: cross-page sync prevented inflation (coordinated_share=0.6678, alice_gain=66767408, bob_gain=0, dex_gain=33212591)`
- `python3 tests/test_zero_subaccount_alias_local.py`: `PASS: zero-subaccount alias canonicalized (alice_gain=49990000, bob_gain=49741243)`
- `python3 tests/test_unknown_withdraw_team_fee_local.py`: `PASS: unknown withdraw reserved team fee (pending_team=11111111, alice_gain=44434444, bob_gain=44434444)`
- `python3 tests/test_manual_swap_team_fee_local.py`: `PASS: manual swap reserved team fee (pending_team=11111111, alice_gain=44434444, bob_gain=44434444)`

*(Note: These local PocketIC scenarios test the specific fault-injection and interleaving cases above; bounded pruning of `taxed_tx_dedup` and legacy multi-alias pending-reward snapshot reconciliation remain outside the scope of these local test runs.)*


---

## Fourth-Review P1 & P2 Fixes (`2026-12-09`)

### Issues & Fixes
1. **Separate Deposit-Stage vs Withdraw-Stage Queues (`src/backend/src/Indexer.mo`)**:
   - Replaced the single `pending_deposit_rollbacks` boolean flag with a dedicated `stable var pending_deposit_entries : [(Principal, Principal, Nat, Nat)] = []` queue, keeping deposit-subaccount liabilities completely separate from `pending_rollbacks` (internal pool balances).
   - Added `execute_deposit_recovery`, which retries `poolSvc.deposit`, transitions the recovered `amount - fee` out of `pending_deposit_entries` into `pending_rollbacks` before awaiting `withdraw`, and prevents any fresh recovery from clearing an older deposit-stage entry.
2. **Manual `ICP -> ICG` Withdrawal Rejection Guard (`src/backend/src/Indexer.mo`)**:
   - Wrapped both `poolSvc.depositFromAndSwap` and `poolSvc.withdraw` on the manual `ICP -> ICG` path in `try/catch` so rejected calls are routed into rollback recovery.
3. **Partial Buy Exemption-Change Accounting (`src/backend/src/Token.mo`, `icrc1_transfer`)**:
   - Stored the exact remaining recipient amount (`user_net` for buy, `args.amount` for sell) in `taxed_tx_partial`, and checked `taxed_tx_partial` at the top of `icrc1_transfer` before exemption checks so an exemption change cannot alter the remaining payout after tax has already been collected.
4. **CMC Retry Completion Metrics (`src/backend/src/Indexer.mo`, `admin_retry_pending_topup`)**:
   - Updated `cycle_topup_count += 1` and `last_topup_timestamp := Time.now()` alongside `total_cycles_deposited` when a pending block is confirmed on retry.
   - Follow-up (`2026-12-17`): The original notification updates these metrics only while its block is still pending, so a delayed success response cannot change the timestamp after a retry has already confirmed that block.

### Verification (All 9 Local PocketIC Scenario Tests Passed After Final Edit)
- `python3 tests/test_taxed_transfer_dedup_local.py`: `PASS: taxed transfer deduplication (alice_loss=1050020000, dex_gain=1000000000, bob_gain=949990000, treasury_gain_4=49990000, buyer_gain=949990000)`
- `python3 tests/test_cmc_topup_pending_blocks_local.py`: `PASS: all pending top-up blocks preserved and retried (notifications=[0, 1, 0, 1], cycleTopupCount=2)`
- The CMC regression also holds an original notification until a retry succeeds, then verifies that the late reply leaves the count, deposited cycles, and confirmation timestamp unchanged.
- `python3 tests/test_deposit_failure_rollback_local.py`: `PASS: deposit failure recorded, transitioned stage cleanly, and recovered exact balance (8999970000)`
- `python3 tests/test_older_pending_recovery_survives_local.py`: `PASS: older pending recovery survived new successful recovery (retry_res={'ok': 'Rollback retry successful: funds recovered.'}, wlog=[8999970000, 8999970000, 8999970000])`
- `python3 tests/test_multi_token_rollback_local.py`: `PASS: multi-token rollback preserved both targets`
- `python3 tests/test_cross_page_sync_local.py`: `PASS: cross-page sync prevented inflation (coordinated_share=0.6678, alice_gain=66767408, bob_gain=0, dex_gain=33212591)`
- `python3 tests/test_zero_subaccount_alias_local.py`: `PASS: zero-subaccount alias canonicalized (alice_gain=49990000, bob_gain=49741243)`
- `python3 tests/test_unknown_withdraw_team_fee_local.py`: `PASS: unknown withdraw reserved team fee (pending_team=11111111, alice_gain=44434444, bob_gain=44434444)`
- `python3 tests/test_manual_swap_team_fee_local.py`: `PASS: manual swap reserved team fee (pending_team=11111111, alice_gain=44434444, bob_gain=44434444)`


---

## ICP→ICG Fee Budgeting & Pre-Tax Memo Validation (`2026-12-09`)

### Issues & Fixes
1. **ICP→ICG Approval + Transfer Fee Budgeting (`src/backend/src/swap/SwapValidation.mo`)**:
   - Updated `validate_swap_preconditions` for `#ICPToICG` to reserve `tokenFee * 3` (two `icrc2_approve` fees plus one `icrc2_transfer_from` fee) for both `swap-all` (`requestedAmount == 0`) and fixed-amount swaps, rejecting insufficient balances before any approval fee is spent.
2. **Pre-Tax Memo Length Validation (`src/backend/src/Token.mo`, `icrc1_transfer`)**:
   - Validated `args.memo.size() <= 32` at the top of `icrc1_transfer` before executing any tax leg, preventing invalid recipient memos (e.g. 65 bytes) from charging treasury tax on a failed transfer.

### Verification
- `python3 tests/test_swap_all_icp_fees_local.py`: `PASS: swap(#ICPToICG, 0) budgeted all 3 fees (amountIn=99970000, remaining=0)`
- `python3 tests/test_invalid_memo_tax_local.py`: `PASS: 65-byte memo rejected before any tax charge on plain, taxed sell, and taxed buy`


---

## Memo Limit & Minimum Swap-Input Boundary Fixes (`2026-12-13`)

### Issues & Fixes
1. **Dynamic Ledger Memo Limit (`src/backend/src/Token.mo`, `icrc1_transfer`)**:
   - Replaced the hardcoded `32`-byte memo check with `icrc1().testMemo(args.memo)` so valid `33`–`64` byte memos are accepted while oversized memos still reject before any tax is charged.
2. **Minimum Pool Input Check (`src/backend/src/swap/SwapValidation.mo`)**:
   - Required the final `#ICPToICG` swap input to exceed `tokenFee` (`balance > tokenFee * 4` for `swap-all`, and `requestedAmount > tokenFee` for fixed-amount swaps) before any `icrc2_approve` fee is spent.

### Verification
- `python3 tests/test_invalid_memo_tax_local.py`: `PASS: 64-byte memo accepted; 65-byte memo rejected before any tax charge on plain, taxed sell, and taxed buy`
- `python3 tests/test_swap_all_icp_fees_local.py`: `PASS: swap(#ICPToICG, 0) budgeted all 3 fees (amountIn=99970000, remaining=0)` (with `40_000` e8s rejected before any `icrc2_approve`).


---

## Severity & Practical Impact Summary (`2026-12-13`)

### High-Impact Protocol & Funds-Safety Fixes
- **Stale balance distribution & cross-page sync inflation** (`Indexer.mo`): Prevents zero-balance sellers or coordinated transfers during indexing from receiving unearned holder rewards.
- **Taxed transfer deduplication & upgrade persistence** (`Token.mo`): Prevents double-charging on timestamped retries (including across canister upgrades).
- **Pool deposit/withdraw rollback preservation & team-fee accounting** (`Indexer.mo`): Prevents stranded pool funds from being overwritten across tokens/stages and ensures manual/uncertain-withdraw team fees are reserved.
- **CMC pending top-up block preservation** (`Indexer.mo`): Prevents `#Processing` responses from overwriting earlier top-up blocks.
- **Canonical account hashing** (`AccountUtils.mo`): Aligns `accountHash` with `accountEq` for consistent `HashMap` lookups.

### Low-Probability Edge-Case & Telemetry Hardening
- **Dust-balance `swap(#ICPToICG, 0)` (`40,000` e8s)** (`SwapValidation.mo`): Only affects dust-level ICP balances (`0.0004 ICP`), avoiding `0.0002 ICP` in wasted approval fees.
- **Exemption change mid-partial-buy** (`Token.mo`): Requires an admin exemption change in the exact window between a successful tax leg and a failed recipient leg.
- **CMC retry completion metrics** (`Indexer.mo`): Updates `cycle_topup_count` and `last_topup_timestamp` telemetry only; does not affect cycle balances.
- **Oversized (>64-byte) memo pre-validation** (`Token.mo`): Standard wallets/frontends enforce memo limits, so this only guards against malformed raw canister calls.
