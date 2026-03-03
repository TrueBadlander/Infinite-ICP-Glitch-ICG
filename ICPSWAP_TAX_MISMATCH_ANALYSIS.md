# ICPSwap Buy-Side Tax Issue Analysis

## The Real Problem

The pool IS registered (`e6j6y-maaaa-aaaar-qb3uq-cai` is in the DEX registry), but there's a **tax accounting mismatch** between ICPSwap and the ICG token tax system.

## How the Tax System Works

### BUY-SIDE TAX (Pool → User)

When a registered DEX calls `icrc1_transfer()`, the ICG token applies a 5% tax:

From [Token.mo](../src/backend/src/Token.mo#L529-L618):

```motoko
// STEP 2: BUY-SIDE TAX - When registered DEX transfers (pool → user)
if (is_registered_dex(caller) and treasury_account != null) {
    // Calculate tax (5% of gross) - deducted from transfer amount
    let tax_gross = calculate_tax(args.amount);       // 5% of amount
    
    // User gets 95% of the amount
    let user_gross = args.amount - tax_gross;
    let user_net = user_gross - transfer_fee;
    
    // Treasury gets 5%
    let tax_net = tax_gross - transfer_fee;
    
    // Execute TWO transfers:
    // 1. Transfer to user (95%)
    // 2. Transfer to treasury (5%)
}
```

**Key Point:** When the pool tries to send `X` ICG, the token contract:
1. Deducts 5% for tax
2. Sends 95% to user (minus fee)
3. Sends 5% to treasury (minus fee)
4. **User receives LESS than the pool intended to send!**

## The ICPSwap Problem

### What ICPSwap Expects

ICPSwap's `depositFromAndSwap` uses this flow:

```
1. Pool calculates swap: "User should get 100 ICG"
2. Pool calls ICG.icrc1_transfer({ to: user, amount: 100_ICG })
3. Pool expects: User gets 100 ICG (minus standard fee)
```

### What Actually Happens

```
1. Pool calculates swap: "User should get 100 ICG"  
2. Pool calls ICG.icrc1_transfer({ to: user, amount: 100_ICG })
3. ICG Token sees: Caller is registered DEX → Apply BUY tax!
4. ICG Token splits the amount:
   - Tax (5%): 5 ICG → Treasury
   - User (95%): 95 ICG → User
5. User receives: 95 ICG (NOT 100!)
6. Pool's balance shows: -100 ICG sent
7. User's wallet shows: +95 ICG received
8. Missing 5 ICG: Sent to treasury as tax
```

## Evidence from Diagnostic

The diagnostic showed:

```
treasury_account = opt record {
  owner = principal "udbuc-haaaa-aaaap-qqgkq-cai";  // Indexer canister
  subaccount = null;
}
```

- ✅ Treasury IS set (to indexer canister)
- ✅ Pool IS registered as DEX
- ✅ Bot blocking IS enabled
- ⚠️ **Therefore: BUY-SIDE TAX IS ACTIVE**

## Where the Tokens Go

The "missing" 5% isn't stuck in the pool - it's being sent to the treasury account:

1. **User receives:** 95% of swap output (after tax)
2. **Treasury receives:** 5% of swap output (tax collection)
3. **Pool balance:** Correctly debited full amount

**The tokens are NOT stuck - they're being collected as tax!**

## The Real Issue

You're seeing:
- ✅ Swap quote shows: "You'll get 100 ICG"
- ✅ Swap executes successfully
- ❌ You received: Only 95 ICG
- ❓ Where's the other 5%? → **In the treasury account**

This is **working as designed** according to the ICG tax system, but ICPSwap doesn't accounting for this tax when showing quotes or executing swaps.

## Solutions

### Solution 1: Exempt ICPSwap Pool from BUY-SIDE Tax (Recommended)

Make the pool transfer directly to users without tax deduction by using the indexer account exemption logic.

**Problem with current code:** The exemption only applies if the recipient OR sender is the indexer account. The pool is neither!

```motoko
private func should_skip_tax_for_dex_transfer(args : ICRC1.TransferArgs, caller : Principal) : Bool {
    switch (indexer_account) {
      case (?idx) {
        // Skip tax if recipient is indexer account
        if (accounts_equal(args.to, idx)) {
          return true;
        };
        // Skip tax if sender is indexer account  
        let sender_account : ICRC1.Account = {
          owner = caller;
          subaccount = args.from_subaccount;
        };
        if (accounts_equal(sender_account, idx)) {
          return true;
        };
      };
      case (null) {};
    };
    false;
}
```

**Fix:** Modify the tax logic to skip BUY-SIDE tax for ALL registered DEXes when transferring to regular users:

```motoko
// In icrc1_transfer, change line 539:
if (should_skip_tax_for_dex_transfer(args, caller)) {
  return await plain_transfer(caller, args);
};

// Add check: Skip DEX-to-user transfers (only apply tax on DEX-to-DEX or indexer)
if (not is_registered_dex(args.to.owner) and not is_indexer_account_match(args.to)) {
  // This is a DEX → regular user transfer, skip tax
  return await plain_transfer(caller, args);
};
```

This would make pool withdrawals tax-free, which is what ICPSwap expects.

### Solution 2: Remove Treasury to Disable All Tax

Temporarily disable tax collection:

```bash
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai admin_remove_treasury
```

This makes ALL transfers (buy and sell) tax-free.

**Pros:**
- Immediate fix
- ICPSwap works correctly
- No code changes needed

**Cons:**
- Disables the entire tax system
- No tax collection on any swaps

### Solution 3: Update ICPSwap UI to Account for Tax

If you control the ICPSwap frontend, adjust quotes:

```typescript
// When showing swap quote to user
const rawQuote = await pool.quote({ amountIn, zeroForOne: true });
const afterTax = rawQuote * 0.95;  // Account for 5% buy tax
display(`You'll receive: ${afterTax} ICG`);
```

**Pros:**
- Keeps tax system active
- Accurate user expectations

**Cons:**
- Requires frontend changes
- Users still pay 5% tax on buys

## Recommended Actions

1. **Verify the tax is being collected:**
   ```bash
   # Check treasury (indexer) balance
   dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai icrc1_balance_of \
     '(record { owner = principal "udbuc-haaaa-aaaap-qqgkq-cai"; subaccount = null })'
   ```

2. **Check if you have tokens in the pool:**
   ```bash
   dfx canister --network ic call e6j6y-maaaa-aaaar-qb3uq-cai \
     getUserUnusedBalance '(principal "YOUR_PRINCIPAL")'
   ```

3. **Decide on tax strategy:**
   - Keep tax active: Update code to exempt pool→user transfers
   - Disable tax: Run `admin_remove_treasury`
   - Live with it: Accept 5% tax on all buys

## Testing Commands

```bash
# Check a swap transaction to see the tax split
# 1. Do a small test swap (10 ICP)
# 2. Check received ICG amount
# 3. Compare to expected (should be 95% of quote)

# Verify treasury is receiving tax
dfx canister --network ic call chgyj-pyaaa-aaaap-qruaa-cai \
  icrc1_balance_of '(record { 
    owner = principal "udbuc-haaaa-aaaap-qqgkq-cai"; 
    subaccount = null 
  })'
```

## Summary

| Issue | Status |
|-------|--------|
| Pool registered? | ✅ Yes |
| Treasury set? | ✅ Yes (indexer) |
| Tokens stuck? | ❌ No, sent to treasury |
| BUY tax active? | ✅ Yes (5%) |
| Expected behavior? | ⚠️ Depends on tax strategy |

**The tokens are not stuck - they're being correctly routed to the treasury as designed by the tax system. The issue is that ICPSwap doesn't account for this 5% tax in their swap calculations.**
