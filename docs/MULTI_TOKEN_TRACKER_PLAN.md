# Multi-Token Balance Tracker Canister - Implementation Plan

## Overview

A new canister that syncs and stores token balances from multiple ICRC-1/ICRC-4 token canisters, allowing users to query token holders for any tracked token via a frontend interface.

## 🚀 Key Architecture: Per-Token Timers

**This implementation uses independent timers for each token**, providing:
- ✅ **Parallel syncing** - Tokens sync concurrently, not sequentially
- ✅ **Independent intervals** - Each token can have its own sync frequency
- ✅ **Fault isolation** - One token's failure doesn't affect others
- ✅ **Better scalability** - No global sync bottleneck
- ✅ **Granular control** - Pause/resume individual tokens

This is a significant improvement over a global timer approach!

## Core Features

### 1. Multi-Token Support
- Track balances for multiple token canisters simultaneously
- Each token maintains its own sync state (last processed index)
- Independent balance tracking per token

### 2. Continuous Syncing (Per-Token Timers)
- **Independent timer per token** - Each token has its own sync timer
- **Parallel syncing** - Tokens sync concurrently, not sequentially
- **Configurable intervals** - Each token can have its own sync frequency
- **Fault isolation** - One token's failure doesn't affect others
- Incremental sync using `get_transactions` API
- Efficient batch balance fetching using `icrc4_balance_of_batch`

### 3. Admin Functions
- `admin_add_token(token_canister: Principal, sync_interval_minutes: ?Nat)` - Add new token to track (with optional custom sync interval)
- `admin_remove_token(token_canister: Principal)` - Remove token from tracking (stops its timer)
- `admin_list_tokens()` - Get list of all tracked tokens
- `admin_reset_token_sync(token_canister: Principal)` - Reset sync for a token
- `admin_set_token_sync_interval(token_canister: Principal, minutes: Nat)` - Set sync interval for a specific token
- `admin_set_default_sync_interval(minutes: Nat)` - Set default sync interval for new tokens

### 4. Query API (Frontend)
- `get_token_holders(token_canister: Principal, min_balance: ?Nat, limit: ?Nat, offset: ?Nat)` - Get holders for a token
- `get_token_stats(token_canister: Principal)` - Get token statistics (total holders, total supply, etc.)
- `get_all_tracked_tokens()` - Get list of all tracked tokens with metadata

## Data Structures

### Stable State
```motoko
stable var owner : Principal;
stable var default_sync_interval_minutes : Nat = 3; // Default for new tokens
stable var default_max_per_tick : Nat = 500; // Default transactions per sync

// Per-token configuration
stable var token_configs : [(Principal, TokenConfig)] = [];
type TokenConfig = {
  sync_interval_minutes: Nat;  // Sync frequency for this token
  max_per_tick: Nat;            // Max transactions to process per sync
  enabled: Bool;                // Can pause syncing without removing
  last_synced_at: Int;         // Timestamp of last successful sync
};

// Per-token sync state
stable var token_sync_states : [(Principal, ?Nat)] = []; // token -> lastProcessedIndex

// Per-token balances
stable var token_balances : [(Principal, [(Account, Nat)])] = []; // token -> [(account, balance)]
```

### Transient State
```motoko
// Balance storage: token -> account -> balance
transient var balances_map : HashMap.HashMap<Principal, HashMap.HashMap<Account, Nat>>;

// Sync state: token -> lastProcessedIndex
transient var sync_states_map : HashMap.HashMap<Principal, ?Nat>;

// Per-token configurations
transient var token_configs_map : HashMap.HashMap<Principal, TokenConfig>;

// Per-token timers - each token has its own independent timer
transient var token_timers : HashMap.HashMap<Principal, Timer.TimerId>;
```

## Architecture

### Per-Token Timer System

**Key Concept**: Each token has its own independent timer that triggers syncing for that specific token only.

```
Token A (1 min interval) ──┐
                           ├──> Sync concurrently
Token B (3 min interval) ──┤    (parallel execution)
                           │
Token C (10 min interval) ─┘
```

**Benefits**:
- **Parallel Execution**: Tokens sync concurrently, not sequentially
- **Independent Intervals**: High-volume tokens can sync more frequently
- **Fault Isolation**: One token's failure doesn't block others
- **Better Resource Usage**: Work distributed over time
- **Granular Control**: Pause/resume individual tokens

### Sync Process (per token)
1. Timer fires for a specific token
2. Get last processed index for that token (or start from 0)
3. Call `token.get_transactions({ start, length })`
4. Extract all touched accounts (from mints, transfers, burns)
5. Batch fetch balances using `icrc4_balance_of_batch`
6. Update in-memory balance map for that token
7. Update last processed index
8. Update last_synced_at timestamp
9. Persist to stable storage
10. Timer automatically schedules next sync based on token's interval

### Query Process
1. User selects token from frontend
2. Frontend calls `get_token_holders(token_canister, min_balance, limit, offset)`
3. Canister:
   - Looks up balances for that token
   - Filters by minimum balance (if provided)
   - Sorts by balance (descending)
   - Applies pagination (limit/offset)
   - Returns formatted results

## API Specification

### Admin Functions

#### `admin_add_token(token_canister: Principal, sync_interval_minutes: ?Nat) : async Result<(), Text>`
- Adds a new token to the tracking list
- Initializes sync state (lastProcessedIndex = null)
- Uses provided interval or default_sync_interval_minutes
- **Starts independent timer for this token immediately**
- Timer callback syncs only this token
- Returns error if token already tracked or invalid

#### `admin_remove_token(token_canister: Principal) : async Result<(), Text>`
- **Stops and cancels the token's timer**
- Removes token from tracking
- Clears all balance data for that token
- Returns error if token not found

#### `admin_set_token_sync_interval(token_canister: Principal, minutes: Nat) : async Result<(), Text>`
- Updates sync interval for a specific token
- **Restarts the token's timer with new interval**
- Returns error if token not found

#### `admin_list_tokens() : async [Principal]`
- Returns list of all tracked token canister IDs

#### `admin_reset_token_sync(token_canister: Principal) : async Result<(), Text>`
- Resets lastProcessedIndex to null for a token
- Forces full re-sync from beginning
- Useful for fixing sync issues

#### `admin_set_default_sync_interval(minutes: Nat) : async ()`
- Sets default sync interval for **new tokens** (doesn't affect existing tokens)
- Default: 3 minutes
- Existing tokens keep their individual intervals

#### `admin_pause_token_sync(token_canister: Principal) : async Result<(), Text>`
- Pauses syncing for a specific token (stops timer, keeps data)
- Token can be resumed later
- Returns error if token not found

#### `admin_resume_token_sync(token_canister: Principal) : async Result<(), Text>`
- Resumes syncing for a paused token (restarts timer)
- Returns error if token not found or already running

### Query Functions (Public)

#### `get_token_holders(token_canister: Principal, min_balance: ?Nat, limit: ?Nat, offset: ?Nat) : async Result<TokenHoldersResponse, Text>`
```motoko
type TokenHoldersResponse = {
  token_canister: Principal;
  total_holders: Nat;
  holders: [{
    account: Account;
    balance: Nat;
    balance_formatted: Text; // Human-readable (e.g., "1000.5")
  }];
  pagination: {
    limit: Nat;
    offset: Nat;
    has_more: Bool;
  };
};
```

#### `get_token_stats(token_canister: Principal) : async Result<TokenStats, Text>`
```motoko
type TokenStats = {
  token_canister: Principal;
  total_holders: Nat;
  total_supply: Nat; // Sum of all balances
  last_synced_at: Int; // Timestamp
  last_processed_index: ?Nat;
  sync_interval_minutes: Nat; // This token's sync interval
  sync_status: Text; // "syncing", "up_to_date", "paused", "error"
  timer_running: Bool; // Whether timer is active
};
```

#### `get_all_tracked_tokens() : async [TrackedTokenInfo]`
```motoko
type TrackedTokenInfo = {
  token_canister: Principal;
  total_holders: Nat;
  last_synced_at: Int;
  sync_interval_minutes: Nat;
  sync_status: Text; // "syncing", "up_to_date", "paused", "error"
  timer_running: Bool;
};
```

## Implementation Details

### File Structure
```
src/backend/src/
  ├── TokenTracker.mo          # Main canister
  ├── Types.mo                 # Shared types (if needed)
  └── utils/
      └── AccountUtils.mo      # Account hashing/equality (reuse from Indexer)
```

### Key Functions

#### `sync_token(token: Principal) : async ()`
- Per-token sync logic (similar to Indexer's `step()`)
- Called by the token's individual timer callback
- Gets token config (max_per_tick) from token_configs_map
- Handles errors gracefully (token not found, API not available)
- Updates sync state and last_synced_at on success
- Logs errors but doesn't throw (allows timer to continue)

#### `start_token_timer(token: Principal) : ()`
- Creates a recurring timer for a specific token
- Timer callback: `func() : async () { await sync_token(token); }`
- Interval from token's config (or default)
- Stores timer ID in token_timers HashMap
- Called when token is added or resumed

#### `stop_token_timer(token: Principal) : ()`
- Cancels and removes timer for a specific token
- Called when token is removed or paused
- Cleans up timer ID from token_timers HashMap

#### `restart_all_timers() : ()`
- Called on canister upgrade/restart
- Rebuilds all timers from stable token_configs
- Ensures continuous syncing after upgrades

### Error Handling
- Token canister not found → Skip with error log
- `get_transactions` not available → Mark token as incompatible
- `icrc4_balance_of_batch` not available → Fall back to individual queries
- Network errors → Retry on next sync cycle

## Frontend Integration

### User Flow
1. User opens app → Frontend calls `get_all_tracked_tokens()`
2. User selects token from dropdown
3. Frontend calls `get_token_holders(token, min_balance, limit, offset)`
4. Display results in table with pagination
5. User can filter by minimum balance
6. User can sort by balance (default: highest first)

### Example Frontend Query
```javascript
// Get top 100 holders with at least 1 token
const holders = await canister.get_token_holders(
  tokenCanisterId,
  { Some: 1_000_000_000 }, // min 1 token (8 decimals)
  { Some: 100 },            // limit 100
  { Some: 0 }               // offset 0
);
```

## Performance Considerations

### Optimization Strategies
1. **Batch Balance Fetching**: Use `icrc4_balance_of_batch` (like Indexer)
2. **Incremental Sync**: Only process new transactions (track lastProcessedIndex)
3. **Parallel Token Sync**: ✅ **Per-token timers enable true parallel syncing**
   - Tokens sync independently and concurrently
   - No sequential bottleneck
   - Each token syncs at its optimal frequency
4. **Efficient Storage**: Use HashMap for O(1) lookups
5. **Pagination**: Limit query results to prevent large responses
6. **Independent Timers**: Each token's sync doesn't block others

### Scalability

**With Per-Token Timers:**
- **100 tokens**: All sync concurrently (not sequentially!)
  - Token A (1 min): Syncs every 1 minute
  - Token B (3 min): Syncs every 3 minutes
  - Token C (10 min): Syncs every 10 minutes
  - **No global bottleneck** - each token operates independently
- **10,000 holders per token**: Efficient with HashMap storage
- **Query Performance**: O(n log n) for sorting, but paginated results keep it fast
- **Timer Overhead**: Minimal - Motoko timers are lightweight
- **Concurrent Syncs**: Multiple tokens can sync simultaneously without interference

## Testing Plan

### Unit Tests
1. Add/remove token functionality
2. Sync logic for single token
3. Balance update correctness
4. Pagination logic

### Integration Tests
1. **Per-token timer independence**: Verify tokens sync concurrently
2. **Different intervals**: Test tokens with different sync frequencies
3. **Timer lifecycle**: Add/remove/pause/resume tokens
4. **Parallel syncing**: Verify multiple tokens sync simultaneously
5. Query API with various filters
6. Error handling (invalid tokens, missing APIs)
7. **Timer persistence**: Verify timers restart after upgrade

### Performance Tests
1. Sync 10 tokens with 1000+ holders each
2. Query response time with 10,000 holders
3. Memory usage with large datasets

## Migration & Upgrade Strategy

### Stable Variables
- All state stored in stable variables
- Automatic migration on upgrade
- Backward compatible data structures

### Upgrade Process
1. Stable variables automatically preserved
2. Transient HashMaps rebuilt from stable snapshots
3. **All per-token timers restarted automatically** via `restart_all_timers()`
4. Each token resumes syncing at its configured interval
5. No data loss - balances and sync states preserved

## Security Considerations

### Access Control
- Admin functions: Owner-only
- Query functions: Public (read-only)
- No sensitive data exposure

### Data Validation
- Validate token canister IDs
- Check token supports required APIs before adding
- Sanitize query parameters (limit, offset)

## Future Enhancements

1. **Token Metadata**: Store token name, symbol, decimals
2. **Historical Balances**: Track balance changes over time
3. **Webhooks**: Notify on significant balance changes
4. **Analytics**: Token holder distribution charts
5. **Export**: CSV/JSON export of token holders
6. **Search**: Search holders by principal ID
7. **Notifications**: Alert when new large holders appear

## Implementation Steps

1. ✅ Create `TokenTracker.mo` with basic structure
2. ✅ Implement stable/transient state management (including per-token configs)
3. ✅ Implement `sync_token()` function (per-token sync logic)
4. ✅ Implement `start_token_timer()` and `stop_token_timer()` functions
5. ✅ Implement `restart_all_timers()` for upgrade persistence
6. ✅ Implement admin functions:
   - `admin_add_token()` - with per-token timer creation
   - `admin_remove_token()` - with timer cleanup
   - `admin_set_token_sync_interval()` - with timer restart
   - `admin_pause_token_sync()` / `admin_resume_token_sync()`
7. ✅ Implement query functions (get_token_holders, get_token_stats)
8. ✅ Add error handling and logging
9. ✅ Write tests (including per-token timer tests)
10. ✅ Deploy and test with real tokens
11. ✅ Create frontend integration
12. ✅ Performance optimization

## Estimated Development Time

- Core implementation: 5-7 hours (includes per-token timer system)
- Testing & debugging: 2-3 hours
- Frontend integration: 2-3 hours
- **Total: 9-13 hours**

## Per-Token Timer Implementation Example

```motoko
// When adding a token
private func start_token_timer(token: Principal) : () {
  let config = switch (token_configs_map.get(token)) {
    case (?c) c;
    case (null) {
      // Use default config
      {
        sync_interval_minutes = default_sync_interval_minutes;
        max_per_tick = default_max_per_tick;
        enabled = true;
        last_synced_at = 0;
      };
    };
  };
  
  if (not config.enabled) return; // Don't start if paused
  
  let intervalSeconds = config.sync_interval_minutes * 60;
  
  // Create timer callback that syncs ONLY this token
  let callback = func() : async () {
    await sync_token(token);
  };
  
  let timerId = Timer.recurringTimer<system>(#seconds(intervalSeconds), callback);
  token_timers.put(token, timerId);
};

// Timer callback for a specific token
private func sync_token(token: Principal) : async () {
  // Get token config
  let config = switch (token_configs_map.get(token)) {
    case (?c) c;
    case (null) return; // Token removed
  };
  
  if (not config.enabled) return; // Token paused
  
  // Sync logic (similar to Indexer's step())
  let svc : Token = actor (Principal.toText(token));
  let start : Nat = switch (sync_states_map.get(token)) {
    case (null) 0;
    case (?idx) idx + 1;
  };
  
  let resp = await svc.get_transactions({ start = start; length = config.max_per_tick });
  
  // ... process transactions and update balances ...
  
  // Update last synced timestamp
  let updatedConfig = {
    config with last_synced_at = Time.now();
  };
  token_configs_map.put(token, updatedConfig);
};
```

This architecture provides maximum flexibility and performance! 🚀

