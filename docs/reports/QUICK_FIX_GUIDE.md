# ICPSwap Issue: Quick Diagnostic & Fix Guide

## TL;DR

Your tokens are likely **not stuck** - they were sent to the treasury as part of the 5% buy-side tax. The ICG token has a tax system that ICPSwap doesn't account for.

## Quick Check

Run this to see if you have stuck tokens or if it's a tax issue:

```bash
./scripts/check_swap_balance.sh $(dfx identity get-principal)
```

Replace with your actual principal if needed.

## What's Happening

### The Tax System

ICG token has a 5% tax on buys (pool → user transfers):

```
You swap 10 ICP for ICG
↓
Pool calculates: "User gets 1000 ICG"
↓
Pool calls: ICG.transfer(user, 1000 ICG)
↓
ICG Token applies tax:
  - User receives: 950 ICG (95%)
  - Treasury receives: 50 ICG (5%)
↓
Result: You get 950 ICG, not 1000
```

### Pool Registration Status

✅ **Pool IS registered** in DEX registry  
✅ **Treasury IS set** (indexer canister)  
✅ **Tax IS active** (5% on buys)  
✅ **Bot blocking IS enabled**

## Solutions

### Option 1: Disable All Tax (Quickest)

Disable tax collection entirely:

```bash
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
  admin_remove_treasury \
  --identity YOUR_ADMIN_IDENTITY
```

**Effect:**
- ✅ All swaps work 1:1 (no tax deduction)
- ❌ No tax collection on any swaps
- ✅ ICPSwap quotes match actual received amounts

**Re-enable later:**
```bash
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
  admin_set_treasury '(record { 
    owner = principal "udbuc-haaaa-aaaap-qqgkq-cai"; 
    subaccount = null 
  })'
```

### Option 2: Modify Token Contract (Permanent Fix)

Update [Token.mo](src/backend/src/Token.mo#L537) to exempt pool→user transfers from tax.

**Current code (line 537-540):**
```motoko
// Check if recipient is also a DEX or the caller itself (internal operations)
// Only tax when transferring to actual user accounts, not DEX-to-DEX transfers
if (is_registered_dex(args.to.owner) or args.to.owner == caller) {
  return await plain_transfer(caller, args);
};
```

**Add this BEFORE the tax logic (after line 533):**
```motoko
// Skip tax for ALL DEX→user transfers (ICPSwap compatibility)
// Apply tax only on user→DEX transfers (sell-side)
if (is_registered_dex(caller) and not is_registered_dex(args.to.owner)) {
  // This is a DEX sending to a regular user (withdraw from swap)
  // Skip buy-side tax to match ICPSwap expectations
  return await plain_transfer(caller, args);
};
```

**Effect:**
- ✅ BUY-SIDE: No tax (pool → user)
- ✅ SELL-SIDE: Still taxed (user → pool)
- ✅ ICPSwap works correctly
- ✅ Sell-side tax still collected

**Deploy:**
```bash
dfx deploy icg --network ic
```

### Option 3: Live With It

Accept that users receive 95% of quoted amounts:

- Pool quote shows: 1000 ICG
- User actually gets: 950 ICG
- Treasury receives: 50 ICG

The math works out, just not intuitive from user perspective.

## Recovering Stuck Tokens (If Any)

If you have tokens actually stuck in the pool's internal balance:

```bash
# 1. Check balance
dfx canister --network ic call e6j6y-maaaa-aaaar-qb3uq-cai \
  getUserUnusedBalance "(principal \"$(dfx identity get-principal)\")"

# 2. If balance1 > 0, withdraw:
dfx canister --network ic call e6j6y-maaaa-aaaar-qb3uq-cai \
  withdraw '(record {
    fee = 10000 : nat;
    token = "chgyj-pyaaa-aaaap-qruaa-cai";
    amount = YOUR_BALANCE_HERE : nat;
  })'
```

## Diagnostics Run

All diagnostic scripts are in `scripts/`:

```bash
# Full config check
./scripts/check_icg_config.sh

# Check for stuck tokens (pass your principal)
./scripts/check_swap_balance.sh $(dfx identity get-principal)

# Register pool (if needed - but it's already registered)
./scripts/fix_icpswap_registration.sh
```

## Key Files

| File | Purpose |
|------|---------|
| [ICPSWAP_TAX_MISMATCH_ANALYSIS.md](ICPSWAP_TAX_MISMATCH_ANALYSIS.md) | Detailed explanation |
| [ICPSWAP_STUCK_TOKENS_FIX.md](ICPSWAP_STUCK_TOKENS_FIX.md) | Original analysis |
| [BOT_TRAP_ANALYSIS.md](BOT_TRAP_ANALYSIS.md) | Tax system design |
| [Token.mo](src/backend/src/Token.mo) | Token implementation |

## Canister IDs

| Canister | Principal | Purpose |
|----------|-----------|---------|
| ICG Token | `chgyj-pyaaa-aaaap-qruaa-cai` | Main token |
| ICPSwap Pool | `e6j6y-maaaa-aaaar-qb3uq-cai` | ICP/ICG pool |
| Indexer (Treasury) | `udbuc-haaaa-aaaap-qqgkq-cai` | Tax recipient |

## Recommended Action

1. **Run diagnostic:**
   ```bash
   ./scripts/check_swap_balance.sh $(dfx identity get-principal)
   ```

2. **Based on results:**
   - **No stuck tokens?** → It's the tax. Choose Option 1 or 2 above.
   - **Have stuck tokens?** → Use the recovery commands above.

3. **Quick fix for testing:**
   ```bash
   # Disable tax temporarily
   dfx canister call chgyj-pyaaa-aaaap-qruaa-cai admin_remove_treasury --network ic
   
   # Try swap again
   # Should now work 1:1
   ```

## Summary

| Status | Finding |
|--------|---------|
| Pool registered? | ✅ Yes |
| Tokens stuck? | ❌ Probably not |
| Tax active? | ✅ Yes (5%) |
| Issue? | ⚠️ ICPSwap doesn't account for tax |
| Fix? | Remove treasury OR modify token contract |

**Bottom line:** The 5% isn't "stuck" - it's being sent to the treasury. ICPSwap just doesn't show this to users.
