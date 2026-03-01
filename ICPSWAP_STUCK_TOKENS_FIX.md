# ICPSwap Integration Issue: Token Stuck Analysis & Fix

## Issue Summary

**Problem:** When swapping ICP → ICG on ICPSwap, the swap appears successful but the ICG tokens are stuck in the pool and cannot be withdrawn to the user's wallet.

**Root Cause:** The ICPSwap pool canister (`e6j6y-maaaa-aaaar-qb3uq-cai`) is not registered in the ICG token's DEX registry, causing the pool to be blocked when attempting to transfer ICG tokens to users.

## Technical Analysis

### How ICPSwap ICRC1 Workflow Works

Since ICG is an ICRC1 token (not ICRC2), ICPSwap uses a 4-step workflow:

```
1. User → icrc1_transfer(ICP to pool subaccount)      ✅ Succeeds
2. User → pool.deposit(ICP)                           ✅ Succeeds
3. User → pool.swap(ICP → ICG)                        ✅ Succeeds (internal)
4. User → pool.withdraw(ICG)                          ❌ FAILS HERE
   └─ Pool → ICG.icrc1_transfer(to: user)             ❌ BLOCKED
```

### Why Steps 1-3 Succeed But Step 4 Fails

**Steps 1-3:** User is the caller
- `is_canister_principal(caller)` = `false` (user principal)
- No bot blocking triggered ✅

**Step 4:** Pool is the caller
- Pool calls `ICG.icrc1_transfer()` to send ICG to user
- `is_canister_principal(pool)` = `true` (canister principal)
- `is_registered_dex(pool)` = `false` (not in registry)
- **Result:** `D.trap("Canister transfers not permitted")`

### ICG Token Bot Protection

From `Token.mo` line 524:

```motoko
public shared ({ caller }) func icrc1_transfer(args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    // Bot Blocking - Block canister callers that are not registered DEXes
    if (bot_blocking_enabled and is_canister_principal(caller) and not is_registered_dex(caller)) {
      D.trap("Canister transfers not permitted - caller must be a registered DEX");
    };
    // ...
}
```

**What this does:**
- Blocks ALL canister principals from calling `icrc1_transfer()`
- UNLESS they're registered in the DEX registry via `admin_add_dex()`
- Users (non-canisters) can always transfer normally

## The Fix

### Step 1: Diagnose the Issue

Run the diagnostic script:

```bash
cd /Users/samthetutor/My-Work/Projects/ICG
./scripts/check_icg_config.sh
```

This will show:
- Current DEX registration status
- Tax configuration
- Bot blocking status
- All registered DEXes

### Step 2: Register the ICPSwap Pool

Run the fix script:

```bash
./scripts/fix_icpswap_registration.sh
```

This script will:
1. Check current registration status
2. Register the pool: `e6j6y-maaaa-aaaar-qb3uq-cai`
3. Verify registration succeeded
4. Display updated configuration

**Manual command (if needed):**

```bash
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
  admin_add_dex '(principal "e6j6y-maaaa-aaaar-qb3uq-cai")'
```

### Step 3: Verify Registration

Check that the pool is now registered:

```bash
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
  is_registered_dex_public '(principal "e6j6y-maaaa-aaaar-qb3uq-cai")'
```

Expected output: `(true)`

### Step 4: Recover Stuck Tokens

If you have tokens stuck in the pool's internal balance, you can now withdraw them:

#### Check Your Pool Balance

```bash
dfx canister --network ic call e6j6y-maaaa-aaaar-qb3uq-cai \
  getUserUnusedBalance '(principal "YOUR_PRINCIPAL_HERE")'
```

Expected output:
```
(
  variant {
    ok = record {
      balance0 = 0 : nat;      # ICP balance
      balance1 = 12345 : nat;  # ICG balance (stuck tokens)
    }
  },
)
```

#### Withdraw Stuck ICG

```bash
# Replace amounts with your actual balance from above
dfx canister --network ic call e6j6y-maaaa-aaaar-qb3uq-cai \
  withdraw '(
    record {
      fee = 10000 : nat;
      token = "chgyj-pyaaa-aaaap-qruaa-cai";
      amount = 12345 : nat;
    }
  )' \
  --identity YOUR_IDENTITY
```

This should now succeed because the pool is registered! ✅

## Prevention

### For Future Pool Creation

When creating new pools for ICG token, **always** register the pool immediately:

```bash
# After pool creation
POOL_ID="your-new-pool-id"

dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
  admin_add_dex "(principal \"$POOL_ID\")"
```

### ICG Token Admin Functions

**Register DEX:**
```bash
dfx canister call icg admin_add_dex '(principal "POOL_ID")'
```

**Unregister DEX:**
```bash
dfx canister call icg admin_remove_dex '(principal "POOL_ID")'
```

**Check Registration:**
```bash
dfx canister call icg is_registered_dex_public '(principal "POOL_ID")'
```

**List All DEXes:**
```bash
dfx canister call icg get_registered_dexes '()'
```

**Disable Bot Blocking (for testing only):**
```bash
dfx canister call icg admin_set_bot_blocking '(false)'
```

## Related Files

- **Token Implementation:** [src/backend/src/Token.mo](../src/backend/src/Token.mo)
  - Line 524: Bot blocking logic
  - Line 865: `admin_add_dex()` function
  - Line 877: `admin_remove_dex()` function

- **Analysis Documents:**
  - [BOT_TRAP_ANALYSIS.md](../BOT_TRAP_ANALYSIS.md) - Explains the bot protection system
  - [SWAP_FAILURE_ANALYSIS.md](../SWAP_FAILURE_ANALYSIS.md) - Details ICRC1 workflow issues

- **Configuration:**
  - [canister_ids.json](../canister_ids.json) - Canister IDs


## Canister IDs Reference

| Canister | ID | Note |
|----------|----|----- |
| ICG Token | `chgyj-pyaaa-aaaap-qruaa-cai` | Main token contract |
| ICPSwap Pool | `e6j6y-maaaa-aaaar-qb3uq-cai` | ICP/ICG pool |
| Indexer | `udbuc-haaaa-aaaap-qqgkq-cai` | Reward distributor |
| ZOLO Token | `koush-diaaa-aaaap-qrksq-cai` | Alternative token |

## Testing After Fix

1. **Test a Small Swap:**
   ```bash
   # Approve ICP
   dfx canister call ryjl3-tyaaa-aaaaa-aaaba-cai icrc2_approve \
     '(record { 
       spender = record { 
         owner = principal "e6j6y-maaaa-aaaar-qb3uq-cai"; 
         subaccount = null 
       }; 
       amount = 10000000 : nat 
     })'
   
   # Try depositFromAndSwap (ICRC2) or manual 4-step workflow
   ```

2. **Verify Withdrawal:**
   ```bash
   # Check your ICG balance after swap
   dfx canister call chgyj-pyaaa-aaaap-qruaa-cai icrc1_balance_of \
     '(record { owner = principal "YOUR_PRINCIPAL"; subaccount = null })'
   ```

3. **Check No Stuck Tokens:**
   ```bash
   dfx canister call e6j6y-maaaa-aaaar-qb3uq-cai \
     getUserUnusedBalance '(principal "YOUR_PRINCIPAL")'
   ```

Expected: Both balances should be 0 after successful withdrawal.

## Summary

✅ **Diagnosis:** Pool not registered in DEX registry  
✅ **Fix:** Run `./scripts/fix_icpswap_registration.sh`  
✅ **Recovery:** Use `pool.withdraw()` to retrieve stuck tokens  
✅ **Prevention:** Always register pools immediately after creation  

The fix is simple but critical - without registration, the pool cannot withdraw ICG to users!
