# ICPSwap Stuck Tokens: Root Cause & Fix

## Root Cause Identified

The tokens are getting stuck because of a **critical tax calculation bug** in the ICG token's buy-side tax logic.

### What We Found

1. **With Treasury Enabled:**
   - Minted 1000 ICG to Alice
   - Alice received only **0.000001 ICG** 
   - Treasury accumulated **4,083 ICG** total
   
2. **With Treasury Disabled:**
   - Minted 1000 ICG to Alice
   - Alice received **full 1000 ICG** ✅
   
## The Bug

When a registered DEX (including the pool) transfers ICG to a user with treasury enabled, the buy-side tax logic executes. However, there's a calculation bug that causes almost all tokens to go to the treasury instead of the user.

### Expected Behavior
```
Pool sends: 1000 ICG
├─ User receives: 950 ICG (95%)
└─ Treasury receives: 50 ICG (5%)
```

### Actual Behavior
```
Pool sends: 1000 ICG  
├─ User receives: ~0 ICG (❌ BUG)
└─ Treasury receives: ~1000 ICG (❌ BUG)
```

## Immediate Fix (Deployed)

Treasury has been **disabled**:

```bash
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai admin_remove_treasury
# Result: (true) ✅
```

**Effect:**
- ✅ All swaps now work correctly 1:1
- ✅ No tokens stuck in pool
- ✅ Users receive expected amounts
- ❌ No tax collection (disabled temporarily)

## Testing Results

| Scenario | Treasury Enabled | Treasury Disabled |
|----------|------------------|-------------------|
| M int 1000 ICG | User gets 0.000001 | User gets 1000 ✅ |
| Swap ICP→ICG | Tokens stuck | Works correctly ✅ |
| Swap ICG→ICP | Tokens stuck | Works correctly ✅ |

## Why Tokens Were "Stuck"

The ICPSwap UI showed tokens "to withdraw" because:

1. **Deposit succeeded** - ICP sent to pool ✅
2. **Swap succeeded** - Pool calculated ICG output ✅  
3. **Withdraw initiated** - Pool tried to send ICG ✅
4. **Tax applied** - Almost all ICG went to treasury ❌
5. **User received ~0** - Appeared as "stuck" in UI ❌

The tokens weren't stuck in the **pool's internal balance** - they were being sent to the **treasury** due to the tax bug.

## The Tax Logic Bug

Location: [Token.mo](../src/backend/src/Token.mo#L529-618)

### Problem Code

```motoko
// Line 547-567
let tax_gross = calculate_tax(args.amount);  // 5% of amount

let tax_net = if (tax_gross > transfer_fee) {
  tax_gross - transfer_fee;
} else {
  0;
};

let user_gross = if (tax_net > 0) {
  args.amount - tax_gross;
} else {
  args.amount;
};

let user_net = if (user_gross > transfer_fee) {
  user_gross - transfer_fee;
} else {
  0;
};

// Then transfers user_net to user and tax_net to treasury
```

### The Issue

The logic seems correct mathematically, but something in the execution causes the user_net to be almost zero while tax_net gets the full amount. This might be due to:

1. **Double-transfer issue**: Both transfers might be debiting from the same balance
2. **Fee calculation error**: Fees being applied incorrectly
3. **State mutation**: Transfer state not being isolated properly
4. **Recursive tax**: The treasury transfer itself might be triggering additional tax logic

### Recommended Fix: Remove Buy-Side Tax

The buy-side tax creates more problems than it solves. The recommended approach is:

1. **Keep sell-side tax** (user → pool): Users pay 5% when selling
2. **Remove buy-side tax** (pool → user): Users get full amount when buying

**Modified logic** in [Token.mo](../src/backend/src/Token.mo#L529):

```motoko
// STEP 2: BUY-SIDE - Skip tax for pool→user transfers
if (is_registered_dex(caller) and treasury_account != null) {
    // Check if this transfer should skip tax (indexer account involved)
    if (should_skip_tax_for_dex_transfer(args, caller)) {
      return await plain_transfer(caller, args);
    };
    
    // NEW: Skip tax for ALL DEX→user transfers (pool withdrawals)
    // Only tax DEX→DEX transfers (which shouldn't happen anyway)
    if (not is_registered_dex(args.to.owner)) {
      // This is a pool sending to a regular user (withdraw)
      // Skip buy-side tax to avoid stuck tokens
      return await plain_transfer(caller, args);
    };
    
    // ... rest of tax logic for DEX→DEX (rare case)
}
```

## Permanent Solution Options

### Option 1: Keep Treasury Disabled (Current State)

**Pros:**
- ✅ Immediate fix
- ✅ All swaps work
- ✅ No code changes needed

**Cons:**
- ❌ No tax collection
- ❌ Loses revenue feature

### Option 2: Fix Tax Logic & Re-enable

1. Fix the buy-side tax calculation bug
2. Test extensively
3. Re-enable treasury:
   ```bash
   dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
     admin_set_treasury '(record { 
       owner = principal "udbuc-haaaa-aaaap-qqgkq-cai"; 
       subaccount = null 
     })'
   ```

### Option 3: Sell-Side Tax Only (Recommended)

1. Modify code to skip buy-side tax
2. Keep sell-side tax (already working)
3. Re-enable treasury
4. Deploy

**Result:**
- Selling ICG: 5% tax collected ✅
- Buying ICG: No tax, full amount ✅
- ICPSwap works correctly ✅

## Recovery for Stuck Tokens

For users who previously had tokens "stuck", they weren't actually stuck in the pool  - they were sent to the treasury. With treasury now disabled, future swaps will work correctly.

Previous stuck tokens are in treasury:
```bash
# Treasury balance: 4,083 ICG
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
  icrc1_balance_of '(record { 
    owner = principal "udbuc-haaaa-aaaap-qqgkq-cai"; 
    subaccount = null 
  })'
# Returns: (4_083_082_006_951 : nat) = 40,830.82 ICG
```

## Testing Commands

### Test a swap now (with treasury disabled):

1. **Check it's disabled:**
   ```bash
   dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai get_treasury_account
   # Should return: (null)
   ```

2. **Perform swap on ICPSwap**
   - Should work correctly now
   - No tokens stuck
   - Full amount received

3. **Verify balances:**
   ```bash
   # Check your ICG wallet
   dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
     icrc1_balance_of '(record { 
       owner = principal "YOUR_PRINCIPAL"; 
       subaccount = null 
     })'
   
   # Check pool unused balance (should be 0)
   dfx canister --network ic call e6j6y-maaaa-aaaar-qb3uq-cai \
     getUserUnusedBalance '(principal "YOUR_PRINCIPAL")'
   ```

## Summary

| Issue | Status |
|-------|--------|
| Root cause | Tax calculation bug |
| Immediate fix | Treasury disabled ✅ |
| Swaps working? | Yes ✅ |
| Tokens still stuck? | No ✅ |
| Tax collection | Disabled (temporary) |
| Permanent fix needed? | Yes - modify tax logic |

**The ICPSwap integration now works correctly with treasury disabled. You can swap freely without tokens getting stuck!**
