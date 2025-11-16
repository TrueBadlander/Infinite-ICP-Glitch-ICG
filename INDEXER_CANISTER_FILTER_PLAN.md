# Implementation Plan: Filter Canister Principals from Rewards

## Overview
Filter out all canister principals from receiving rewards in Indexer.mo. Only allow normal user principal addresses to receive rewards.

## Background
Currently, `should_track_account` only filters out specific canisters (indexer, pool, dex). We need to filter out ALL canister principals to ensure only user principals receive rewards.

## How Canister Principals are Identified
In Internet Computer:
- **User principals**: Blob size ≤ 28 bytes
- **Canister principals**: Blob size = 29 bytes

The most reliable way to identify a canister principal is to check if `Principal.toBlob(p).size() == 29`.

## Implementation Steps

### 1. Add Helper Function to Detect Canister Principals
**Location**: After `should_track_account` function (around line 1618)

Add a new helper function:
```motoko
// Check if a principal is a canister principal
// Canister principals have a blob size of exactly 29 bytes
// User principals have blob size <= 28 bytes
private func is_canister_principal(p : Principal) : Bool {
  let blob = Principal.toBlob(p);
  blob.size() == 29
};
```

### 2. Update `should_track_account` Function
**Location**: Lines 1597-1618

Modify the function to:
1. Keep existing logic (filter indexer, pool, dex canisters)
2. Add canister principal check to filter out ALL canister principals
3. Return `false` if the principal is a canister

**Updated function**:
```motoko
private func should_track_account(account : Account) : Bool {
  // Filter out indexer canister itself
  if (account.owner == Principal.fromActor(this)) {
    return false;
  };
  
  // Filter out all canister principals (blob size = 29 bytes)
  if (is_canister_principal(account.owner)) {
    return false;
  };
  
  // Keep existing specific canister filters for clarity/logging
  switch (pool_canister_id) {
    case (?pool) {
      if (account.owner == pool) {
        return false;
      };
    };
    case (null) {};
  };
  switch (dex_canister_id) {
    case (?dex) {
      if (account.owner == dex) {
        return false;
      };
    };
    case (null) {};
  };
  
  // Allow user principals (blob size <= 28 bytes)
  true;
};
```

### 3. Verification Points
The `should_track_account` function is already used in all critical reward distribution locations:

1. ✅ **`get_rewards_preview`** (line 1547) - Already uses `should_track_account`
2. ✅ **`distribute_rewards_impl`** (line 1736) - Already uses `should_track_account`
3. ✅ **`purge_untracked_balances`** (line 1623) - Already uses `should_track_account`
4. ✅ **`status()` query** (line 1430) - Already uses `should_track_account`
5. ✅ **`addUnique`** (line 1583) - Already uses `should_track_account`

**No additional changes needed** - the filtering will automatically apply to all reward distribution logic.

### 4. Testing Considerations

1. **Verify canister filtering works**:
   - Test with user principals (should pass)
   - Test with canister principals (should be filtered out)
   - Test with indexer/pool/dex canisters (should still be filtered)

2. **Verify reward distribution**:
   - Only user principals should appear in `get_rewards_preview`
   - Only user principals should receive rewards in `distribute_rewards`
   - Canister principals should not be counted in `calculate_total_user_balances`

3. **Verify balance sync**:
   - Canister accounts should be removed from balance tracking
   - `purge_untracked_balances` should remove existing canister accounts

## Code Changes Summary

**Files to modify**:
- `src/backend/src/Indexer.mo`

**Changes**:
1. Add `is_canister_principal` helper function (~5 lines)
2. Update `should_track_account` function (~15 lines modified)

**Total lines changed**: ~20 lines

## Backward Compatibility
✅ **Fully backward compatible**:
- Existing specific canister filters (pool, dex) remain for clarity
- All existing functions continue to work
- No API changes
- No breaking changes to reward distribution logic

## Benefits
1. ✅ Prevents ALL canisters from receiving rewards (not just specific ones)
2. ✅ Only user principals can receive rewards
3. ✅ Automatic filtering in all reward distribution flows
4. ✅ Simple, reliable detection method (blob size check)
5. ✅ Maintains existing specific canister filters for logging/debugging

## Notes
- The blob size check (29 bytes) is the standard way to identify canister principals in IC
- This approach is more robust than maintaining a blacklist of specific canisters
- User principals will continue to work normally (blob size ≤ 28 bytes)

