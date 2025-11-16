# Tax Exemption Bidirectional Implementation

## Overview
Updated the tax exemption feature to work in BOTH directions:
1. **tICP → ICG**: When pool sends ICG tokens TO indexer account
2. **ICG → tICP**: When indexer sends ICG tokens TO pool (via DEX swap)

## Changes Made

### 1. Updated `should_skip_tax_for_dex_transfer()` (lines 351-371)
**Before**: Only checked if recipient is indexer account
```motoko
if (accounts_equal(args.to, idx)) {
  return true;
};
```

**After**: Checks both recipient AND sender
```motoko
// Skip tax if recipient is indexer account (pool sends TO indexer)
if (accounts_equal(args.to, idx)) {
  return true;
};
// Skip tax if sender is indexer account (indexer sends TO pool)
let sender_account : ICRC1.Account = {
  owner = caller;
  subaccount = args.from_subaccount;
};
if (accounts_equal(sender_account, idx)) {
  return true;
};
```

### 2. Updated `should_skip_tax_for_dex_transfer_from()` (lines 373-387)
**Before**: Only checked if recipient is indexer account
```motoko
if (accounts_equal(args.to, idx)) {
  return true;
};
```

**After**: Checks both recipient AND sender
```motoko
// Skip tax if recipient is indexer account (pool sends TO indexer)
if (accounts_equal(args.to, idx)) {
  return true;
};
// Skip tax if sender is indexer account (indexer sends TO pool)
if (accounts_equal(args.from, idx)) {
  return true;
};
```

### 3. Updated function call (line 523)
Changed from:
```motoko
if (should_skip_tax_for_dex_transfer(args)) {
```

To:
```motoko
if (should_skip_tax_for_dex_transfer(args, caller)) {
```

## How It Works

### Direction 1: tICP → ICG Swap (Pool sends TO indexer)
- Pool swaps tICP for ICG
- Pool calls `icrc2_transfer_from()` to send ICG TO indexer account
- `args.to == indexer_account` → Tax SKIPPED ✓

### Direction 2: ICG → tICP Swap (Indexer sends TO pool)
- Indexer swaps ICG for tICP
- Indexer approves pool to spend ICG
- Pool calls `icrc2_transfer_from()` to take ICG FROM indexer account
- `args.from == indexer_account` → Tax SKIPPED ✓

## Testing

### Test 1: ICG → tICP Swap (Should Skip Tax)
```bash
# Get initial balances
INDEXER_ICG_BEFORE=$(...)
TREASURY_ICG_BEFORE=$(...)

# Perform ICG → tICP swap
dfx canister call indexer swap "(variant { ICGToICP }, 100000000000 : nat)"

# Check balances after
INDEXER_ICG_AFTER=$(...)
TREASURY_ICG_AFTER=$(...)

# Verify tax was NOT collected
# Treasury should NOT increase (or increase only by fees)
# Indexer should have more ICG remaining (not deducted 5% tax)
```

### Test 2: tICP → ICG Swap (Should Skip Tax)
```bash
# Same as before - this should already work
# Verify tax is still skipped
```

## Expected Results

### Before Fix:
- tICP → ICG: Tax SKIPPED ✓
- ICG → tICP: Tax APPLIED ✗ (treasury increased)

### After Fix:
- tICP → ICG: Tax SKIPPED ✓
- ICG → tICP: Tax SKIPPED ✓ (treasury should NOT increase)

## Files Modified
- `src/backend/src/Token.mo`
  - Lines 351-371: `should_skip_tax_for_dex_transfer()`
  - Lines 373-387: `should_skip_tax_for_dex_transfer_from()`
  - Line 523: Function call update

