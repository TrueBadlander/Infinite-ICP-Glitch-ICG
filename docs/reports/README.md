# ICG - Infinite ICP Glitch

A comprehensive token ecosystem on the Internet Computer featuring automated reward distribution, taxation system, and multi-canister architecture.

## 📋 Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Canisters](#canisters)
  - [Token Canister (ICG/MASA)](#token-canister-icgmasa)
  - [Indexer Canister](#indexer-canister)
- [Getting Started](#getting-started)
- [Development](#development)
- [Standards Implemented](#standards-implemented)

---

## Overview

The ICG ecosystem implements an advanced token system with the following features:

- **ICRC-1/3/4** standard compliance
- **5% Tax System** on DEX swaps with treasury routing
- **Automated ICP Reward Distribution** to token holders
- **Bot Protection** with canister filtering
- **Parallel Distribution** for optimized reward delivery (7.6x speedup)
- **Automated Swap & Burn** mechanism
- **Cycle Management** for self-sustaining canisters
- **Event Logging** for full audit trails

### Key Tokenomics

**Normal Mode (no cycles needed):**
- **Burn:** 10% of treasury balance = 0.5% of total tax
- **Swap:** 90% of treasury balance = 4.5% of total tax
  - Team: 0.5% of tax (11.11% of swap proceeds) - transferred immediately
  - Users: 4.0% of tax (88.89% of swap proceeds) - distributed as rewards

**Cycle Mode (cycles needed):**
- **Burn:** 5% of treasury balance = 0.25% of total tax
- **Swap:** 95% of treasury balance = 4.75% of total tax
  - Team: 0.5% of tax (10.53% of swap proceeds) - **ALWAYS transferred**
  - Cycles: 0.25% of tax (5.26% of swap proceeds) - converted to cycles
  - Users: 4.0% of tax (84.21% of swap proceeds) - distributed as rewards

> **Note:** Team's 0.5% share is NEVER burned or skipped, even in cycle mode.

---

## Architecture

The project consists of multiple interconnected canisters:

```
┌─────────────────┐
│   Token (ICG)   │ ──────┐
│  ICRC-1/3/4     │       │
│  + Tax System   │       │
└─────────────────┘       │
                          │ Transactions
┌─────────────────┐       │
│     Indexer     │ ◄─────┘
│  - Balance Sync │
│  - Distribution │ ◄─────► ICP Ledger
│  - Swap & Burn  │
└─────────────────┘
         │
         └──────► ICPSwap Pool
```

---

## Canisters

### Token Canister (ICG)

**Location:** `src/backend/src/Token.mo`

The main token canister implementing ICRC-1/3/4 standards with custom taxation and bot protection.

#### Features
- ✅ ICRC-1 (core token standard)
- ✅ ICRC-3 (transaction history with archiving)
- ✅ ICRC-4 (batch operations)
- ✅ ICRC-10 & ICRC-106 support
- ✅ 5% DEX swap taxatio
- ✅ Bot blocking with canister filtering
- ✅ Treasury and indexer account management
- ✅ Batch transfers for efficiency

#### Tax System Logic

**BUY Tax (DEX → User):**
- User receives 95% of transfer amount
- Treasury receives 5% (deducted from transfer)

**SELL Tax (User → DEX):**
- User pays 105% total (100% to pool + 5% to treasury)
- Pool receives exactly the specified amount

**Tax Exemptions:**
- Indexer account (both sender and recipient)
- DEX-to-DEX transfers
- When treasury not set

#### Core API

##### ICRC-1 Standard Functions

**Query Methods:**

```motoko
// Get token name
icrc1_name() : async Text

// Get token symbol  
icrc1_symbol() : async Text

// Get token decimals
icrc1_decimals() : async Nat8

// Get transfer fee
icrc1_fee() : async Nat

// Get token metadata
icrc1_metadata() : async [MetaDatum]

// Get total token supply
icrc1_total_supply() : async Nat

// Get minting account
icrc1_minting_account() : async ?Account

// Get account balance
// Parameters:
//   - args: Account { owner: Principal, subaccount: ?Blob }
icrc1_balance_of(args : Account) : async Nat

// Get supported standards
icrc1_supported_standards() : async [SupportedStandard]
```

**Update Methods:**

```motoko
// Transfer tokens (with tax logic)
// Parameters:
//   - from_subaccount: ?Blob - Source subaccount
//   - to: Account - Recipient account
//   - amount: Nat - Amount to transfer
//   - fee: ?Nat - Optional fee override
//   - memo: ?Blob - Optional memo (max 64 bytes)
//   - created_at_time: ?Nat64 - Optional timestamp
// Returns: { #Ok: Nat; #Err: TransferError }
icrc1_transfer(args : TransferArgs) : async TransferResult

// Mint new tokens (owner only)
// Parameters:
//   - to: Account - Recipient
//   - amount: Nat - Amount to mint
//   - memo: ?Blob - Optional memo
//   - created_at_time: ?Nat64 - Optional timestamp
// Returns: { #Ok: Nat; #Err: TransferError }
mint(args : Mint) : async TransferResult

// Burn tokens
// Parameters:
//   - from_subaccount: ?Blob - Source subaccount
//   - amount: Nat - Amount to burn
//   - memo: ?Blob - Optional memo
//   - created_at_time: ?Nat64 - Optional timestamp
// Returns: { #Ok: Nat; #Err: TransferError }
burn(args : BurnArgs) : async TransferResult
```

##### ICRC-3 Transaction History

```motoko
// Get transaction blocks
// Parameters:
//   - start: Nat - Starting block index
//   - length: Nat - Number of blocks to fetch
// Returns: GetBlocksResult with transactions
icrc3_get_blocks(args: GetBlocksArgs) : async GetBlocksResult

// Get legacy transactions format
// Parameters:
//   - start: Nat - Starting index
//   - length: Nat - Number of transactions
// Returns: Transaction history with archive callbacks
get_transactions(args: { start : Nat; length : Nat }) : async GetTransactionsResponse

// Get archive canisters
// Parameters:
//   - from: ?Principal - Start from archive
// Returns: List of archive canisters
icrc3_get_archives(args: GetArchivesArgs) : async GetArchivesResult

// Get tip certificate for verification
icrc3_get_tip_certificate() : async ?DataCertificate

// Get supported block types
icrc3_supported_block_types() : async [BlockType]

// Get latest block info
get_tip() : async Tip
```

##### ICRC-4 Batch Operations

```motoko
// Transfer to multiple recipients
// Parameters:
//   - transfers: [TransferArgs] - Array of transfer requests
// Returns: Array of results (one per transfer)
icrc4_transfer_batch(args: TransferBatchArgs) : async TransferBatchResults

// Query multiple balances
// Parameters:
//   - accounts: [Account] - Array of accounts
// Returns: [Nat] - Array of balances
icrc4_balance_of_batch(request : BalanceQueryArgs) : async BalanceQueryResult

// Get maximum batch sizes
icrc4_maximum_update_batch_size() : async ?Nat
icrc4_maximum_query_batch_size() : async ?Nat
```

##### Admin Functions

**Owner Management:**

```motoko
// Update canister owner
// Parameters:
//   - new_owner: Principal - New owner principal
// Returns: Bool - Success status
// Auth: Owner only
admin_update_owner(new_owner : Principal) : async Bool
```

**DEX Registry:**

```motoko
// Register a DEX pool (allows canister transfers)
// Parameters:
//   - dex_principal: Principal - DEX pool canister ID
// Returns: Bool - Success status
// Auth: Owner only
admin_add_dex(dex_principal : Principal) : async Bool

// Unregister a DEX pool
// Parameters:
//   - dex_principal: Principal - DEX pool canister ID  
// Returns: Bool - Success status
// Auth: Owner only
admin_remove_dex(dex_principal : Principal) : async Bool
```

**Bot Protection:**

```motoko
// Enable/disable bot blocking
// Parameters:
//   - enabled: Bool - true = block non-DEX canisters
// Returns: Bool - Success status
// Auth: Owner only
admin_set_bot_blocking(enabled : Bool) : async Bool

// Get bot blocking status
// Returns: Bool - Current status
get_bot_blocking_status() : async Bool
```

**Treasury Management:**

```motoko
// Set treasury account (receives tax)
// Parameters:
//   - account: Account - Treasury account
// Returns: Bool - Success status
// Auth: Owner only
admin_set_treasury(account : Account) : async Bool

// Remove treasury (disables taxation)
// Returns: Bool - Success status
// Auth: Owner only
admin_remove_treasury() : async Bool

// Get treasury account
// Returns: ?Account - Current treasury
get_treasury_account() : async ?Account
```

**Indexer Management:**

```motoko
// Set indexer account (tax-exempt)
// Parameters:
//   - account: Account - Indexer account
// Returns: Bool - Success status
// Auth: Owner only
admin_set_indexer_account(account : Account) : async Bool

// Remove indexer account
// Returns: Bool - Success status
// Auth: Owner only
admin_remove_indexer_account() : async Bool

// Get indexer account
// Returns: ?Account - Current indexer
get_indexer_account() : async ?Account
```

**Configuration Queries:**

```motoko
// Get all configuration
// Returns: {
//   dexes: [Principal],
//   indexer_account: ?Account,
//   treasury_account: ?Account
// }
get_config() : async ConfigResponse

// Get tax configuration
// Returns: {
//   dexes: [Principal],
//   indexer_account: ?Account,
//   treasury_account: ?Account,
//   tax_rate: Nat (5 = 5%)
// }
get_tax_config() : async TaxConfigResponse

// Check if DEX is registered
// Parameters:
//   - principal: Principal - DEX to check
// Returns: Bool - Registration status
is_dex_registered(principal : Principal) : async Bool

// Get all registered DEXes
// Returns: [Principal] - Array of DEX principals
get_registered_dexes() : async [Principal]

// Calculate tax for transfer amount
// Parameters:
//   - transfer_amount: Nat - Amount to transfer
// Returns: {
//   tax_amount: Nat (5% additional),
//   fee_amount: Nat (2x transfer fee),
//   recipient_receives: Nat (full amount),
//   total_balance_needed: Nat (amount + tax + fees)
// }
calculate_net_amount_after_tax(transfer_amount : Nat) : async TaxCalculation
```

**Utilities:**

```motoko
// Check if principal is a canister
// Parameters:
//   - principal: Principal - Principal to check
// Returns: Bool - true if canister (< 29 bytes)
checK_IS_CANISTER(principal : Principal) : async Bool

// Check if canister is allowed (registered DEX)
// Parameters:
//   - principal: Principal - Canister to check
// Returns: Bool - true if registered
check_is_allowed_canister(principal : Principal) : async Bool

// Check if account matches indexer
// Parameters:
//   - account: Account - Account to check
// Returns: Bool - true if matches
check_is_indexer_account_match(account : Account) : async Bool

// Initialize canister (one-time setup)
// Auth: Owner only
admin_init() : async ()

// Deposit cycles to canister
deposit_cycles() : async ()

// Get canister cycle balance
// Returns: Nat - Current cycles
get_cycles_balance() : async Nat
```

---

### Indexer Canister

**Location:** `src/backend/src/Indexer.mo`

The indexer is the heart of the ICG ecosystem, managing balance tracking, reward distribution, and automated operations.

#### Features
- ✅ **Balance Indexing:** Continuously syncs token balances from ICG token canister
- ✅ **Parallel Distribution:** Optimized ICP reward distribution (7.6x faster)
- ✅ **Automated Swaps:** Converts ICG tax to ICP via ICPSwap
- ✅ **Burn Mechanism:** Burns portion of tax revenue
- ✅ **Team Fees:** Automatic team compensation (0.5% of tax)
- ✅ **Cycle Management:** Self-sustaining with automated cycle topping
- ✅ **Event Logging:** Complete audit trail
- ✅ **Distribution Snapshots:** Historical reward data

#### Core API

##### Balance Synchronization

```motoko
// Manually trigger balance sync
// Syncs latest transactions from token canister
// Auth: Owner only
admin_tick() : async ()

// Start automated balance sync timer
// Syncs every balance_sync_interval_minutes
// Auth: Owner only
admin_start_balance_sync_timer() : async ()

// Stop balance sync timer
// Auth: Owner only
admin_stop_balance_sync_timer() : async ()

// Set sync interval
// Parameters:
//   - minutes: Nat - Interval in minutes
// Auth: Owner only
admin_set_balance_sync_interval(minutes : Nat) : async ()

// Reset sync to start from beginning
// Auth: Owner only
admin_reset_sync_index() : async ()

// Set sync starting point
// Parameters:
//   - index: Nat - Transaction index to start from
// Auth: Owner only
admin_set_sync_index(index : Nat) : async ()
```

##### Reward Distribution

```motoko
// Distribute ICP rewards to token holders
// Returns: {
//   round: Nat,
//   totalAccounts: Nat,
//   successful: Nat,
//   failed: Nat,
//   availableICP: Nat,
//   distributedICP: Nat,
//   errors: [Text]
// }
// Auth: Owner only  
distribute_rewards() : async DistributionResult

// Start automated distribution timer
// Distributes every distribution_interval_minutes
// Auth: Owner only
admin_start_distribution_timer() : async ()

// Stop distribution timer
// Auth: Owner only
admin_stop_distribution_timer() : async ()

// Set distribution interval
// Parameters:
//   - minutes: Nat - Interval in minutes
// Auth: Owner only
admin_set_distribution_interval(minutes : Nat) : async ()

// Preview upcoming rewards
// Parameters:
//   - offset: Nat - Starting index
//   - limit: Nat - Number of accounts
// Returns: {
//   eligibleAccounts: Nat,
//   totalICGBalance: Nat,
//   availableICP: Nat,
//   estimatedFees: Nat,
//   netDistributable: Nat,
//   preview: [{ account, balance, estimatedReward }]
// }
get_rewards_preview(offset : Nat, limit : Nat) : async RewardsPreview

// Calculate estimated rewards for account
// Parameters:
//   - account: Account - Account to check
//   - assumedICPBalance: ?Nat - Override ICP balance for estimation
// Returns: {
//   accountBalance: Nat,
//   totalSupply: Nat,
//   availableICP: Nat,
//   estimatedReward: Nat,
//   sharePercentage: Float
// }
calculate_estimated_rewards(
  account: Account,
  assumedICPBalance: ?Nat
) : async EstimatedRewards
```

##### Distribution Configuration

```motoko
// Set batch size for distribution
// Parameters:
//   - size: Nat - Accounts per batch (default: 50)
// Auth: Owner only
admin_set_distribution_batch_size(size : Nat) : async ()

// Set parallel transfer limit
// Parameters:
//   - limit: Nat - Max parallel transfers (default: 20, max: 50)
// Auth: Owner only
admin_set_parallel_transfer_limit(limit : Nat) : async ()

// Set minimum reward threshold (dust filter)
// Parameters:
//   - threshold: Nat - Min reward in e8s (default: 10_000)
// Auth: Owner only
admin_set_min_reward_threshold(threshold : Nat) : async ()
```

##### Swap & Burn System

```motoko
// Execute manual swap (ICG → ICP)
// Parameters:
//   - icgAmount: Nat - Amount of ICG to swap
//   - minICPOut: Nat - Minimum ICP to receive (slippage)
// Returns: {
//   #ok: { icgAmount, icpReceived, transactionId }
//   #err: Text
// }
// Auth: Owner only
swap(icgAmount: Nat, minICPOut: Nat) : async ManualSwapResult

// Start automated swap timer
// Swaps when threshold reached, every swap_interval_minutes
// Auth: Owner only
admin_start_swap_timer() : async ()

// Stop swap timer
// Auth: Owner only
admin_stop_swap_timer() : async ()

// Configure swap parameters
// Parameters:
//   - pool: Principal - ICPSwap pool canister
//   - threshold: Nat - Min ICG amount to trigger swap
//   - interval: Nat - Minutes between swap attempts
// Auth: Owner only
admin_configure_swap(
  pool: Principal,
  threshold: Nat,
  interval: Nat
) : async ()

// Set burn rate percentage
// Parameters:
//   - ratePercent: Nat - Percentage of treasury to burn (0-100)
//     Normal mode: 10% (0.5% of tax)
//     Cycle mode: 5% (0.25% of tax)
// Auth: Owner only
admin_set_swap_burn_rate_percent(ratePercent : Nat) : async ()

// Set reduced burn rate for cycle mode
// Parameters:
//   - ratePercent: Nat - Reduced burn % (default: 5%)
// Auth: Owner only
admin_set_reduced_burn_rate_percent(ratePercent : Nat) : async ()

// Set swap direction
// Parameters:
//   - flag: Bool - true = token0→token1, false = token1→token0
// Auth: Owner only
admin_set_swap_zero_for_one(flag : Bool) : async ()

// Set pool canister
// Parameters:
//   - pool: Principal - ICPSwap pool canister ID
// Auth: Owner only
admin_set_pool_canister(pool : Principal) : async ()

// Set token fees (for swap calculations)
// Parameters:
//   - icg_fee: Nat - ICG token fee in e8s
//   - icp_fee: Nat - ICP token fee in e8s
// Auth: Owner only
admin_set_token_fees(icg_fee : Nat, icp_fee : Nat) : async ()

// Get swap quote (test)
// Parameters:
//   - amount: Nat - Amount to swap
//   - zero: ?Bool - Swap direction override
// Returns: Nat - Estimated output amount
get_swap_quote_test(amount : Nat, zero : ?Bool) : async Nat
```

##### Team Fee Management

```motoko
// Set team fee account
// Parameters:
//   - account: Account - Team's ICP receiving account
// Auth: Owner only
admin_set_team_fee_account(account : Account) : async ()

// Remove team fee account (disables team fees)
// Auth: Owner only
admin_remove_team_fee_account() : async ()

// Set team fee percentage
// Parameters:
//   - basisPoints: Nat - Fee in basis points (50 = 0.5%, 100 = 1%)
// Auth: Owner only
admin_set_team_fee_percentage(basisPoints : Nat) : async ()

// Get team fee configuration
// Returns: {
//   account: ?Account,
//   percentage: Nat,
//   totalCollected: Nat
// }
get_team_fee_config() : async TeamFeeConfig

// Get all team fee records
// Returns: [TeamFeeRecord]
get_team_fee_records() : async [TeamFeeRecord]

// Get specific team fee record
// Parameters:
//   - round: Nat - Distribution round number
// Returns: ?TeamFeeRecord
get_team_fee_record(round : Nat) : async ?TeamFeeRecord

// Get recent team fee records
// Parameters:
//   - limit: Nat - Number of records to return
// Returns: [TeamFeeRecord] - Latest records first
get_recent_team_fee_records(limit : Nat) : async [TeamFeeRecord]
```

##### Cycle Management

```motoko
// Enable/disable auto cycle top-up
// Parameters:
//   - enabled: Bool - Enable auto top-up
// Auth: Owner only
admin_set_auto_topup_enabled(enabled : Bool) : async ()

// Set minimum cycles threshold
// Parameters:
//   - threshold: Nat - Trigger top-up below this (default: 500B)
// Auth: Owner only
admin_set_min_cycles_threshold(threshold : Nat) : async ()

// Set top-up amount
// Parameters:
//   - amount: Nat - Cycles to add per top-up (default: 1T)
// Auth: Owner only
admin_set_topup_amount_cycles(amount : Nat) : async ()

// Set minimum ICP reserve
// Parameters:
//   - reserve: Nat - Keep this much ICP (default: 0.5 ICP)
// Auth: Owner only
admin_set_min_icp_reserve(reserve : Nat) : async ()

// Set target canister for top-up
// Parameters:
//   - canister: Principal - Canister to top up
// Auth: Owner only
admin_set_target_canister_for_topup(canister : Principal) : async ()

// Check and execute cycle top-up
// Returns: Result with top-up details or error
check_and_topup_cycles() : async Result<TopUpResult, Text>

// Get cycle status
// Returns: {
//   enabled: Bool,
//   minThreshold: Nat,
//   topupAmount: Nat,
//   minICPReserve: Nat,
//   targetCanister: ?Principal,
//   totalDeposited: Nat,
//   lastTopupTime: Int,
//   topupCount: Nat
// }
cycle_status() : async CycleStatus
```

##### Token Canister Cycle Auto Top-Up

```motoko
// Enable/disable token auto top-up
// Parameters:
//   - enabled: Bool - Enable auto top-up for token canister
// Auth: Owner only
admin_set_token_auto_topup(enabled : Bool) : async ()

// Set token canister for monitoring
// Parameters:
//   - canister_id: Principal - Token canister ID
// Auth: Owner only
admin_set_token_canister_id(canister_id : Principal) : async ()

// Set token minimum cycles threshold
// Parameters:
//   - threshold: Nat - Trigger top-up below this (default: 1T)
// Auth: Owner only
admin_set_token_min_cycles(threshold : Nat) : async ()

// Set token top-up amount
// Parameters:
//   - amount: Nat - Cycles per top-up (default: 100B)
// Auth: Owner only
admin_set_token_topup_amount(amount : Nat) : async ()

// Start token cycle monitoring timer
// Auth: Owner only
admin_start_token_cycle_timer() : async Text

// Stop token cycle monitoring timer
// Auth: Owner only
admin_stop_token_cycle_timer() : async Text

// Get token cycle status
// Returns: {
//   enabled: Bool,
//   tokenCanister: ?Principal,
//   minThreshold: Nat,
//   topupAmount: Nat,
//   totalSent: Nat,
//   topupCount: Nat,
//   lastTopup: Int,
//   lastCheck: Int,
//   failures: Nat,
//   timerRunning: Bool
// }
get_token_cycle_status() : async TokenCycleStatus
```

##### Queries & Status

```motoko
// Get overall status
// Returns: {
//   owner: Principal,
//   token: ?Principal,
//   lastProcessedIndex: ?Nat,
//   accountsTracked: Nat,
//   totalICGBalance: Nat,
//   nonzeroAccounts: Nat,
//   lastUpdatedAt: Int,
//   icpBalance: Nat,
//   distributionRound: Nat,
//   lastDistributionTime: Int,
//   timers: { balanceSync, distribution, swap }
// }
status() : async StatusResponse

// Get ICP balance
// Returns: Nat - Current ICP balance in e8s
get_icp_balance() : async Nat

// Get canister cycles
// Parameters:
//   - canister_id: Principal - Canister to check
// Returns: Result<Nat, Text> - Cycle balance or error
get_can_cycles(canister_id: Principal): async Result<Nat, Text>

// Get non-zero accounts (paginated)
// Parameters:
//   - offset: Nat - Starting index
//   - limit: Nat - Number of accounts
// Returns: [{ account, balance }]
get_nonzero_accounts_page(offset : Nat, limit : Nat) : async [AccountBalance]
```

##### Distribution History

```motoko
// Get all distribution snapshots
// Returns: [DistributionSnapshot] - All historical distributions
get_distribution_history() : async [DistributionSnapshot]

// Get specific distribution snapshot
// Parameters:
//   - round: Nat - Distribution round number
// Returns: ?DistributionSnapshot
get_distribution_snapshot(round : Nat) : async ?DistributionSnapshot

// Get recent snapshots
// Parameters:
//   - limit: Nat - Number of snapshots to return
// Returns: [DistributionSnapshot] - Latest snapshots first
get_recent_snapshots(limit : Nat) : async [DistributionSnapshot]

// Get distribution timer info
// Returns: {
//   running: Bool,
//   interval: Nat,
//   lastRun: Int,
//   nextRun: ?Int,
//   totalRounds: Nat
// }
get_distribution_timer_info() : async DistributionTimerInfo
```

##### Event Logging

```motoko
// Get all events
// Returns: [Event] - All logged events
get_events() : async [Event]

// Get recent events
// Parameters:
//   - limit: Nat - Number of events to return
// Returns: [Event] - Latest events first
get_recent_events(limit : Nat) : async [Event]

// Get specific event
// Parameters:
//   - id: Nat - Event ID
// Returns: ?Event
get_event(id : Nat) : async ?Event

// Get events in time range
// Parameters:
//   - startTime: Int - Start timestamp (nanoseconds)
//   - endTime: Int - End timestamp (nanoseconds)
// Returns: [Event] - Events in range
get_events_range(startTime : Int, endTime : Int) : async [Event]

// Get event count
// Returns: Nat - Total events logged
get_events_count() : async Nat

// Enable/disable debug mode
// Parameters:
//   - enabled: Bool - Enable verbose logging
// Auth: Owner only
admin_set_debug_mode(enabled : Bool) : async ()

// Set maximum events to keep
// Parameters:
//   - size: Nat - Max events in log
// Auth: Owner only
admin_set_max_events(size : Nat) : async ()

// Clear all events
// Auth: Owner only
admin_clear_events() : async ()
```

##### Configuration

```motoko
// Set owner
// Parameters:
//   - new_owner: Principal - New owner principal
// Auth: Owner only
admin_set_owner(new_owner : Principal) : async ()

// Set token canister
// Parameters:
//   - p: Principal - Token canister principal
// Auth: Owner only
admin_set_token(p : Principal) : async ()

// Set ICP canister (for ledger operations)
// Parameters:
//   - icp_canister: Principal - ICP ledger canister
// Auth: Owner only
admin_set_icp_canister(icp_canister : Principal) : async ()

// Migrate from old dex_canister_id to pool_canister_id
// Copies dex_canister_id → pool_canister_id if needed
// Auth: Owner only
admin_migrate_dex_to_pool() : async ()

// Fetch and analyze token transactions
// Parameters:
//   - token: Principal - Token canister to analyze
// Returns: {
//   firstIndex: Nat,
//   logLength: Nat,
//   accounts: [{ account, balance }]
// }
fetch_and_analyze(token : Principal) : async AnalysisResult
```

---

## Getting Started

### Prerequisites

- [DFX SDK](https://internetcomputer.org/docs/current/developer-docs/setup/install) (0.15.0+)
- [Node.js](https://nodejs.org/) (16+)
- [Mops](https://mops.one/) (Motoko package manager)

### Installation

```bash
# Clone repository
git clone <repository-url>
cd ICG

# Install dependencies
npm install

# Install Motoko packages
mops install
```

### Local Development

```bash
# Start local replica
dfx start --background --clean

# Deploy all canisters
dfx deploy

# Deploy specific canister
dfx deploy token

# Generate Candid interfaces
npm run generate
```

### Mainnet Deployment

```bash
# Deploy to mainnet
dfx deploy --network ic

# Use deployment scripts
./tests/mainnet_deploy.sh
```

---

## Development

### Project Structure

```
ICG/
├── src/backend/src/         # Motoko canisters
│   ├── Token.mo            # Main token with tax
│   ├── Indexer.mo          # Balance sync & distribution
│   ├── Tester.mo           # Test utilities
│   ├── Types.mo            # Shared types
│   ├── ICPSwapPool.mo      # Swap pool interface
│   ├── distribution/       # Distribution logic
│   ├── swap/               # Swap validation
│   ├── queries/            # Query helpers
│   ├── logging/            # Event logging
│   ├── timer/              # Timer management
│   └── utils/              # Utilities
├── scripts/                 # Deployment scripts
├── tests/                   # Test scripts

```

### Key Scripts

```bash
# Mint tokens to users
./scripts/mint_to_200_users.sh

# Test swap functionality
./scripts/test_swap_flow.sh

# Check canister configuration
./scripts/check_icg_config.sh

# Start all timers
./scripts/start_all_timers.sh

# Stop all timers
./scripts/stop_all_timers.sh
```

### Testing

```bash
# Run unit tests
./tests/unit/test_*.sh

# Run integration tests
./tests/integration/test_*.sh

# Test distribution
./tests/test_distribution.sh

# Test swap with tax
./tests/test_swap_tax.sh
```

---

## Standards Implemented

### ICRC-1: Fungible Token Standard
- ✅ Core token operations (transfer, balance, metadata)
- ✅ Fee handling
- ✅ Memo support
- ✅ Deduplication with `created_at_time`

### ICRC-3: Transaction History
- ✅ Block-based transaction log  
- ✅ Archive canister support
- ✅ Certificate verification
- ✅ Supported block types: 1xfer, 1mint, 1burn

### ICRC-4: Batch Operations
- ✅ Batch transfers (`icrc4_transfer_batch`)
- ✅ Batch balance queries (`icrc4_balance_of_batch`)
- ✅ Configurable batch size limits

### ICRC-10: Supported Standards Query
- ✅ Standard discovery endpoint

### ICRC-106: Index Integration
- ✅ Index canister principal registration

---

## Security Considerations

### Bot Protection
- Canister principals are detected by byte length (< 29 bytes)
- Only registered DEXes can execute canister-to-canister transfers
- Regular users (29-byte principals) always allowed

### Tax Exemptions
- Indexer account (both sender and recipient)
- DEX-to-DEX internal transfers
- When treasury is not configured

### Admin Functions
- All admin functions restricted to owner principal
- Owner can be updated via `admin_update_owner`
- Controllers can also execute admin functions for emergency access

### Cycle Management
- Auto top-up prevents canister from running out of cycles
- Minimum ICP reserve ensures funds available for cycles
- Separate monitoring for token canister cycles

---

## License

[Your License Here]

---

## Documentation

- [ICRC-1 Standard](https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-1)
- [ICRC-3 Standard](https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3)
- [ICRC-4 Standard](https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-4)
- [Internet Computer Docs](https://internetcomputer.org/docs)
- [Motoko Language Guide](https://internetcomputer.org/docs/current/motoko/main/motoko)

---

## Support

For issues, questions, or contributions, please open an issue on GitHub.

---

**Last Updated:** March 2026



