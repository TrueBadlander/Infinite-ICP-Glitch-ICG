import Principal "mo:base/Principal";
import Buffer "mo:base/Buffer";
import Blob "mo:base/Blob";
import Text "mo:base/Text";
import Time "mo:base/Time";
import Nat32 "mo:base/Nat32";
import HashMap "mo:base/HashMap";
import Hash "mo:base/Hash";
import Heap "mo:base/Heap";
import Nat "mo:base/Nat";
import Nat64 "mo:base/Nat64";
import Option "mo:base/Option";
import Nat8 "mo:base/Nat8";
import Iter "mo:base/Iter";
import D "mo:base/Debug";
import Error "mo:base/Error";
import ICRC4 "mo:icrc4-mo/ICRC4";
import Timer "mo:base/Timer";
import Result "mo:base/Result";
import Int "mo:base/Int";
import ExperimentalCycles "mo:base/ExperimentalCycles";
import Array "mo:base/Array";
import Set "mo:map/Set";
import Debug "mo:base/Debug";
import Types "Types";
import AccountUtils "utils/AccountUtils";
import Memos "utils/Memos";
import SwapValidation "swap/SwapValidation";
import SwapHelpers "swap/SwapHelpers";
import DistributionCalculations "distribution/DistributionCalculations";
import QueryHelpers "queries/QueryHelpers";
import LoggingHelpers "logging/LoggingHelpers";

/// ============================================================================
/// ICG Token Indexer & Reward Distribution System
/// ============================================================================
/// 
/// This canister serves two primary functions:
/// 
/// 1. **Token Balance Indexing**
///    - Continuously syncs ICG token transactions from the token canister
///    - Maintains a cached map of user balances for quick access
///    - Filters out canister principals (only tracks real users)
///    - Uses `is_canister_principal()` to distinguish users (29 bytes) from canisters (<29 bytes)
/// 
/// 2. **Parallel ICP Reward Distribution**
///    - Distributes accumulated ICP rewards to ICG token holders proportionally
///    - Implements high-performance parallel transfer execution
///    - Achieves 7.6x speedup compared to sequential transfers
/// 
/// ============================================================================
/// PARALLEL DISTRIBUTION ARCHITECTURE
/// ============================================================================
/// 
/// The distribution system has been optimized for maximum performance:
/// 
/// **Key Optimizations:**
/// 1. **Hardcoded ICP Fee**: Eliminates async call to ledger (saves ~200ms)
/// 2. **Cached Balance**: Check once at start, track locally (saves n×200ms)
/// 3. **Parallel Execution**: Fire up to 50 transfers simultaneously per batch
/// 
/// **Performance Results:**
/// - 9 users: 0.49s (parallel) vs 3.71s (sequential) = 7.6x speedup
/// - 100 users: ~1.0s (parallel) vs ~37s (sequential) = 37x speedup  
/// - 1,000 users: ~10s (parallel) vs ~6 min (sequential) = 36x speedup
/// 
/// **How Parallel Execution Works:**
/// ```
/// // Sequential (OLD):
/// for each user:
///   result = await transfer(user)  // Wait for each transfer
///   process(result)
/// // Time: n × 0.4s per transfer
/// 
/// // Parallel (NEW):
/// promises = []
/// for each user:
///   promises.add(transfer(user))  // Fire without awaiting
/// 
/// for each promise:
///   result = await promise         // Await all together
///   process(result)
/// // Time: ceil(n/50) × 0.5s per batch
/// ```
/// 
/// **ICP Ledger Constraints:**
/// - Maximum ~50 parallel transfers per block per source account
/// - Configurable via `parallel_transfer_limit` (default: 50)
/// - Transfers execute concurrently on the ledger
/// 
/// ============================================================================

shared persistent actor class Indexer () = this {

  // === Persistent state ===
  stable var owner : Principal = Principal.fromActor(this);
  stable var token_canister : ?Principal = null;
  stable var lastProcessedIndex : ?Nat = null;
  stable var last_updated_at_nanos : Int = 0;
  stable var poll_interval_secs : Nat = 60;
  stable var max_per_tick : Nat = 500;
  // timer scheduling omitted in this version; use admin_tick to run step on demand

  // === Swap Configuration ===
  stable var dex_canister_id : ?Principal = null;  // DEPRECATED: Kept for backward compatibility only. Use pool_canister_id instead.
  stable var pool_canister_id : ?Principal = null;  // ICPSwap pool canister
  stable var icp_canister_id : ?Principal = null;
  stable var swap_threshold_amount : Nat = 1_000_000_000; // 10 ICG default (with 8 decimals)
  stable var swap_interval_minutes : Nat = 3;
  stable var last_swap_timestamp : Int = 0;
  stable var icg_token_fee : Nat = 10_000;  // ICG token fee (from testing)
  stable var icp_token_fee : Nat = 10_000;  // ICP token fee (from testing)
  stable var swap_zero_for_one : Bool = true;  // true = token0 → token1, false = token1 → token0
  
  // === Tokenomics Configuration (5% total tax) ===
  // 
  // NORMAL MODE (no cycles needed):
  // - Burn: 10% of balance = 0.5% of 5% tax
  // - Swap: 90% of balance = 4.5% of 5% tax
  //   * Team:  0.5% of tax (11.11% of swap proceeds) → transferred immediately
  //   * Users: 4.0% of tax (88.89% of swap proceeds) → stays for distribution
  // 
  // CYCLE MODE (cycles needed):
  // - Burn: 5% of balance = 0.25% of 5% tax (reduced from 0.5%)
  // - Swap: 95% of balance = 4.75% of 5% tax
  //   * Team:   0.5% of tax (10.53% of swap proceeds) → transferred immediately (ALWAYS)
  //   * Cycles: 0.25% of tax (5.26% of swap proceeds) → converted to cycles
  //   * Users:  4.0% of tax (84.21% of swap proceeds) → stays for distribution
  // 
  // KEY PRINCIPLE: Team's 0.5% share is NEVER burned or skipped, even in cycle mode
  stable var swap_burn_rate_percent : Nat = 10; // 10% of balance = 0.5% of tax (normal mode)
  stable var total_icg_burned_for_swaps : Nat = 0;
  // ICG an earlier swap owes the burn: the swap went through but its burn did not (burn error,
  // or a later step failed first). Burned first on the next swap and never part of its split,
  // so a failed burn is only delayed instead of 90% of it being re-swapped.
  stable var pending_burn : Nat = 0;
  
  // === Timer Configuration ===
  stable var balance_sync_interval_minutes : Nat = 3; // Sync balances every 3 minutes
  stable var distribution_interval_minutes : Nat = 5; // Distribute rewards every 5 minutes
  
  // Timer state tracking (for restart after upgrades)
  stable var balance_sync_timer_running : Bool = false;
  stable var distribution_timer_running : Bool = false;
  stable var swap_timer_running : Bool = false;
  
  // Migration: old timer variable (kept for compatibility)
  stable var timer_was_running : Bool = false;
  
  // Timer IDs (transient - recreated on restart)
  transient var balance_sync_timer_id : ?Timer.TimerId = null;
  transient var distribution_timer_id : ?Timer.TimerId = null;
  transient var swap_timer_id : ?Timer.TimerId = null;
  transient var distribution_in_progress : Bool = false;
  private var sync_epoch : Nat = 0;

  // === Reward Distribution Configuration ===
  // Parallel Distribution System:
  // - parallel_transfer_limit: How many ICP transfers to execute concurrently
  stable var parallel_transfer_limit : Nat = 50; // Production-safe: matches NNS/SNS standard (protocol limit is 500)
  stable var min_reward_threshold : Nat = 10_000; // Minimum ICP reward amount to send (dust threshold)
  stable var min_holder_balance : Nat = 10_000; // Minimum ICG e8s balance to track (dust filter — independent of reward threshold)
  stable var last_distribution_timestamp : Int = 0; // Track last distribution time
  stable var distribution_timer_started_timestamp : Int = 0; // Track when the timer was started
  stable var distribution_round : Nat = 0; // Track distribution rounds
  stable var sync_fail_streak : Nat = 0; // Track consecutive balance sync failures for auto-pause safety mechanism
  // === Team Fee Configuration ===
  stable var team_fee_account : ?Account = null; // Team's ICP receiving address for fees
  stable var team_fee_percentage : Nat = 50; // Fee in basis points (25 = 0.25%, 50 = 0.5%, 100 = 1%)
  stable var total_team_fees_collected : Nat = 0; // Track total fees collected for team (gross including fee)
  stable var total_team_fees_distributed : Nat = 0; // [NEW] Net ICP actually received by team wallet (gross - transfer_fee)
  stable var pending_team_fee_balance : Nat = 0; // [NEW] Accumulates skipped rounds (below threshold) — auto-sent next round

  // The pending balance includes this attempt until its payment is confirmed.
  // Capture the ledger and all arguments so config changes and upgrades cannot
  // turn an uncertain transfer into a new payment.
  type TeamFeeTransfer = {
    ledger : Principal;
    account : Account;
    amount : Nat;
    fee : Nat;
    memo : ?Blob;
    created_at_time : Nat64;
    round : Nat;
    feePercentage : Nat;
    availableICPBeforeFee : Nat;
    needs_manual_check : Bool;
  };
  stable var pending_team_transfer : ?TeamFeeTransfer = null;
  stable var last_team_transfer_timestamp : Nat64 = 0;
  
  // === Cycle Management Configuration ===
  transient var team_transfer_in_progress : Bool = false;
  stable var auto_topup_enabled : Bool = false; // Enable automatic cycle topping
  stable var min_cycles_threshold : Nat = 500_000_000_000; // 500B cycles (minimum before top-up)
  stable var topup_amount_cycles : Nat = 1_000_000_000_000; // 1T cycles (target top-up amount)
  stable var min_icp_reserve : Nat = 50_000_000; // Keep 0.5 ICP reserve (don't spend all ICP on cycles)
  stable var target_canister_for_topup : ?Principal = null; // Target canister to auto top-up (e.g., indexer)
  stable var total_cycles_deposited : Nat = 0; // Track total cycles deposited across all top-ups
  stable var last_topup_timestamp : Int = 0; // Last successful cycle top-up timestamp
  stable var cycle_topup_count : Nat = 0; // Number of successful top-ups performed
  stable var reduced_burn_rate_percent : Nat = 5; // 5% of balance = 0.25% of tax (cycle mode)
  // When cycles needed: burn rate reduces from 10% → 5%, allowing extra 5% to be swapped
  // This extra 5% (0.25% of tax) is converted to cycles, while team still gets their full 0.5%
  
  // === Token Cycle Auto Top-up Configuration ===
  stable var token_cycle_timer_running : Bool = false; // Token cycle monitoring timer state
  transient var token_cycle_timer_id : ?Timer.TimerId = null; // Token cycle timer reference
  transient var token_topup_lock_expires : Int = 0;  // Lock to prevent concurrent top-up checks
  stable var pending_topup_block_index : ?Nat = null; // Block index of ICP transferred to CMC awaiting notification
  stable var pending_topup_target : ?Principal = null; // The target canister for the pending top-up
  stable var pending_topup_blocks : [(Nat, Principal)] = [];

  stable var token_auto_topup_enabled : Bool = false; // Enable automatic token cycle top-up
  stable var token_canister_id : ?Principal = null; // ICG token canister ID for cycle monitoring
  stable var token_min_cycles_threshold : Nat = 1_000_000_000_000; // 1T cycles minimum threshold
  stable var token_topup_cycles_amount : Nat = 100_000_000_000; // 100B cycles per top-up
  
  // Token Cycle Tracking & Monitoring
  stable var total_token_cycles_sent : Nat = 0; // Total cycles sent to token canister
  stable var token_topup_count : Nat = 0; // Number of successful token top-ups
  stable var last_token_topup_timestamp : Int = 0; // Last token top-up time
  stable var last_token_cycle_check : Int = 0; // Last cycle check time (for monitoring)
  stable var token_topup_failures : Nat = 0; // Failed token top-up attempts
  stable var token_last_result : Text = ""; // healthy | topped_up | indexer_low | all_refunded | check_failed
  stable var token_consecutive_failures : Nat = 0; // Failed checks in a row; 0 after a good check
  stable var last_token_balance_seen : Nat = 0; // Token cycle balance at the last successful query
  transient var last_token_heartbeat : Int = 0; // Throttle for the daily "healthy" event

  /// Registered Auto-Compounding & Ecosystem Liquidity Vaults.
  /// Standard canister principals are excluded from rewards by default to avoid diluting users.
  /// However, approved smart vaults registered here participate in holder distributions
  /// because they systematically reinvest (compound) all received ICP rewards back into ICG on DEXes,
  /// driving sustainable buy volume and replenishing the reward pool for all token holders.
  stable var compounder_vaults : [Principal] = [];
  
  // === Pending Swap Rollback for recovery ===
  // Retained for migration from the legacy singleton recovery record.
  stable var pending_rollback_pool : ?Principal = null; // Pool canister with stranded funds
  stable var pending_rollback_token : ?Principal = null; // Token type to withdraw
  stable var pending_rollback_amount : ?Nat = null; // Amount stranded in pool
  stable var pending_rollback_fee : ?Nat = null; // Fee for withdrawal
  stable var pending_rollbacks : [(Principal, Principal, Nat, Nat)] = []; // (pool, token, amount, fee)
  stable var pending_deposit_entries : [(Principal, Principal, Nat, Nat)] = []; // (pool, token, amount, fee) awaiting pool.deposit
  stable var pending_deposit_tx_ids : [(Principal, Principal, Nat, Nat)] = []; // (pool, token, txId, amount)
  transient var recovery_in_progress : Bool = false;
  
  // Distribution Snapshot (comprehensive history) - using Types from Types.mo
  public type DistributionSnapshot = Types.DistributionSnapshot;
  
  stable var distribution_snapshots : [DistributionSnapshot] = [];
  stable var max_snapshots : Nat = 100_000; // Keep last 100,000 snapshots (all history)
  stable var total_user_rewards_distributed : Nat = 0; // Total ICP distributed to users
  stable var total_net_rewards_distributed : Nat = 0;  // Net ICP actually received by users (excluding fees)
  stable var unique_rewarded_wallets = Set.new<Principal>();

  // Net ICP actually received by each principal. Keep the top five sorted so
  // public reads never need to scan events or all rewarded wallets.
  stable var rewarded_wallet_totals_snapshot : [(Principal, Nat)] = []; // old format: never change its type
  stable var rewarded_wallet_records_snapshot : [(Principal, WalletRewardRecord)] = [];

  stable var top_rewarded_wallets : [(Principal, Nat)] = [];
  stable var reward_totals_initialized : Bool = false;
  stable var reward_totals_complete : Bool = false;
  stable var reward_last_payment_backfilled : Bool = false;
  // Per-wallet records. On the first upgrade after this change the new snapshot
  // is empty, so totals are converted from the old (Principal, Nat) snapshot.
  transient var rewarded_wallet_totals : HashMap.HashMap<Principal, WalletRewardRecord> =
    if (rewarded_wallet_records_snapshot.size() > 0) {
      HashMap.fromIter<Principal, WalletRewardRecord>(
        Iter.fromArray(rewarded_wallet_records_snapshot),
        rewarded_wallet_records_snapshot.size(),
        Principal.equal,
        Principal.hash,
      );
    } else {
      HashMap.fromIter<Principal, WalletRewardRecord>(
        Iter.map<(Principal, Nat), (Principal, WalletRewardRecord)>(
          Iter.fromArray(rewarded_wallet_totals_snapshot),
          func((p, t)) { (p, { total = t; lastRound = 0; lastAmount = 0 }) },
        ),
        rewarded_wallet_totals_snapshot.size(),
        Principal.equal,
        Principal.hash,
      );
    };

  // Team Fee Records - Separate from distribution snapshots to avoid breaking stable memory
  public type TeamFeeRecord = Types.TeamFeeRecord;
  
  stable var team_fee_records : [TeamFeeRecord] = [];
  stable var max_team_fee_records : Nat = 100; // Keep last 100 team fee records
  
  // === Event Logging System === - using Types from Types.mo
  public type EventType = Types.EventType;
  public type Event = Types.Event;
  
  stable var event_log : [Event] = [];
  stable var next_event_id : Nat = 0;
  stable var max_events : Nat = 10_000; // Keep last 10,000 events
  // Upper bound on rows a single public query may return. limit = 0 means "the maximum".
  transient let max_query_page_size : Nat = 1_000;
  
  // === Debug/Logging Configuration ===
  stable var debug_mode : Bool = false; // Enable verbose debug logging

  // In-memory HashMap for balances; persisted via stable snapshot
  // Account utilities now in AccountUtils module
  private func accountHash(a : Types.Account) : Hash.Hash {
    AccountUtils.accountHash(a);
  };
  private func accountEq(a : Types.Account, b : Types.Account) : Bool {
    AccountUtils.accountEq(a, b);
  };

  // === Reward Exclusion Registry ===
  // Protocol and operational accounts excluded from holder rewards to protect user yields
  stable var reward_excluded_accounts : [Principal] = [];

  private func is_excluded_from_rewards(p : Principal) : Bool {
    var lo = 0;
    var hi = reward_excluded_accounts.size();
    while (lo < hi) {
      let mid = (lo + hi) / 2;
      switch (Principal.compare(p, reward_excluded_accounts[mid])) {
        case (#equal) return true;
        case (#less) hi := mid;
        case (#greater) lo := mid + 1;
      };
    };
    false;
  };

  stable var balances_snapshot : [(Types.Account, Nat)] = [];
  transient var balances : HashMap.HashMap<Types.Account, Nat> = HashMap.fromIter<Types.Account, Nat>(
    Iter.fromArray(balances_snapshot),
    Iter.size(Iter.fromArray(balances_snapshot)),
    accountEq,
    accountHash
  );

  stable var tracked_account_count : Nat = 0;

  // Pending Rewards Ledger
  stable var pending_rewards_snapshot : [(Types.Account, Nat)] = [];
  transient var pending_rewards : HashMap.HashMap<Types.Account, Nat> = HashMap.fromIter<Types.Account, Nat>(
    Iter.fromArray(pending_rewards_snapshot),
    Iter.size(Iter.fromArray(pending_rewards_snapshot)),
    accountEq,
    accountHash
  );

  // Transfers sent but not confirmed; settled at the start of each round
  stable var unknown_transfers : [UnknownTransfer] = [];
  // Unknown transfers past the 24h dedup window; need a manual ledger check
  stable var unresolved_transfers : [UnknownTransfer] = [];


  // All types are now imported from Types.mo module
  // Type aliases for convenience (using Types from Types.mo)
  type Account = Types.Account;
  type Mint = Types.Mint;
  type Transfer = Types.Transfer;
  type Burn = Types.Burn;
  type Approve = Types.Approve;
  type Transaction = Types.Transaction;
  type GetTransactionsResponse = Types.GetTransactionsResponse;
  type Token = Types.Token;
  type SwapPool = Types.SwapPool;
  type PoolBalanceProbe = actor {
    metadata : shared query () -> async {
      #ok : { token0 : { address : Text }; token1 : { address : Text } };
      #err : SwapPoolError;
    };
    getUserUnusedBalance : shared query Principal -> async {
      #ok : { balance0 : Nat; balance1 : Nat };
      #err : SwapPoolError;
    };
  };
  type DepositAndSwapArgs = Types.DepositAndSwapArgs;
  type SwapArgs = Types.SwapArgs;
  type DepositArgs = Types.DepositArgs;
  type SwapPoolResult = Types.SwapPoolResult;
  type SwapPoolError = Types.SwapPoolError;
  type ManualSwapOk = Types.ManualSwapOk;
  type ManualSwapResult = Types.ManualSwapResult;
  type Dex = Types.Dex;
  type TransferError = Types.TransferError;
  type TransferResult = Types.TransferResult;
  type UnknownTransfer = Types.UnknownTransfer;
  type WalletRewardRecord = Types.WalletRewardRecord;
  type ICPLedger = Types.ICPLedger;
  type CyclesManagementCanister = Types.CyclesManagementCanister;
  type NotifyTopUpResult = Types.NotifyTopUpResult;
  type NotifyError = Types.NotifyError;
  type DistributionResult = {
    totalAccounts : Nat; successful : Nat; failed : Nat; availableICP : Nat;
    totalUserBalances : Nat; distributedICP : Nat; feePerTransfer : Nat;
    results : [TransferResult]; distributionRound : Nat;
  };

  // Error constants are now in Types.Errors module
  // Using Types.Errors for all error messages
  
  private func assert_owner(caller : Principal) : () {
    if (caller != owner and not Principal.isController(caller)) { D.trap(Types.Errors.UNAUTHORIZED); };
  };

  // === Ingress Pre-Check (inspect_message) ===
  //
  // Runs on the receiving replica BEFORE consensus for every ingress update call.
  // A `false` here drops the message at zero cycle cost to this canister, so
  // unauthorized callers cannot burn cycles by hammering admin-only methods.
  //
  // DOS PROTECTION: Query methods MUST NEVER be submitted as update ingress calls.
  // If a client tries to use --update flag on a query method, we reject it here
  // to prevent expensive replication and DOS attacks. Query methods are read-only
  // and should always use the query ingress path (free, not replicated).
  //
  // Rules:
  // - Query methods: REJECTED if submitted as update ingress calls (DOS protection)
  // - Every update method: requires owner or controller. Anonymous is never either.
  //
  // Notes:
  // - This only filters ingress. Canister-to-canister calls bypass inspect, so
  //   every admin method MUST still call assert_owner(caller) internally.
  // - The `msg` variant must name every public method. Adding or renaming one
  //   without updating this list is a compile error, which is intentional.

  private func is_query_method(method : {
    #status : () -> ();
    #cycle_status : () -> ();
    #get_nonzero_accounts_page : () -> (Nat, Nat);
    #get_distribution_history : () -> (?Nat, ?Nat);
    #get_distribution_snapshot : () -> Nat;
    #get_recent_snapshots : () -> (Nat, ?Nat);
    #get_top_rewarded_wallets : () -> ();
    #get_unknown_transfers : () -> ();
    #get_pending_team_transfer : () -> ();
    #get_wallet_rewards : () -> Principal;
    #get_distribution_timer_info : () -> ();
    #is_distribution_in_progress : () -> ();
    #get_team_fee_config : () -> ();
    #get_team_fee_records : () -> (?Nat, ?Nat);
    #get_team_fee_record : () -> Nat;
    #get_team_fee_stats : () -> ();
    #get_token_cycle_status : () -> ();
    #get_recent_team_fee_records : () -> (Nat, ?Nat);
    #get_events : () -> (?Nat, ?Nat, { #No; #Yes });
    #get_recent_events : () -> (Nat, ?Nat);
    #get_event : () -> Nat;
    #get_events_range : () -> (Int, Int, ?Nat, ?Nat);
    #get_events_count : () -> ();
    #get_events_by_type : () -> (Types.EventTypeFilter, ?Nat, ?Nat, { #No; #Yes });
    #get_events_page : () -> (Nat, Nat);
    #calculate_estimated_rewards : () -> (Nat, Nat, Nat);
    #fetch_and_analyze : () -> ();
    #admin_set_owner : () -> Principal;
    #admin_set_token_canister : () -> Principal;
    #admin_set_parallel_transfer_limit : () -> Nat;
    #admin_set_min_reward_threshold : () -> Nat;
    #admin_set_team_fee_account : () -> Account;
    #admin_remove_team_fee_account : () -> ();
    #admin_start_token_cycle_timer : () -> ();
    #admin_stop_token_cycle_timer : () -> ();
    #admin_set_token_auto_topup : () -> Bool;
    #admin_set_token_min_cycles : () -> Nat;
    #admin_set_token_topup_amount : () -> Nat;
    #admin_set_icp_canister : () -> Principal;
    #admin_configure_swap : () -> (Principal, Principal, Nat, Nat);
    #admin_set_swap_zero_for_one : () -> Bool;
    #admin_set_pool_canister : () -> Principal;
    #admin_migrate_dex_to_pool : () -> ();
    #admin_set_token_fees : () -> (Nat, Nat);
    #admin_start_balance_sync_timer : () -> ();
    #admin_stop_balance_sync_timer : () -> ();
    #admin_set_balance_sync_interval : () -> Nat;
    #admin_reset_sync_index : () -> ();
    #admin_set_sync_index : () -> Nat;
    #admin_start_distribution_timer : () -> ();
    #admin_stop_distribution_timer : () -> ();
    #admin_set_distribution_interval : () -> Nat;
    #admin_start_swap_timer : () -> ();
    #admin_stop_swap_timer : () -> ();
    #admin_set_auto_topup_enabled : () -> Bool;
    #admin_set_min_cycles_threshold : () -> Nat;
    #admin_set_topup_amount_cycles : () -> Nat;
    #admin_set_min_icp_reserve : () -> Nat;
    #admin_set_target_canister_for_topup : () -> Principal;
    #get_can_cycles : () -> Principal;
    #admin_retry_pending_topup : () -> ();
    #check_and_topup_cycles : () -> ();
    #admin_retry_rollback : () -> ();
    #admin_tick : () -> ();
    #swap : () -> (SwapDirection, Nat);
    #get_rewards_preview : () -> (Nat, Nat);
    #distribute_rewards : () -> ();
    #admin_flush_pending_team_fee : () -> ();
    #admin_resolve_unresolved_transfer : () -> (Account, Nat, Nat64, Bool);
    #admin_resolve_team_transfer : () -> Bool;
    #admin_set_debug_mode : () -> Bool;
    #admin_set_max_events : () -> Nat;
    #admin_clear_events : () -> ();
    #get_registered_compounder_vaults : () -> ();
    #admin_register_compounder_vault : () -> Principal;
    #admin_deregister_compounder_vault : () -> Principal;
    #admin_set_reward_excluded_accounts : () -> [Principal];
    #admin_add_reward_excluded_account : () -> Principal;
    #admin_remove_reward_excluded_account : () -> Principal;
    #get_reward_excluded_accounts : () -> ();
    #get_distribution_stats : () -> ();
    #get_pending_recoveries : () -> ();
  }) : Bool {
    switch (method) {
      case (#status _) true;
      case (#cycle_status _) true;
      case (#get_nonzero_accounts_page _) true;
      case (#get_distribution_history _) true;
      case (#get_distribution_snapshot _) true;
      case (#get_recent_snapshots _) true;
      case (#get_top_rewarded_wallets _) true;
      case (#get_unknown_transfers _) true;
      case (#get_pending_team_transfer _) true;
      case (#get_wallet_rewards _) true;
      case (#get_distribution_timer_info _) true;
      case (#is_distribution_in_progress _) true;
      case (#get_team_fee_config _) true;
      case (#get_team_fee_records _) true;
      case (#get_team_fee_record _) true;
      case (#get_team_fee_stats _) true;
      case (#get_token_cycle_status _) true;
      case (#get_recent_team_fee_records _) true;
      case (#get_events _) true;
      case (#get_recent_events _) true;
      case (#get_event _) true;
      case (#get_events_range _) true;
      case (#get_events_count _) true;
      case (#get_events_by_type _) true;
      case (#get_reward_excluded_accounts _) true;
      case (#get_events_page _) true;
      case (#calculate_estimated_rewards _) true;
      case (#get_registered_compounder_vaults _) true;
      case (#get_distribution_stats _) true;
      case (#get_pending_recoveries _) true;
      case _ false;
    };
  };

  system func inspect({
    caller : Principal;
    msg : {
      // ---- query methods (public reads) ----
      #status : () -> ();
      #cycle_status : () -> ();
      #get_nonzero_accounts_page : () -> (Nat, Nat);
      #get_distribution_history : () -> (?Nat, ?Nat);
      #get_distribution_snapshot : () -> Nat;
      #get_recent_snapshots : () -> (Nat, ?Nat);
      #get_top_rewarded_wallets : () -> ();
      #get_unknown_transfers : () -> ();
      #get_pending_team_transfer : () -> ();
      #get_wallet_rewards : () -> Principal;
      #get_distribution_timer_info : () -> ();
    #is_distribution_in_progress : () -> ();
      #get_team_fee_config : () -> ();
      #get_team_fee_records : () -> (?Nat, ?Nat);
      #get_team_fee_record : () -> Nat;
      #get_team_fee_stats : () -> ();
      #get_token_cycle_status : () -> ();
      #get_recent_team_fee_records : () -> (Nat, ?Nat);
      #get_events : () -> (?Nat, ?Nat, { #No; #Yes });
      #get_recent_events : () -> (Nat, ?Nat);
      #get_event : () -> Nat;
      #get_events_range : () -> (Int, Int, ?Nat, ?Nat);
      #get_events_count : () -> ();
      #get_events_by_type : () -> (Types.EventTypeFilter, ?Nat, ?Nat, { #No; #Yes });
      #get_events_page : () -> (Nat, Nat);
      #calculate_estimated_rewards : () -> (Nat, Nat, Nat);
      #get_registered_compounder_vaults : () -> ();
      #get_distribution_stats : () -> ();
      #get_pending_recoveries : () -> ();

      // ---- update methods ----
      #fetch_and_analyze : () -> ();
      #admin_set_owner : () -> Principal;
      #admin_set_token_canister : () -> Principal;
      #admin_set_parallel_transfer_limit : () -> Nat;
      #admin_set_min_reward_threshold : () -> Nat;
      #admin_set_team_fee_account : () -> Account;
      #admin_remove_team_fee_account : () -> ();
      #admin_start_token_cycle_timer : () -> ();
      #admin_stop_token_cycle_timer : () -> ();
      #admin_set_token_auto_topup : () -> Bool;
      #admin_set_token_min_cycles : () -> Nat;
      #admin_set_token_topup_amount : () -> Nat;
      #admin_set_icp_canister : () -> Principal;
      #admin_configure_swap : () -> (Principal, Principal, Nat, Nat);
      #admin_set_swap_zero_for_one : () -> Bool;
      #admin_set_pool_canister : () -> Principal;
      #admin_migrate_dex_to_pool : () -> ();
      #admin_set_token_fees : () -> (Nat, Nat);
      #admin_start_balance_sync_timer : () -> ();
      #admin_stop_balance_sync_timer : () -> ();
      #admin_set_balance_sync_interval : () -> Nat;
      #admin_reset_sync_index : () -> ();
      #admin_set_sync_index : () -> Nat;
      #admin_start_distribution_timer : () -> ();
      #admin_stop_distribution_timer : () -> ();
      #admin_set_distribution_interval : () -> Nat;
      #admin_start_swap_timer : () -> ();
      #admin_stop_swap_timer : () -> ();
      #admin_set_auto_topup_enabled : () -> Bool;
      #admin_set_min_cycles_threshold : () -> Nat;
      #admin_set_topup_amount_cycles : () -> Nat;
      #admin_set_min_icp_reserve : () -> Nat;
      #admin_set_target_canister_for_topup : () -> Principal;
      #get_can_cycles : () -> Principal;
      #admin_retry_pending_topup : () -> ();
      #check_and_topup_cycles : () -> ();
      #admin_retry_rollback : () -> ();
      #admin_tick : () -> ();
      #swap : () -> (SwapDirection, Nat);
      #get_rewards_preview : () -> (Nat, Nat);
      #distribute_rewards : () -> ();
      #admin_flush_pending_team_fee : () -> ();
      #admin_resolve_unresolved_transfer : () -> (Account, Nat, Nat64, Bool);
      #admin_resolve_team_transfer : () -> Bool;
      #admin_set_debug_mode : () -> Bool;
      #admin_set_reward_excluded_accounts : () -> [Principal];
      #admin_add_reward_excluded_account : () -> Principal;
      #admin_remove_reward_excluded_account : () -> Principal;
      #get_reward_excluded_accounts : () -> ();
      #admin_set_max_events : () -> Nat;
      #admin_clear_events : () -> ();
      #admin_register_compounder_vault : () -> Principal;
      #admin_deregister_compounder_vault : () -> Principal;
    }
  }) : Bool {
    if (is_query_method(msg)) {
      // REJECT: Query method submitted as update ingress call (DOS protection)
      // Query methods should ONLY use the free query ingress path, never replication
      false;
    } else {
      // Update method: owner or controller only. Anonymous is never either.
      caller == owner or Principal.isController(caller);
    };
  };

  // === Structured Logging System ===
  
  // Log debug messages (only if debug_mode is enabled)
  private func log_debug(message : Text) : () {
    if (debug_mode) {
      Debug.print("[DEBUG] " # message);
    };
  };
  
  // Log info messages (always logged)
  private func log_info(message : Text) : () {
    Debug.print("[INFO] " # message);
  };
  
  // Log error messages (always logged)
  private func log_error(message : Text) : () {
    Debug.print("[ERROR] " # message);
  };
  
  // === Event Logging ===
  // Event logging now in LoggingHelpers module
  private func log_event(
    eventType : EventType,
    details : ?Text,
    caller : ?Principal
  ) : () {
    let state = {
      events = event_log;
      next_id = next_event_id;
      max_size = max_events;
    };
    
    let new_state = LoggingHelpers.add_event(state, eventType, details, caller);
    
    // Update actor state
    event_log := new_state.events;
    next_event_id := new_state.next_id;
  };

  // Fetches latest missing transactions (with fallback), then returns all valid accounts and balances
  public shared ({caller}) func fetch_and_analyze() : async {
    firstIndex : Nat;
    logLength : Nat;
    accounts : [{ account : Account; balance : Nat }];
  } {
    assert_owner(caller);
    // 1. Safe Force Sync: Try to get latest data, but don't crash if network is down
    try {
      ignore await step(max_per_tick);
    } catch (e) {
      // Log the failure so Admin knows the returned data is from the last successful timer sync
      log_event(
        #Error({ message = "Force sync failed in fetch_and_analyze, returning cached memory. Error: " # Error.message(e) }),
        ?("Falling back to live cached balances"),
        null
      );
    };

    // A failed step may have changed balances before throwing. Refresh the
    // tracked count on both the success and fallback paths.
    tracked_account_count := purge_untracked_balances();

    // 2. Prepare buffer for Candid-compatible Array
    let out = Buffer.Buffer<{ account : Account; balance : Nat }>(balances.size());
    
    // 3. Filter and format the data directly from our perfectly synced memory
    for ((account, balance) in balances.entries()) {
      // should_track_account hides canisters and the indexer itself
      if (should_track_account(account) and balance > 0) {
        out.add({ account = account; balance = balance });
      };
    };

    {
      firstIndex = 0;
      logLength = switch(lastProcessedIndex) { case null 0; case (?i) i };
      accounts = Buffer.toArray(out);
    }
  };

  // === Admin functions ===
  public shared ({ caller }) func admin_set_owner(new_owner : Principal) : async () {
    assert_owner(caller);
    let oldOwner = owner;
    owner := new_owner;
    log_event(
      #ConfigChanged({
        setting = "owner";
        oldValue = Principal.toText(oldOwner);
        newValue = Principal.toText(new_owner);
      }),
      null,
      ?caller
    );
  };

  /// Set the token canister ID for cycle monitoring, balance syncing, and reward distribution
  public shared ({ caller }) func admin_set_token_canister(canister_id : Principal) : async () {
    assert_owner(caller);
    let oldToken = token_canister;
    token_canister := ?canister_id;
    token_canister_id := ?canister_id;
    log_event(
      #ConfigChanged({
        setting = "token_canister_id";
        oldValue = switch (oldToken) {
          case (?id) Principal.toText(id);
          case (null) "null";
        };
        newValue = Principal.toText(canister_id);
      }),
      null,
      ?caller,
    );
  };

    public shared ({ caller }) func admin_register_compounder_vault(vault : Principal) : async Bool {
    assert_owner(caller);
    if (not is_registered_compounder_vault(vault)) {
      compounder_vaults := Array.append(compounder_vaults, [vault]);
      log_event(
        #ConfigChanged({
          setting = "compounder_vault_registered";
          oldValue = "";
          newValue = Principal.toText(vault);
        }),
        null,
        ?caller
      );
    };
    return true;
  };

  public shared ({ caller }) func admin_deregister_compounder_vault(vault : Principal) : async Bool {
    assert_owner(caller);
    compounder_vaults := Array.filter<Principal>(compounder_vaults, func(c) { c != vault });
    log_event(
      #ConfigChanged({
        setting = "compounder_vault_deregistered";
        oldValue = Principal.toText(vault);
        newValue = "";
      }),
      null,
      ?caller
    );
    return true;
  };

  public query ({ caller }) func get_registered_compounder_vaults() : async [Principal] {
    guard_query(caller);
    return compounder_vaults;
  };

  /// Configure the maximum number of parallel ICP transfers per batch
  /// 
  /// The ICP ledger allows approximately 50 parallel transfers per block per source account.
  /// This setting controls how many transfer calls are fired concurrently during distribution.
  /// 
  /// Performance impact:
  /// - Higher values (up to 50): Faster distribution, all transfers execute simultaneously
  /// - Lower values: Slower but more conservative, reduces concurrent load
  /// 
  /// @param limit - Number of parallel transfers (1-50)
  /// @throws "Parallel transfer limit should not exceed 50" if limit > 50
  /// @requires Owner authorization
  public shared ({ caller }) func admin_set_parallel_transfer_limit(limit : Nat) : async () {
    assert_owner(caller);
    if (limit == 0) { D.trap("Parallel transfer limit must be greater than 0"); };
    if (limit > 50) { D.trap("Parallel transfer limit should not exceed 50 due to ICP ledger constraints"); };
    let oldLimit = parallel_transfer_limit;
    parallel_transfer_limit := limit;
    log_event(
      #ConfigChanged({
        setting = "parallel_transfer_limit";
        oldValue = Nat.toText(oldLimit);
        newValue = Nat.toText(limit);
      }),
      null,
      ?caller
    );
  };

  public shared ({ caller }) func admin_set_min_reward_threshold(threshold : Nat) : async () {
    assert_owner(caller);
    let oldThreshold = min_reward_threshold;
    min_reward_threshold := threshold;
    log_event(
      #ConfigChanged({
        setting = "min_reward_threshold";
        oldValue = Nat.toText(oldThreshold);
        newValue = Nat.toText(threshold);
      }),
      null,
      ?caller
    );
  };

  // === Team Fee Configuration ===
  
  /// Set the team fee collection account
  /// Team receives a percentage of ICP before user distribution
  /// Set to null to disable team fee collection
  public shared ({ caller }) func admin_set_team_fee_account(account : Account) : async () {
    assert_owner(caller);
    let oldAccount = team_fee_account;
    team_fee_account := ?account;
    log_event(
      #ConfigChanged({
        setting = "team_fee_account";
        oldValue = switch (oldAccount) { 
          case (?acc) Principal.toText(acc.owner); 
          case (null) "null" 
        };
        newValue = Principal.toText(account.owner);
      }),
      null,
      ?caller
    );
  };

  /// Remove the team fee account (disables team fee collection)
  public shared ({ caller }) func admin_remove_team_fee_account() : async () {
    assert_owner(caller);
    let oldAccount = team_fee_account;
    team_fee_account := null;
    log_event(
      #ConfigChanged({
        setting = "team_fee_account";
        oldValue = switch (oldAccount) { 
          case (?acc) Principal.toText(acc.owner); 
          case (null) "null" 
        };
        newValue = "null";
      }),
      null,
      ?caller
    );
  };

  // === Token Cycle Auto Top-up Admin Functions ===
  
  /// Start the token cycle monitoring timer (runs every 60 seconds)
  public shared ({ caller }) func admin_start_token_cycle_timer() : async Text {
    assert_owner(caller);
    
    if (token_cycle_timer_running) {
      return "Token cycle timer already running";
    };
    
    // Create recurring timer (60 seconds)
    token_cycle_timer_id := ?Timer.recurringTimer<system>(
      #seconds(60),
      token_cycle_check_callback
    );
    token_cycle_timer_running := true;
    
    log_event(
      #Info({ message = "Token cycle monitoring timer started" }),
      null,
      ?caller
    );
    "Token cycle timer started"
  };

  /// Stop the token cycle monitoring timer
  public shared ({ caller }) func admin_stop_token_cycle_timer() : async Text {
    assert_owner(caller);
    
    switch (token_cycle_timer_id) {
      case (null) {};
      case (?id) { Timer.cancelTimer(id) };
    };
    
    token_cycle_timer_id := null;
    token_cycle_timer_running := false;
    
    log_event(
      #Info({ message = "Token cycle monitoring timer stopped" }),
      null,
      ?caller
    );
    "Token cycle timer stopped"
  };

  /// Enable or disable automatic token cycle top-up
  public shared ({ caller }) func admin_set_token_auto_topup(enabled : Bool) : async () {
    assert_owner(caller);
    let oldValue = token_auto_topup_enabled;
    token_auto_topup_enabled := enabled;
    log_event(
      #ConfigChanged({
        setting = "token_auto_topup_enabled";
        oldValue = if (oldValue) "true" else "false";
        newValue = if (enabled) "true" else "false";
      }),
      null,
      ?caller
    );
  };

  /// Set the minimum cycle threshold for token top-up
  public shared ({ caller }) func admin_set_token_min_cycles(threshold : Nat) : async () {
    assert_owner(caller);
    let oldValue = token_min_cycles_threshold;
    token_min_cycles_threshold := threshold;
    log_event(
      #ConfigChanged({
        setting = "token_min_cycles_threshold";
        oldValue = Nat.toText(oldValue);
        newValue = Nat.toText(threshold);
      }),
      null,
      ?caller
    );
  };

  /// Set the amount of cycles to send in each top-up
  public shared ({ caller }) func admin_set_token_topup_amount(amount : Nat) : async () {
    assert_owner(caller);
    let oldValue = token_topup_cycles_amount;
    token_topup_cycles_amount := amount;
    log_event(
      #ConfigChanged({
        setting = "token_topup_cycles_amount";
        oldValue = Nat.toText(oldValue);
        newValue = Nat.toText(amount);
      }),
      null,
      ?caller
    );
  };

  // === Swap Configuration ===
  public shared ({ caller }) func admin_set_icp_canister(icp_canister : Principal) : async () {
    assert_owner(caller);
    let oldIcp = icp_canister_id;
    icp_canister_id := ?icp_canister;
    log_event(
      #ConfigChanged({
        setting = "icp_canister";
        oldValue = switch (oldIcp) { case (?icp) Principal.toText(icp); case (null) "null" };
        newValue = Principal.toText(icp_canister);
      }),
      null,
      ?caller
    );
  };

  public shared ({ caller }) func admin_configure_swap(
    dex_canister : Principal,
    icp_canister : Principal,
    swap_threshold : Nat,
    swap_interval_minutes_param : Nat
  ) : async () {
    assert_owner(caller);
    pool_canister_id := ?dex_canister;
    dex_canister_id := ?dex_canister;  // DEPRECATED: Keep for backward compatibility only
    icp_canister_id := ?icp_canister;
    swap_threshold_amount := swap_threshold;
    swap_interval_minutes := swap_interval_minutes_param;
    tracked_account_count := purge_untracked_balances();
    log_event(
      #ConfigChanged({
        setting = "swap_config";
        oldValue = "updated";
        newValue = "pool: " # Principal.toText(dex_canister);
      }),
      null,
      ?caller
    );
  };

  public shared ({ caller }) func admin_set_swap_zero_for_one(flag : Bool) : async () {
    assert_owner(caller);
    let oldFlag = swap_zero_for_one;
    swap_zero_for_one := flag;
    log_event(
      #ConfigChanged({
        setting = "swap_zero_for_one";
        oldValue = if (oldFlag) "true" else "false";
        newValue = if (flag) "true" else "false";
      }),
      null,
      ?caller
    );
  };

  public shared ({ caller }) func admin_set_pool_canister(pool : Principal) : async () {
    if (caller != owner and not Principal.isController(caller)) {
      D.trap("Unauthorized");
    };
    let oldPool = pool_canister_id;
    pool_canister_id := ?pool;
    dex_canister_id := ?pool;  // Keep for backward compatibility (DEPRECATED)
    tracked_account_count := purge_untracked_balances();
    log_event(
      #ConfigChanged({
        setting = "pool_canister";
        oldValue = switch (oldPool) { case (?p) Principal.toText(p); case (null) "null" };
        newValue = Principal.toText(pool);
      }),
      null,
      ?caller
    );
  };
  
  // Migration helper: Migrate dex_canister_id to pool_canister_id if pool_canister_id is not set
  public shared ({ caller }) func admin_migrate_dex_to_pool() : async () {
    assert_owner(caller);
    switch (dex_canister_id) {
      case (?dex) {
        if (pool_canister_id == null) {
          pool_canister_id := ?dex;
          log_event(
            #ConfigChanged({
              setting = "migrate_dex_to_pool";
              oldValue = "dex_canister_id: " # Principal.toText(dex);
              newValue = "pool_canister_id: " # Principal.toText(dex);
            }),
            ?("Migrated dex_canister_id to pool_canister_id"),
            ?caller
          );
        } else {
          // Already migrated, just clear the old value
          dex_canister_id := null;
          log_event(
            #ConfigChanged({
              setting = "clear_dex_canister_id";
              oldValue = "deprecated";
              newValue = "cleared";
            }),
            ?("Cleared deprecated dex_canister_id"),
            ?caller
          );
        };
      };
      case (null) {
        // Nothing to migrate
        log_event(
          #Info({ message = "No dex_canister_id to migrate" }),
          null,
          ?caller
        );
      };
    };
  };

  public shared ({ caller }) func admin_set_token_fees(icg_fee : Nat, icp_fee : Nat) : async () {
    assert_owner(caller);
    let oldIcgFee = icg_token_fee;
    let oldIcpFee = icp_token_fee;
    icg_token_fee := icg_fee;
    icp_token_fee := icp_fee;
    log_event(
      #ConfigChanged({
        setting = "token_fees";
        oldValue = "ICG: " # Nat.toText(oldIcgFee) # ", ICP: " # Nat.toText(oldIcpFee);
        newValue = "ICG: " # Nat.toText(icg_fee) # ", ICP: " # Nat.toText(icp_fee);
      }),
      null,
      ?caller
    );
  };

  // === Balance Sync Timer (backward compatibility wrappers) ===
  public shared ({ caller }) func admin_start_balance_sync_timer() : async () {
    assert_owner(caller);
    switch (start_timer_internal(#BalanceSync, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  public shared ({ caller }) func admin_stop_balance_sync_timer() : async () {
    assert_owner(caller);
    switch (stop_timer_internal(#BalanceSync, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  public shared ({ caller }) func admin_set_balance_sync_interval(minutes : Nat) : async () {
    assert_owner(caller);
    switch (set_timer_interval_internal(#BalanceSync, minutes, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  /// Admin: Set the list of accounts excluded from receiving rewards
  public shared ({ caller }) func admin_set_reward_excluded_accounts(accounts : [Principal]) : async Bool {
    assert_owner(caller);
    reward_excluded_accounts := Array.sort<Principal>(accounts, Principal.compare);
    tracked_account_count := purge_untracked_balances();
    return true;
  };

  /// Admin: Add a single account to excluded list
  public shared ({ caller }) func admin_add_reward_excluded_account(account : Principal) : async Bool {
    assert_owner(caller);
    if (not is_excluded_from_rewards(account)) {
      reward_excluded_accounts := Array.sort<Principal>(
        Array.append<Principal>(reward_excluded_accounts, [account]),
        Principal.compare
      );
      tracked_account_count := purge_untracked_balances();
    };
    return true;
  };

  /// Admin: Remove an account from excluded list
  public shared ({ caller }) func admin_remove_reward_excluded_account(account : Principal) : async Bool {
    assert_owner(caller);
    reward_excluded_accounts := Array.filter<Principal>(reward_excluded_accounts, func(p) { p != account });
    update_tracked_account_count();
    return true;
  };

  /// Admin: Get the list of accounts excluded from receiving rewards
  public query ({ caller }) func get_reward_excluded_accounts() : async [Principal] {
    guard_query(caller);
    assert_owner(caller);
    return reward_excluded_accounts;
  };

  /// Reset the sync index to force complete reprocessing of all token transactions
  /// 
  /// Use cases:
  /// - After canister upgrade that cleared the balances map
  /// - When balance tracking logic has been updated
  /// - To recover from sync corruption or data loss
  /// 
  /// What happens:
  /// 1. Sets lastProcessedIndex to null (starts from transaction 0)
  /// 2. Next admin_tick() will reprocess all transactions from the beginning
  /// 3. Balances map will be rebuilt from scratch by processing all token transactions
  /// 
  /// Note: This is safe to call - it only resets the sync pointer, doesn't delete data
  /// 
  /// @requires Owner authorization
  public shared ({ caller }) func admin_reset_sync_index() : async () {
    assert_owner(caller);
    lastProcessedIndex := null;
    log_event(
      #ConfigChanged({
        setting = "lastProcessedIndex";
        oldValue = "reset";
        newValue = "null";
      }),
      null,
      ?caller
    );
  };

  /// Admin function to manually set the last processed index to a specific value.
  /// Useful for skipping archived transactions or starting from a specific point.
  /// 
  /// @param index The index to set as the last processed index (next tick will start from index + 1)
  /// @requires Owner authorization
  public shared ({ caller }) func admin_set_sync_index(index : Nat) : async () {
    assert_owner(caller);
    let oldValue = switch (lastProcessedIndex) {
      case (null) "null";
      case (?i) Nat.toText(i);
    };
    lastProcessedIndex := ?index;
    log_event(
      #ConfigChanged({
        setting = "lastProcessedIndex";
        oldValue = oldValue;
        newValue = Nat.toText(index);
      }),
      null,
      ?caller
    );
  };

  // Internal callback for balance sync timer
  private func balance_sync_timer_callback() : async () {
    if (distribution_in_progress) { return };
    // An idle tick changes nothing in balances, so it skips the O(n) purge.
    // A failed tick still purges: it may have written some balances before failing.
    var balancesChanged = true;
    try {
      let result = await step(max_per_tick);
      balancesChanged := result.transactionsProcessed > 0;

      // Reset failure counter on successful sync
      sync_fail_streak := 0;

      // [LOG OPTIMIZATION]: Only log when there is actual activity.
      // Idle ticks (transactionsProcessed = 0, accountsSynced = 0) are skipped
      // to prevent log spam and preserve space for important events.
      if (result.transactionsProcessed > 0 or result.accountsSynced > 0) {
        log_event(
          #BalanceSyncCompleted({
            accountsSynced = result.accountsSynced;
            transactionsProcessed = result.transactionsProcessed;
            lastIndex = lastProcessedIndex;
          }),
          ?("Automatic sync from timer.\nTracked accounts: " # Nat.toText(balances.size())),
          null
        );
      };
    } catch (e) {
      sync_fail_streak += 1;

      log_event(
        #BalanceSyncFailed({ error = Error.message(e) }),
        ?("Consecutive failures: " # Nat.toText(sync_fail_streak)),
        null
      );

      // Auto-pause mechanism: Halt reward distribution if balances are severely out of sync.
      // Prevents distributing rewards based on stale account balances after 3 consecutive failures.
      if (sync_fail_streak >= 3) {
        ignore stop_timer_internal(#Distribution, Principal.fromActor(this));
        log_event(
          #Error({ message = "Distribution AUTO-PAUSED: sync failed 3 consecutive times" }),
          null,
          null
        );
      };
    };
    if (balancesChanged) {
      tracked_account_count := purge_untracked_balances();
    };
  };

  // === Distribution Timer (backward compatibility wrappers) ===
  public shared ({ caller }) func admin_start_distribution_timer() : async () {
    assert_owner(caller);
    switch (start_timer_internal(#Distribution, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  public shared ({ caller }) func admin_stop_distribution_timer() : async () {
    assert_owner(caller);
    switch (stop_timer_internal(#Distribution, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  public shared ({ caller }) func admin_set_distribution_interval(minutes : Nat) : async () {
    assert_owner(caller);
    switch (set_timer_interval_internal(#Distribution, minutes, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  // Internal callback for distribution timer (bypasses caller check)
  private func distribution_timer_callback() : async () {
    // Call internal distribution function with error handling
    try {
      ignore await distribute_rewards_impl();
    } catch (e) {
      // Log error and continue - don't let callback trap
      log_event(
        #Error({ message = "Distribution timer callback failed: " # Error.message(e) }),
        ?("Error code: " # debug_show(Error.code(e))),
        null
      );
    };
  };

  private func is_token_cycle_problem(result : Text) : Bool {
    result == "indexer_low" or result == "all_refunded" or result == "check_failed";
  };

  // Event policy for the 60 s token cycle check. A problem is logged on its first failed check and then
  // on every 5th consecutive one (about every 5 min). A healthy check logs nothing, except a one-time
  // "recovered" after a problem and one heartbeat per day. The current state is always in get_token_cycle_status.
  private func record_token_cycle_result(result : Text, message : Text, details : Text) : () {
    let wasProblem = is_token_cycle_problem(token_last_result);
    token_last_result := result;

    if (is_token_cycle_problem(result)) {
      token_consecutive_failures += 1;
      if (token_consecutive_failures == 1 or token_consecutive_failures % 5 == 0) {
        log_event(
          #Error({ message = message }),
          ?(details # " | Consecutive failed checks: " # Nat.toText(token_consecutive_failures)),
          null
        );
      };
    } else {
      token_consecutive_failures := 0;
      if (result == "healthy") {
        let now = Time.now();
        if (wasProblem) {
          log_event(#Info({ message = "Token cycle check recovered: " # message }), null, null);
          last_token_heartbeat := now;
        } else if (now - last_token_heartbeat >= 86_400_000_000_000) {
          log_event(#Info({ message = "Token cycle check healthy (daily heartbeat): " # message }), null, null);
          last_token_heartbeat := now;
        };
      };
    };
  };

  // Internal callback for token cycle monitoring timer
  private func token_cycle_check_callback() : async () {
    if (not token_auto_topup_enabled) { return };
    if (Time.now() < token_topup_lock_expires) { return }; 
    
    token_topup_lock_expires := Time.now() + 300_000_000_000;
    last_token_cycle_check := Time.now();
    
    switch (token_canister_id) {
      case (null) { 
        token_topup_lock_expires := 0;
        return 
      }; // No token configured
      case (?tokenId) {
        try {
          // Query token's cycle balance
          let token_actor = actor(Principal.toText(tokenId)) : actor {
            get_cycles_balance : query () -> async Nat;
            deposit_cycles : () -> async ();
          };
          
          let token_balance = await token_actor.get_cycles_balance();
          last_token_balance_seen := token_balance;

          // Check if below threshold
          if (token_balance < token_min_cycles_threshold) {
            // Check if we have enough cycles to send (keep 100B buffer)
            let our_balance = ExperimentalCycles.balance();
            
            if (our_balance >= (token_topup_cycles_amount + 100_000_000_000)) {
              // Send cycles directly to token (no ICP conversion needed)
              ExperimentalCycles.add<system>(token_topup_cycles_amount);
              await token_actor.deposit_cycles();
              let refunded = ExperimentalCycles.refunded();

              if (refunded < token_topup_cycles_amount) {
                let actualSent = token_topup_cycles_amount - refunded;
              
                // Update tracking
                total_token_cycles_sent += actualSent;
                token_topup_count += 1;
                last_token_topup_timestamp := Time.now();
                
                log_event(
                  #Info({ message = "Token topped up with " # Nat.toText(actualSent) # " cycles (balance was " # Nat.toText(token_balance) # ")" }),
                  null,
                  null
                );
                record_token_cycle_result("topped_up", "", "");
              } else {
                record_token_cycle_result(
                  "all_refunded",
                  "Insufficient cycles to top up token (All refunded)",
                  "Indexer balance: " # Nat.toText(our_balance)
                );
                token_topup_failures += 1;
              };
            } else {
              // Indexer doesn't have enough cycles to send
              record_token_cycle_result(
                "indexer_low",
                "Insufficient Indexer cycles to top up token",
                "Our balance: " # Nat.toText(our_balance)
              );
            };
          } else {
            // Token balance is healthy
            record_token_cycle_result("healthy", "balance " # Nat.toText(token_balance) # " cycles", "");
          };
        } catch (e) {
          record_token_cycle_result("check_failed", "Token cycle check failed: " # Error.message(e), "Token query or deposit call failed");
          token_topup_failures += 1;
        };
        token_topup_lock_expires := 0;
      };
    };
  };

  // === Swap Timer (backward compatibility wrappers) ===
  public shared ({ caller }) func admin_start_swap_timer() : async () {
    assert_owner(caller);
    switch (start_timer_internal(#Swap, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  public shared ({ caller }) func admin_stop_swap_timer() : async () {
    assert_owner(caller);
    switch (stop_timer_internal(#Swap, caller)) {
      case (#ok(_)) {};
      case (#err(msg)) D.trap(msg);
    };
  };

  // === Cycle Management Admin Functions ===
  
  public shared ({ caller }) func admin_set_auto_topup_enabled(enabled : Bool) : async () {
    assert_owner(caller);
    let oldValue = auto_topup_enabled;
    auto_topup_enabled := enabled;
    log_event(
      #ConfigChanged({
        setting = "auto_topup_enabled";
        oldValue = if (oldValue) "true" else "false";
        newValue = if (enabled) "true" else "false";
      }),
      null,
      ?caller
    );
  };
  
  public shared ({ caller }) func admin_set_min_cycles_threshold(threshold : Nat) : async () {
    assert_owner(caller);
    let oldValue = min_cycles_threshold;
    min_cycles_threshold := threshold;
    log_event(
      #ConfigChanged({
        setting = "min_cycles_threshold";
        oldValue = Nat.toText(oldValue);
        newValue = Nat.toText(threshold);
      }),
      null,
      ?caller
    );
  };
  
  public shared ({ caller }) func admin_set_topup_amount_cycles(amount : Nat) : async () {
    assert_owner(caller);
    let oldValue = topup_amount_cycles;
    topup_amount_cycles := amount;
    log_event(
      #ConfigChanged({
        setting = "topup_amount_cycles";
        oldValue = Nat.toText(oldValue);
        newValue = Nat.toText(amount);
      }),
      null,
      ?caller
    );
  };
  
  public shared ({ caller }) func admin_set_min_icp_reserve(reserve : Nat) : async () {
    assert_owner(caller);
    let oldValue = min_icp_reserve;
    min_icp_reserve := reserve;
    log_event(
      #ConfigChanged({
        setting = "min_icp_reserve";
        oldValue = Nat.toText(oldValue);
        newValue = Nat.toText(reserve);
      }),
      null,
      ?caller
    );
  };
  
  public shared ({ caller }) func admin_set_target_canister_for_topup(canister : Principal) : async () {
    assert_owner(caller);
    let oldValue = target_canister_for_topup;
    target_canister_for_topup := ?canister;
    log_event(
      #ConfigChanged({
        setting = "target_canister_for_topup";
        oldValue = switch (oldValue) { case (?p) Principal.toText(p); case (null) "null" };
        newValue = Principal.toText(canister);
      }),
      null,
      ?caller
    );
  };

  // === Generic Timer Management ===
  
  // Timer type variant for unified timer management
  private type TimerType = { #BalanceSync; #Distribution; #Swap };
  
  // Get timer ID based on type
  private func get_timer_id(timerType : TimerType) : ?Timer.TimerId {
    switch (timerType) {
      case (#BalanceSync) balance_sync_timer_id;
      case (#Distribution) distribution_timer_id;
      case (#Swap) swap_timer_id;
    };
  };
  
  // Set timer ID based on type
  private func set_timer_id(timerType : TimerType, id : ?Timer.TimerId) : () {
    switch (timerType) {
      case (#BalanceSync) balance_sync_timer_id := id;
      case (#Distribution) distribution_timer_id := id;
      case (#Swap) swap_timer_id := id;
    };
  };
  
  // Get timer running state based on type
  private func get_timer_running(timerType : TimerType) : Bool {
    switch (timerType) {
      case (#BalanceSync) balance_sync_timer_running;
      case (#Distribution) distribution_timer_running;
      case (#Swap) swap_timer_running;
    };
  };
  
  // Set timer running state based on type
  private func set_timer_running(timerType : TimerType, running : Bool) : () {
    switch (timerType) {
      case (#BalanceSync) balance_sync_timer_running := running;
      case (#Distribution) distribution_timer_running := running;
      case (#Swap) swap_timer_running := running;
    };
  };
  
  // Get timer interval based on type
  private func get_timer_interval(timerType : TimerType) : Nat {
    switch (timerType) {
      case (#BalanceSync) balance_sync_interval_minutes;
      case (#Distribution) distribution_interval_minutes;
      case (#Swap) swap_interval_minutes;
    };
  };
  
  // Set timer interval based on type
  private func set_timer_interval(timerType : TimerType, minutes : Nat) : () {
    switch (timerType) {
      case (#BalanceSync) balance_sync_interval_minutes := minutes;
      case (#Distribution) distribution_interval_minutes := minutes;
      case (#Swap) swap_interval_minutes := minutes;
    };
  };
  
  // Get timer name for logging
  private func get_timer_name(timerType : TimerType) : Text {
    switch (timerType) {
      case (#BalanceSync) "balance_sync";
      case (#Distribution) "distribution";
      case (#Swap) "swap";
    };
  };
  
  // Get timer setting name for config changes
  private func get_timer_setting_name(timerType : TimerType) : Text {
    switch (timerType) {
      case (#BalanceSync) "balance_sync_interval_minutes";
      case (#Distribution) "distribution_interval_minutes";
      case (#Swap) "swap_interval_minutes";
    };
  };
  
  // Validate prerequisites for starting a timer
  private func validate_timer_prerequisites(timerType : TimerType) : Result.Result<(), Text> {
    switch (timerType) {
      case (#BalanceSync) {
        if (token_canister == null) {
          return #err("Token canister must be configured first");
        };
        #ok(());
      };
      case (#Distribution) {
        if (icp_canister_id == null or token_canister == null) {
          return #err("ICP and Token canisters must be configured first");
        };
        #ok(());
      };
      case (#Swap) {
        if ((pool_canister_id == null and dex_canister_id == null) or icp_canister_id == null or token_canister == null) {
          return #err("Pool, ICP, and Token canisters must be configured first");
        };
        #ok(());
      };
    };
  };
  
  // Generic timer start function
  // Note: Must be called from a context with system capability (e.g., public shared functions)
  private func start_timer_internal<system>(timerType : TimerType, caller : Principal) : Result.Result<(), Text> {
    // Validate prerequisites
    switch (validate_timer_prerequisites(timerType)) {
      case (#err(msg)) return #err(msg);
      case (#ok(_)) {};
    };
    
    // Check if already running
    if (get_timer_id(timerType) != null) {
      return #err(get_timer_name(timerType) # " timer already running");
    };
    
    // Get interval and create timer with appropriate callback
    let intervalMinutes = get_timer_interval(timerType);
    let intervalSeconds = intervalMinutes * 60;
    
    // Create callback based on timer type (inline to preserve system capability)
    let callback = switch (timerType) {
      case (#BalanceSync) {
        func() : async () {
          await balance_sync_timer_callback();
        };
      };
      case (#Distribution) {
        func() : async () {
          await distribution_timer_callback();
        };
      };
      case (#Swap) {
        func() : async () {
          await swap_icg_for_icp_internal();
        };
      };
    };
    
    let timerId = Timer.recurringTimer<system>(#seconds(intervalSeconds), callback);
    set_timer_id(timerType, ?timerId);
    set_timer_running(timerType, true);

    if (timerType == #Distribution) {
      distribution_timer_started_timestamp := Time.now();
    };

    log_event(
      #TimerStarted({ timer = get_timer_name(timerType) }),
      ?("Interval: " # Nat.toText(intervalMinutes) # " minutes"),
      ?caller
    );
    
    #ok(());
  };
  
  // Generic timer stop function
  private func stop_timer_internal(timerType : TimerType, caller : Principal) : Result.Result<(), Text> {
    switch (get_timer_id(timerType)) {
      case (?id) {
        Timer.cancelTimer(id);
        set_timer_id(timerType, null);
        set_timer_running(timerType, false);
        log_event(#TimerStopped({ timer = get_timer_name(timerType) }), null, ?caller);
        #ok(());
      };
      case (null) {
        #err(get_timer_name(timerType) # " timer not running");
      };
    };
  };
  
  // Generic timer interval setter function
  private func set_timer_interval_internal(timerType : TimerType, minutes : Nat, caller : Principal) : Result.Result<(), Text> {
    if (minutes == 0) {
      return #err("Interval must be > 0");
    };
    
    let oldInterval = get_timer_interval(timerType);
    set_timer_interval(timerType, minutes);
    
    log_event(
      #ConfigChanged({
        setting = get_timer_setting_name(timerType);
        oldValue = Nat.toText(oldInterval);
        newValue = Nat.toText(minutes);
      }),
      null,
      ?caller
    );
    
    #ok(());
  };
  
  // === Helper Functions for ICPSwap ===
  
  // Get all required canister IDs in one place (single source of truth)
  private func get_canister_ids() : Result.Result<{ token : Principal; pool : Principal; icp : Principal }, Text> {
    let token = switch (token_canister) {
      case (?t) t;
      case (null) return #err(Types.Errors.TOKEN_CANISTER_NOT_CONFIGURED);
    };
    
    let pool = switch (pool_canister_id) {
      case (?p) p;
      case (null) {
        // Fallback to dex_canister_id for backward compatibility
        switch (dex_canister_id) {
          case (?d) d;
          case (null) return #err(Types.Errors.POOL_CANISTER_NOT_CONFIGURED);
        };
      };
    };
    
    let icp = switch (icp_canister_id) {
      case (?icp) icp;
      case (null) return #err("ICP canister not configured");
    };
    
    #ok({ token; pool; icp });
  };
  
  // Generic approval function - now in SwapHelpers module
  private func approve_token_spending(
    tokenType : { #ICG; #ICP },
    tokenCanister : Principal,
    pool : Principal,
    amount : Nat,
    tokenFee : Nat
  ) : async Result.Result<Nat, Text> {
    await SwapHelpers.approve_token_spending(
      tokenType,
      tokenCanister,
      pool,
      amount,
      tokenFee,
      log_debug,
      log_error
    );
  };

  // === Cycle Management Functions ===
  
  /// Compute CMC subaccount for a target canister
  /// Required for top-up flow: Transfer ICP → CMC subaccount → notify_top_up
  private func compute_cmc_subaccount(targetCanister : Principal) : [Nat8] {
    let principalBytes = Blob.toArray(Principal.toBlob(targetCanister));
    Array.tabulate<Nat8>(32, func(i : Nat) : Nat8 {
      if (i >= principalBytes.size() + 1) 0
      else if (i == 0) Nat8.fromNat(principalBytes.size())
      else principalBytes[i - 1]
    });
  };
  
  /// Get canister cycle balance using IC management canister
  private func get_canister_cycles(canisterId : Principal) : async Result.Result<Nat, Text> {
    try {
      let IC = actor("aaaaa-aa") : actor {
        canister_status : shared ({ canister_id : Principal }) -> async {
          cycles : Nat;
          status : { #running; #stopping; #stopped };
          memory_size : Nat;
          settings : {
            controllers : [Principal];
            compute_allocation : Nat;
            memory_allocation : Nat;
            freezing_threshold : Nat;
          };
        };
      };
      
      let status = await IC.canister_status({ canister_id = canisterId });
      #ok(status.cycles)
    } catch (e) {
      #err("Failed to get canister status: " # Error.message(e))
    }
  };



//public functoin to return the canister cycles 
  public shared ({ caller }) func get_can_cycles(canister_id:Principal):async Result.Result<Nat,Text>{
    assert_owner(caller);
  return await get_canister_cycles(canister_id)
};

  /// Calculate ICP e8s needed for desired cycles amount using CMC conversion rate
  /// Based on BoBits implementation
  private func calculate_icp_for_cycles(cyclesWanted : Nat) : async Result.Result<Nat, Text> {
    try {
      let cmc : CyclesManagementCanister = actor(Types.CMC_CANISTER_ID);
      let conversionRate = await cmc.get_icp_xdr_conversion_rate();
      
      let xdr_permyriad_per_icp = conversionRate.data.xdr_permyriad_per_icp;
      
      // From BoBits: cycles_per_xdr = 1T, calculate ICP needed
      // Formula: ICP = (cycles * xdr_per_icp) / cycles_per_xdr
      // xdr_per_icp = 10000 / xdr_permyriad_per_icp
      let cycles_per_xdr : Nat = 1_000_000_000_000; // 1 trillion cycles per XDR
      let e8s_per_icp : Nat = 100_000_000; // 100 million e8s per ICP
      
      // Calculate ICP e8s needed
      let numerator = cyclesWanted * 10000 * e8s_per_icp;
      let denominator = Nat64.toNat(xdr_permyriad_per_icp) * cycles_per_xdr;
      
      // Use ceiling division (A + B - 1) / B to round up fractions.
      // This prevents the calculated ICP from rounding down (truncating), which would cause
      // the Cycles Minting Canister (CMC) to reject the minting request due to under-funding.
      let icpNeeded = if (denominator > 0) {
        (numerator + denominator - 1) / denominator
      } else {
        0
      };
      
      log_debug(
        "[Cycles] ICP calculation - Cycles wanted: " # Nat.toText(cyclesWanted) 
        # ", XDR rate: " # Nat64.toText(xdr_permyriad_per_icp)
        # ", ICP needed: " # Nat.toText(icpNeeded) # " e8s"
      );
      
      #ok(icpNeeded)
    } catch (e) {
      #err("Failed to calculate ICP for cycles: " # Error.message(e))
    }
  };
  
  /// Convert Principal + Subaccount to legacy AccountIdentifier format
  /// Required for legacy ICP ledger transfer() function
  private func account_identifier(principal : Principal, subaccount : Blob) : async Text {
    // Use ICP ledger's account_identifier query method
    let icpCanister = switch (icp_canister_id) {
      case (?icp) icp;
      case (null) return "";
    };
    let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
    let accountIdBlob = await icpLedger.account_identifier({
      owner = principal;
      subaccount = ?subaccount;
    });
    
    // Convert Blob to hex string
    let bytes = Blob.toArray(accountIdBlob);
    let hexChars = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"];
    var hexText = "";
    for (byte in bytes.vals()) {
      let high = Nat8.toNat(byte / 16);
      let low = Nat8.toNat(byte % 16);
      hexText #= hexChars[high];
      hexText #= hexChars[low];
    };
    hexText
  };

  /// Top up a canister with cycles by converting ICP via CMC
  /// Follows BoBits pattern: Transfer ICP to CMC subaccount → notify_top_up
  /// IMPORTANT: Uses legacy ICP ledger transfer() NOT icrc1_transfer()!
  private func topup_canister_with_icp(
    icpAmount : Nat,
    targetCanister : Principal
  ) : async Result.Result<{ cyclesDeposited : Nat; blockIndex : Nat }, Text> {
    
    log_debug("[Cycles] === topup_canister_with_icp START ===");
    log_debug("[Cycles] ICP Amount: " # Nat.toText(icpAmount) # " e8s");
    log_debug("[Cycles] Target: " # Principal.toText(targetCanister));
    
    // Get ICP canister
    let icpCanister = switch (icp_canister_id) {
      case (?icp) icp;
      case (null) return #err(Types.Errors.ICP_CANISTER_NOT_SET);
    };
    
    // Step 1: Compute CMC subaccount for target canister
    let cmcSubaccount = compute_cmc_subaccount(targetCanister);
    log_debug("[Cycles] CMC subaccount computed");
    
    // Step 2: Get CMC AccountIdentifier as Blob
    let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
    let cmcAccountIdBlob = await icpLedger.account_identifier({
      owner = Principal.fromText(Types.CMC_CANISTER_ID);
      subaccount = ?Blob.fromArray(cmcSubaccount);
    });
    log_debug("[Cycles] CMC AccountIdentifier obtained");
    
    // Step 3: Transfer ICP to CMC using LEGACY transfer() function
    log_debug("[Cycles] Transferring ICP to CMC using legacy transfer()...");
    // CMC expects memo 0x50555054 (ASCII "TOPT") as Nat64 in legacy transfer
    let topupMemo : Nat64 = 0x50555054;
    
    let transferResult = await icpLedger.transfer({
      to = cmcAccountIdBlob;  // Use Blob directly, not hex Text
      fee = { e8s = Nat64.fromNat(icp_token_fee) };
      memo = topupMemo;
      from_subaccount = null;
      amount = { e8s = Nat64.fromNat(icpAmount) };
      created_at_time = null;
    });
    
    // Legacy transfer returns Nat64 block index on success
    let blockIndex = switch (transferResult) {
      case (#Ok(blockIdx)) {
        let idx = Nat64.toNat(blockIdx);
        // [FIX]: Persist block index before the notify await to prevent loss on traps
        pending_topup_block_index := ?idx;
        pending_topup_target := ?targetCanister;
        pending_topup_blocks := Array.append(pending_topup_blocks, [(idx, targetCanister)]);

        log_debug("[Cycles] ICP transfer successful. Block: " # Nat.toText(idx));
        idx;
      };
      case (#Err(e)) {
        let errMsg = "ICP legacy transfer to CMC failed: " # debug_show(e);
        log_error(errMsg);
        return #err(errMsg);
      };
    };
    
    // Step 4: Notify CMC to convert ICP to cycles
    log_debug("[Cycles] Notifying CMC to convert ICP to cycles...");
    let cmc : CyclesManagementCanister = actor(Types.CMC_CANISTER_ID);
    
    let notifyResult = await cmc.notify_top_up({
      block_index = Nat64.fromNat(blockIndex);
      canister_id = targetCanister;
    });
    
    switch (notifyResult) {
      case (#Ok(cycles)) {
        // [FIX]: Clear pending states on success and prevent double-counting if concurrently confirmed
        var wasPending = false;
        for ((b, _) in pending_topup_blocks.vals()) {
          if (b == blockIndex) { wasPending := true };
        };
        pending_topup_block_index := null;
        pending_topup_target := null;
        pending_topup_blocks := Array.filter<(Nat, Principal)>(pending_topup_blocks, func((b, _)) { b != blockIndex });

        // Result is just the cycles amount (Nat), not a record
        log_debug("[Cycles] SUCCESS! Cycles deposited: " # Nat.toText(cycles));
        
        // Update tracking (only if not already counted by a concurrent retry)
        if (wasPending) {
          total_cycles_deposited += cycles;
          cycle_topup_count += 1;
          last_topup_timestamp := Time.now();
        };
        
        log_event(
          #CycleTopupCompleted({
            icpSpent = icpAmount;
            cyclesReceived = cycles;
            target = Principal.toText(targetCanister);
            blockIndex = blockIndex;
          }),
          ?("Cycle top-up successful. Deposited " # Nat.toText(cycles) # " cycles to " # Principal.toText(targetCanister)),
          null,
        );
        
        #ok({ cyclesDeposited = cycles; blockIndex = blockIndex });
      };
      case (#Err(e)) {
        // The ICP was already sent to CMC. Admin can retry notify_top_up
        // using the saved pending_topup_block_index.
        let errMsg = "CMC notify_top_up failed - ICP held by CMC! Retry with block " # Nat.toText(blockIndex) # ": " # debug_show(e);
        log_error(errMsg);
        log_event(
          #CycleTopupFailed({
            icpSpent = icpAmount;
            error = errMsg;
            blockIndex = ?blockIndex;
          }),
          ?("Cycle top-up failed: " # errMsg),
          null,
        );
        #err(errMsg);
      };
    };
  };
  // Admin function to retry a failed notify_top_up using saved block index
  public shared ({ caller }) func admin_retry_pending_topup() : async Result.Result<Nat, Text> {
    assert_owner(caller);
    if (pending_topup_blocks.size() == 0) {
      switch (pending_topup_block_index, pending_topup_target) {
        case (?idx, ?t) { pending_topup_blocks := [(idx, t)] };
        case (_, _) return #err("No pending top-up to retry");
      };
    };
    let cmc : Types.CyclesManagementCanister = actor(Types.CMC_CANISTER_ID);
    let snapshot = pending_topup_blocks;
    var totalCycles : Nat = 0;
    var lastErr : ?Text = null;

    for ((blockIdx, target) in snapshot.vals()) {
      let result = await cmc.notify_top_up({
        block_index = Nat64.fromNat(blockIdx);
        canister_id = target;
      });
      switch (result) {
        case (#Ok(cycles)) {
          var wasPending = false;
          for ((b, _) in pending_topup_blocks.vals()) {
            if (b == blockIdx) { wasPending := true };
          };
          if (wasPending) {
            pending_topup_blocks := Array.filter<(Nat, Principal)>(pending_topup_blocks, func((b, _)) { b != blockIdx });
            total_cycles_deposited += cycles;
            totalCycles += cycles;
            cycle_topup_count += 1;
            last_topup_timestamp := Time.now();
          };
        };
        case (#Err(e)) {
          let isPermanent = switch (e) {
            case (#Refunded(_)) true;
            case (#TransactionTooOld(_)) true;
            case (#InvalidTransaction(_)) true;
            case (_) false;
          };
          if (isPermanent) {
            pending_topup_blocks := Array.filter<(Nat, Principal)>(pending_topup_blocks, func((b, _)) { b != blockIdx });
          };
          lastErr := ?("Retry failed for block " # Nat.toText(blockIdx) # ": " # debug_show(e));
        };
      };
    };

    if (pending_topup_blocks.size() == 0) {
      pending_topup_block_index := null;
      pending_topup_target := null;
      switch (lastErr) {
        case (?message) #err(message);
        case (null) #ok(totalCycles);
      };
    } else {
      let (lastIdx, lastTarget) = pending_topup_blocks[pending_topup_blocks.size() - 1];
      pending_topup_block_index := ?lastIdx;
      pending_topup_target := ?lastTarget;
      if (totalCycles > 0) { #ok(totalCycles) } else {
        #err(switch (lastErr) { case (?m) m; case (null) "Retry failed" });
      };
    };
  };
  
  /// Check if canister needs cycle top-up (does not execute top-up)
  /// Returns true if auto-topup is enabled and cycles are below threshold
  private func should_topup_cycles() : async Bool {
    if (not auto_topup_enabled) return false;
    
    let targetCanister = Principal.fromActor(this); // Always check self
    
    let currentCycles = switch (await get_canister_cycles(targetCanister)) {
      case (#ok(cycles)) cycles;
      case (#err(_)) return false;
    };
    currentCycles < min_cycles_threshold // Add buffer to avoid edge cases
  };
  
  /// Check if canister needs cycles and auto top-up if enabled
  /// Called automatically after swap completion
  public shared ({caller}) func check_and_topup_cycles() : async Result.Result<{
    canisterCycles : Nat;
    needsTopup : Bool;
    toppedUp : Bool;
    cyclesDeposited : Nat;
    icpUsed : Nat;
  }, Text> {
    // Restrict access to the canister owner only.
    // This prevents unauthorized callers from triggering cycle checks and top-ups,
    // protecting the canister's ICP resources and preventing Wasm execution spam.
    assert_owner(caller);
    log_debug("[Cycles] === check_and_topup_cycles START ===");
    
    if (not auto_topup_enabled) {
      return #err("Auto top-up is disabled");
    };
    
    let targetCanister = switch (target_canister_for_topup) {
      case (?canister) canister;
      case (null) return #err(Types.Errors.TARGET_CANISTER_NOT_SET);
    };
    
    // Step 1: Check canister cycle balance
    log_debug("[Cycles] Checking canister cycles...");
    let currentCycles = switch (await get_canister_cycles(targetCanister)) {
      case (#ok(cycles)) {
        log_debug("[Cycles] Current cycles: " # Nat.toText(cycles));
        cycles;
      };
      case (#err(e)) return #err(e);
    };
    
    // Step 2: Check if below threshold
    if (currentCycles >= min_cycles_threshold) {
      log_debug("[Cycles] Cycles above threshold, no top-up needed");
      return #ok({
        canisterCycles = currentCycles;
        needsTopup = false;
        toppedUp = false;
        cyclesDeposited = 0;
        icpUsed = 0;
      });
    };
    
    log_debug("[Cycles] Cycles below threshold! Need top-up.");
    
    // Step 3: Calculate ICP needed for target cycles
    let icpNeeded = switch (await calculate_icp_for_cycles(topup_amount_cycles)) {
      case (#ok(icp)) {
        log_debug("[Cycles] ICP needed for " # Nat.toText(topup_amount_cycles) # " cycles: " # Nat.toText(icp));
        icp;
      };
      case (#err(e)) return #err(e);
    };
    
    // Step 4: Check indexer's ICP balance
    let icpCanister = switch (icp_canister_id) {
      case (?icp) icp;
      case (null) return #err(Types.Errors.ICP_CANISTER_NOT_SET);
    };
    
    let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
    let icpBalance = await icpLedger.icrc1_balance_of({
      owner = Principal.fromActor(this);
      subaccount = null;
    });
    log_debug("[Cycles] Current ICP balance: " # Nat.toText(icpBalance));
    
    // Step 5: Check if we have enough ICP (must keep reserve)
    let totalNeeded = icpNeeded + icp_token_fee + min_icp_reserve;
    
    if (icpBalance < totalNeeded) {
      let errMsg = "Insufficient ICP balance. Need: " # Nat.toText(totalNeeded)
        # ", Have: " # Nat.toText(icpBalance)
        # " (including " # Nat.toText(min_icp_reserve) # " e8s reserve)";
      log_debug("[Cycles] " # errMsg);
      return #err(errMsg);
    };
    
    // Step 6: Top up canister
    log_debug("[Cycles] Topping up canister...");
    let topupResult = switch (await topup_canister_with_icp(icpNeeded, targetCanister)) {
      case (#ok(result)) result;
      case (#err(e)) return #err(e);
    };
    
    log_debug("[Cycles] === check_and_topup_cycles COMPLETE ===");
    
    #ok({
      canisterCycles = currentCycles;
      needsTopup = true;
      toppedUp = true;
      cyclesDeposited = topupResult.cyclesDeposited;
      icpUsed = icpNeeded;
    });
  };

  /// Compute the pool subaccount for depositing tokens
  /// @param userPrincipal - The principal of the depositing user/canister
  /// @return 32-byte subaccount blob
  private func compute_pool_subaccount(userPrincipal : Principal) : Blob {
    // Convert user principal to bytes
    let principalBytes = Blob.toArray(Principal.toBlob(userPrincipal));
    
    // Create a 32-byte subaccount buffer
    let subaccountBuffer = Buffer.Buffer<Nat8>(32);
    
    // First byte: size of principal
    subaccountBuffer.add(Nat8.fromNat(principalBytes.size()));
    
    // Next bytes: principal bytes (up to 31 bytes)
    var idx : Nat = 0;
    while (idx < principalBytes.size() and idx < 31) {
      subaccountBuffer.add(principalBytes[idx]);
      idx += 1;
    };
    
    // Pad with zeros to reach 32 bytes
    while (subaccountBuffer.size() < 32) {
      subaccountBuffer.add(0);
    };
    
    Blob.fromArray(Buffer.toArray(subaccountBuffer));
  };

  private func compute_icg_swap_plan(totalAmount : Nat, burnRatePercent : Nat) : Result.Result<{
    swapAmount : Nat;
    swapNetAmount : Nat;
    burnAmount : Nat;
    burnNetAmount : Nat;
    approvalAmount : Nat;
  }, Text> {
    if (burnRatePercent >= 100) {
      return #err("Swap burn rate must be less than 100%");
    };
    if (totalAmount <= icg_token_fee) {
      return #err(
        "ICG amount too low to cover transfer fee. Amount: "
        # Nat.toText(totalAmount)
        # ", Fee: "
        # Nat.toText(icg_token_fee)
      );
    };

    let burnAmountGross =
      if (burnRatePercent == 0) {
        0;
      } else {
        (totalAmount * burnRatePercent) / 100;
      };

    if (burnAmountGross >= totalAmount) {
      return #err("ICG amount too low after applying burn percentage.");
    };

    if (burnAmountGross + icg_token_fee >= totalAmount) {
      return #err("ICG amount too low after accounting for burn and fee.");
    };

    let swapAmountGross = totalAmount - burnAmountGross - icg_token_fee;
    if (swapAmountGross == 0) {
      return #err("ICG amount too low to swap after burn and fee.");
    };

    if (swapAmountGross <= icg_token_fee) {
      return #err("ICG swap amount too low after deducting transfer fee.");
    };

    let swapNetAmount = swapAmountGross - icg_token_fee;

    let (burnNetAmount, approvalAmount) = if (burnAmountGross == 0) {
      (0, swapNetAmount + icg_token_fee);
    } else {
      if (burnAmountGross <= icg_token_fee) {
        return #err("ICG burn amount too low after deducting transfer fee.");
      };
      let netBurn = burnAmountGross - icg_token_fee;
      (netBurn, swapNetAmount + icg_token_fee);
    };

    #ok({
      swapAmount = swapAmountGross;
      swapNetAmount = swapNetAmount;
      burnAmount = burnAmountGross;
      burnNetAmount = burnNetAmount;
      approvalAmount = approvalAmount;
    });
  };

  private func transfer_error_to_text(err : Types.TransferError) : Text {
    switch (err) {
      case (#BadFee({ expected_fee })) {
        "Bad fee. Expected: " # Nat.toText(expected_fee);
      };
      case (#BadBurn({ min_burn_amount })) {
        "Bad burn amount. Minimum: " # Nat.toText(min_burn_amount);
      };
      case (#InsufficientFunds({ balance })) {
        "Insufficient funds. Balance: " # Nat.toText(balance);
      };
      case (#Duplicate({ duplicate_of })) {
        "Duplicate transaction. Original ID: " # Nat.toText(duplicate_of);
      };
      case (#TemporarilyUnavailable) {
        "Temporarily unavailable";
      };
      case (#GenericError({ error_code; message })) {
        "Generic error (" # Nat.toText(error_code) # "): " # message;
      };
      case (#TooOld) {
        "Request too old";
      };
      case (#CreatedInFuture({ ledger_time })) {
        "Request created in future. Ledger time: " # Nat64.toText(ledger_time);
      };
    };
  };

  // Get swap quote - now in SwapHelpers module
  private func get_swap_quote(
    pool : Principal,
    amountIn : Nat,
    zeroForOne : Bool
  ) : async ?Nat {
    await SwapHelpers.get_swap_quote(pool, amountIn, zeroForOne);
  };

  // ============================================================================
  // INTERNAL SWAP FUNCTION - ICG → ICP Conversion with Team Fees & Cycles
  // ============================================================================
  // 
  // This function automatically swaps accumulated ICG tokens for ICP rewards.
  // It implements a 5% tax distribution model with burn, team fees, and cycle
  // management.
  // 
  // TOKENOMICS BREAKDOWN (5% total tax):
  // 
  // 📊 NORMAL MODE (no cycles needed):
  //    ├─ Burn:  10% of balance = 0.5% of tax
  //    └─ Swap:  90% of balance = 4.5% of tax
  //       ├─ Team:  0.5% of tax (11.11% of swap) → Transferred immediately
  //       └─ Users: 4.0% of tax (88.89% of swap) → Stays for distribution
  // 
  // ⚡ CYCLE MODE (cycles needed):
  //    ├─ Burn:  5% of balance = 0.25% of tax (reduced)
  //    └─ Swap:  95% of balance = 4.75% of tax
  //       ├─ Team:   0.5% of tax (10.53% of swap) → Transferred immediately ✅
  //       ├─ Cycles: 0.25% of tax (5.26% of swap) → Converted to cycles
  //       └─ Users:  4.0% of tax (84.21% of swap) → Stays for distribution
  // 
  // KEY FEATURES:
  // • Team ALWAYS gets their 0.5% share (never burned or reallocated)
  // • Cycle funding comes from reduced burn amount only
  // • Four-step ICRC-1 swap flow (transfer → deposit → swap → withdraw)
  // • Team fee and cycle conversion happen after successful swap
  // 
  // EXECUTION FLOW:
  // 1. Check if swap conditions met (threshold, interval)
  // 2. Calculate burn/swap split based on cycle needs
  // 3. Execute 4-step swap on ICPSwap
  // 4. Transfer team's 0.5% share (both modes)
  // 5. Convert extra 0.25% to cycles (cycle mode only)
  // 6. Burn remaining ICG tokens
  // 7. Remaining ICP stays in indexer for user distribution
  // 
  // ============================================================================
  private func swap_icg_for_icp_internal() : async () {
    // Check time interval
    let now = Time.now();
    let intervalNanos = Int.abs(swap_interval_minutes * 60 * 1_000_000_000);

    if (last_swap_timestamp > 0 and (now - last_swap_timestamp) < intervalNanos) {
      return; // Not time yet
    };

    // Timer and owner retries share a lock across both recovery stages.
    // Recover before the new swap so returned ICP joins this round's distribution.
    ignore await retry_pending_recoveries();

    // Validate configuration before moving new swap funds, including the ICP
    // ledger used by the withdrawal in Step 4.
    let canisterIds = switch (get_canister_ids()) {
      case (#ok(ids)) ids;
      case (#err(msg)) {
        log_event(
          #SwapFailed({ error = msg }),
          ?"Swap skipped before any funds moved. Check admin_set_token_canister, admin_set_pool_canister and admin_set_icp_canister.",
          null
        );
        return;
      };
    };
    let token = canisterIds.token;
    let pool = canisterIds.pool;
    let icpCanisterId = canisterIds.icp;

    // Check if we need cycle top-up BEFORE getting balance
    let needsCycleTopup = if (auto_topup_enabled) {
      await should_topup_cycles()
    } else {
      false
    };

    // ============================================================================
    // DYNAMIC BURN RATE SELECTION
    // ============================================================================
    // Normal mode: Burn 10% of balance (0.5% of tax), swap 90% (4.5% of tax)
    // Cycle mode:  Burn 5% of balance (0.25% of tax), swap 95% (4.75% of tax)
    //
    // When cycles are needed, we reduce the burn to free up 0.25% of tax for cycle
    // conversion. Team still gets their full 0.5% share from swap proceeds.
    // ============================================================================
    let actualBurnRate = if (needsCycleTopup) {
      reduced_burn_rate_percent  // 5% of balance = 0.25% of tax (cycle mode)
    } else {
      swap_burn_rate_percent  // 10% of balance = 0.5% of tax (normal mode)
    };

    log_debug(
      "[Cycles] Cycle top-up needed: " # (if (needsCycleTopup) "true" else "false")
      # ", using burn rate: " # Nat.toText(actualBurnRate) # "% of balance"
    );

    // Get indexer's ICG balance
    let tokenSvc : Token = actor (Principal.toText(token));
    let indexerAccount : Account = {
      owner = Principal.fromActor(this);
      subaccount = null;
    };

    let rawIcgBalance = await tokenSvc.icrc1_balance_of(indexerAccount);

    // Burn what earlier swaps owe first. Taken before the await so an overlapping run cannot
    // burn it twice; put back if the burn fails.
    var pendingBurnedNow : Nat = 0;
    if (pending_burn > 0 and rawIcgBalance >= pending_burn) {
      let toBurn = pending_burn;
      pending_burn := 0;
      try {
        switch (await tokenSvc.burn({ from_subaccount = null; amount = toBurn; memo = Memos.burn(distribution_round + 1); created_at_time = null })) {
          case (#Ok(_)) {
            pendingBurnedNow := toBurn;
            total_icg_burned_for_swaps += toBurn;
            log_event(#Info({ message = "Burned " # Nat.toText(toBurn) # " ICG owed from an earlier swap" }), null, null);
          };
          case (#Err(err)) {
            pending_burn += toBurn;
            log_event(#Error({ message = "Pending burn of " # Nat.toText(toBurn) # " ICG failed, retrying next swap: " # transfer_error_to_text(err) }), null, null);
          };
        };
      } catch (e) {
        pending_burn += toBurn;
        log_event(#Error({ message = "Pending burn of " # Nat.toText(toBurn) # " ICG failed, retrying next swap: " # Error.message(e) }), null, null);
      };
    };

    // ICG owed to the burn is never part of this swap's split
    let owedToBurn = pendingBurnedNow + pending_burn;
    let icgBalance : Nat = if (rawIcgBalance > owedToBurn) { rawIcgBalance - owedToBurn } else { 0 };

    // Check threshold
    if (icgBalance < swap_threshold_amount) {
      return; // Not enough to swap
    };

    // Calculate what we WOULD burn at normal rate (for comparison)
    let normalPlan = switch (compute_icg_swap_plan(icgBalance, swap_burn_rate_percent)) {
      case (#ok(p)) p;
      case (#err(msg)) {
        if (needsCycleTopup) {
          log_event(
            #Error({ message = "Normal plan calculation failed: " # msg }),
            ?("ICG amount: " # Nat.toText(icgBalance)),
            null
          );
        };
        return; // Can't proceed without plan
      };
    };

    // Calculate actual plan with dynamic burn rate (5% or 10% of balance)
    let plan = switch (compute_icg_swap_plan(icgBalance, actualBurnRate)) {
      case (#ok(value)) value;
      case (#err(msg)) {
        log_event(
          #SwapFailed({ error = msg }),
          ?("ICG amount: " # Nat.toText(icgBalance)),
          null
        );
        return;
      };
    };
    let swapAmountGross = plan.swapAmount;
    let swapNetAmount = plan.swapNetAmount;
    let burnAmountGross = plan.burnAmount;
    let burnNetAmount = plan.burnNetAmount;

    // Calculate extra ICG that went to swap instead of burn (5% difference in cycle mode)
    let extraICGForCycles : Nat = if (needsCycleTopup) {
      normalPlan.burnNetAmount - plan.burnNetAmount  // The difference (net): 0.5% - 0.25% = 0.25%
    } else {
      0
    };

    if (needsCycleTopup) {
      log_debug(
        "[Cycles] Extra ICG for cycles: " # Nat.toText(extraICGForCycles)
        # " (from reducing burn " # Nat.toText(normalPlan.burnNetAmount)
        # " → " # Nat.toText(plan.burnNetAmount) # ", 0.25% of tax)"
      );
    };

    if (swapNetAmount == 0) {
      log_event(
        #SwapFailed({ error = "Swap amount is zero after applying burn/fee split" }),
        ?("ICG amount: " # Nat.toText(icgBalance) # ", gross swap: " # Nat.toText(swapAmountGross)),
        null
      );
      return;
    };

    log_debug(
      "Swap burn split - total: "
      # Nat.toText(icgBalance)
      # ", burn gross: "
      # Nat.toText(burnAmountGross)
      # ", burn net: "
      # Nat.toText(burnNetAmount)
      # ", swap gross: "
      # Nat.toText(swapAmountGross)
      # ", swap net: "
      # Nat.toText(swapNetAmount)
    );

    // Get quote (optional, for logging and slippage calculation)
    let actualSwapAmount = if (swapNetAmount > icg_token_fee) { swapNetAmount - icg_token_fee } else { 0 };
    let quoteAmount = await get_swap_quote(pool, actualSwapAmount, swap_zero_for_one);
    let minAmountOut = switch (quoteAmount) {
      case (?quote) {
        // Calculate 10% slippage tolerance (90% of quote)
        quote * 90 / 100;
      };
      case (null) {
        // [SECURITY FIX]: Abort to prevent Sandwich Attacks
        log_event(#SwapFailed({ error = "Slippage protection failed (Quote returned null)" }), null, null);
        return;
        //0;  // No slippage protection if quote failed
      };
    };

    // === FOUR-STEP SWAP WITHOUT ICRC-2 ===
    // Step 1: Transfer tokens to pool subaccount
    // Step 2: Call pool.deposit() to credit internal balance
    // Step 3: Call pool.swap() to execute the swap
    // Step 4: Call pool.withdraw() to get TICP to indexer wallet
    // Note: Burn happens AFTER swap completes successfully

    log_debug("Starting four-step swap process...");

    // Step 1: Calculate pool subaccount and transfer tokens
    let poolSubaccount = compute_pool_subaccount(Principal.fromActor(this));
    log_debug("Pool subaccount calculated");

    let transferResult = await tokenSvc.icrc1_transfer({
      from_subaccount = null;
      to = {
        owner = pool;
        subaccount = ?poolSubaccount;
      };
      amount = swapAmountGross;
      fee = null;
      memo = Memos.swap(distribution_round + 1);
      created_at_time = null;
    });

    switch (transferResult) {
      case (#Ok(txId)) {
        log_debug("Step 1: Transferred " # Nat.toText(swapNetAmount) # " ICG to pool subaccount, txId: " # Nat.toText(txId));

        // Journal the ledger transfer BEFORE calling pool.deposit so lost replies or traps stay recoverable.
        upsert_deposit_entry(pool, token, swapNetAmount, icg_token_fee);
        record_deposit_tx_id(pool, token, txId, swapNetAmount);

        // Step 2: Deposit to pool (credits internal balance)
        let poolSvc : SwapPool = actor (Principal.toText(pool));
        let depositResult : SwapPoolResult = try {
          await poolSvc.deposit({
            fee = icg_token_fee;
            token = Principal.toText(token);
            amount = swapNetAmount;
          });
        } catch (ex) {
          #err(#InternalError(Error.message(ex)));
        };

        switch (depositResult) {
          case (#ok(_)) {
            subtract_deposit_entry(pool, token, swapNetAmount);
            remove_deposit_tx_id(pool, token, txId);
            log_debug("Step 2: Deposit credited to pool balance");

            // Step 3: Execute swap (deduct deposit fee because pool credits amount - fee)
            let actualSwapAmount = if (swapNetAmount > icg_token_fee) { swapNetAmount - icg_token_fee } else { 0 };
            let amountInText = Nat.toText(actualSwapAmount);
            let amountOutMinText = Nat.toText(minAmountOut);

            let swapResult = await poolSvc.swap(
              {
                amountIn = amountInText;
                zeroForOne = swap_zero_for_one;
                amountOutMinimum = amountOutMinText;
              } : SwapArgs
            );

            switch (swapResult) {
              case (#ok(txIdOrAmount)) {
                log_debug("Step 3: Swap executed successfully");
                // Fix: Avoid using the estimated quote to prevent slippage issues.
                // If the market price changed during the swap, withdrawing the estimated quote would fail.
                // Just use the exact actual amount the swap returned to us.
                let icpReceived = txIdOrAmount;

                // Step 4: Withdraw TICP from pool internal balance to indexer wallet
                log_debug("Step 4: Withdrawing ICP from pool internal balance...");
                // The ICP ledger id was validated at the top of this function, so this step cannot fail on
                // configuration. A thrown error from here on is caught below and logged with the state of the funds.
                var postSwapStep = "withdraw";
                try {
                let withdrawResult = await poolSvc.withdraw({
                  fee = icp_token_fee;
                  token = Principal.toText(icpCanisterId);
                  amount = icpReceived;
                });

                switch (withdrawResult) {
                  case (#ok(_)) {
                    log_debug("Step 4: Successfully withdrew " # Nat.toText(icpReceived) # " ICP from pool");
                    postSwapStep := "team_fee";
                    // [BUG FIX]: Update the swap timestamp only after a fully successful withdrawal.
                    // This prevents the scheduler from sleeping if funds get stranded in the pool.
                    last_swap_timestamp := now;
                    log_event(
                      #PoolWithdrawCompleted({
                        pool = Principal.toText(pool);
                        token = "ICP";
                        amount = icpReceived;
                        swapTxId = txId;
                      }),
                      ?(
                        "Round " # Nat.toText(distribution_round + 1)
                        # " | ICG sent to pool in block " # Nat.toText(txId)
                        # " | ICP withdrawn to indexer: " # Nat.toText(icpReceived) # " e8s"
                      ),
                      null,
                    );
                    // ============================================================================
                    // TEAM FEE DISTRIBUTION FROM SWAP PROCEEDS
                    // ============================================================================
                    // The team receives 0.5% of the 5% tax in BOTH normal and cycle modes.
                    // This is taken from the swap proceeds (ICP) before distribution to users.
                    //
                    // CALCULATION:
                    // - Normal mode: swap 4.5% → team gets 0.5% → (0.5/4.5) = 50/450 = 11.11%
                    // - Cycle mode:  swap 4.75% → team gets 0.5% → (0.5/4.75) = 50/475 = 10.53%
                    //
                    // IMPORTANT: Team's share is NEVER burned or reallocated, even when cycles
                    // are needed. The cycle conversion comes from the reduced burn amount only.
                    // ============================================================================
                    let swapPercentage = if (needsCycleTopup) { 475 } else { 450 };
                    let teamICPShare = (icpReceived * 50) / swapPercentage; // Team's 0.5% of tax

                    // Transfer team's share if account is configured
                    var actualTeamFee : Nat = 0;
                    switch (team_fee_account) {
                      case (?teamAccount) {
                        pending_team_fee_balance += teamICPShare;
                        let totalTeamShareToSend = pending_team_fee_balance;
                        if (pending_team_transfer != null or totalTeamShareToSend > icp_token_fee + min_reward_threshold) {
                          switch (await* send_pending_team_fee(Memos.teamFee(distribution_round + 1), distribution_round + 1, icpReceived)) {
                            case (#ok(gross)) {
                              actualTeamFee := gross;
                            };
                            case (#err(errText)) {
                              log_event(
                                #Error({
                                  message = "Team fee transfer from swap failed: " # errText;
                                }),
                                ?("Pending gross: " # Nat.toText(pending_team_fee_balance) # " e8s"),
                                null,
                              );
                            };
                          };
                        } else {
                          log_event(
                            #TeamFeeSkipped({
                              skipped = teamICPShare;
                              pendingBalance = pending_team_fee_balance;
                              round = distribution_round + 1;
                            }),
                            ?("Below threshold. Accumulated pending: " # Nat.toText(pending_team_fee_balance) # " e8s"),
                            null,
                          );
                          let teamSkipRecord : TeamFeeRecord = {
                            round = distribution_round + 1;
                            timestamp = Time.now();
                            teamFeeAmount = 0;
                            teamFeeRecipient = ?teamAccount;
                            teamFeePercentage = team_fee_percentage;
                            availableICPBeforeFee = icpReceived;
                            success = false;
                            skipped = teamICPShare;
                            pendingTotal = pending_team_fee_balance;
                          };
                          let newTeamFeeRecords = Buffer.Buffer<TeamFeeRecord>(max_team_fee_records);
                          for (record in team_fee_records.vals()) {
                            newTeamFeeRecords.add(record);
                          };
                          newTeamFeeRecords.add(teamSkipRecord);
                          if (newTeamFeeRecords.size() > max_team_fee_records) {
                            let arr = Buffer.toArray(newTeamFeeRecords);
                            let startIdx = arr.size() - max_team_fee_records;
                            team_fee_records := Array.tabulate<TeamFeeRecord>(
                              max_team_fee_records,
                              func(i) { arr[startIdx + i] },
                            );
                          } else {
                            team_fee_records := Buffer.toArray(newTeamFeeRecords);
                          };
                        };
                      };
                      case (null) {
                        // Disabling future team fees must not abandon a
                        // previously dispatched transfer to the old account.
                        if (pending_team_transfer != null) {
                          switch (await* send_pending_team_fee(Memos.teamFee(distribution_round + 1), distribution_round + 1, icpReceived)) {
                            case (#ok(gross)) { actualTeamFee := gross };
                            case (#err(message)) {
                              log_event(#Error({ message = message }), null, null);
                            };
                          };
                        };
                      };
                    };

                    // Fix: Avoid checking the live balance to prevent a race condition.
                    // Any new incoming taxes during the swap process would get burned by mistake.
                    // Just burn the exact amount we snapshotted at the start.
                    let actualBurnGross = burnAmountGross;
                    let actualBurnNet = burnNetAmount;

                    postSwapStep := "burn";
                    var burnNote : Text = if (actualBurnNet == 0) {
                      if (swap_burn_rate_percent == 0) {
                        "Burn not required (rate 0)";
                      } else {
                        "Balance too low to burn";
                      };
                    } else {
                      "Burn pending";
                    };
                    if (actualBurnNet > 0) {
                      let burnResult = await tokenSvc.burn({
                        from_subaccount = null;
                        amount = actualBurnGross;
                        memo = Memos.burn(distribution_round + 1);
                        created_at_time = null;
                      });
                      switch (burnResult) {
                        case (#Ok(burnBlock)) {
                          total_icg_burned_for_swaps += actualBurnNet;
                          log_debug(
                            "Burned "
                            # Nat.toText(actualBurnNet)
                            # " ICG as part of swap (gross burn: "
                            # Nat.toText(actualBurnGross)
                            # ")."
                          );
                          burnNote := "Burned " # Nat.toText(actualBurnNet) # " ICG (block " # Nat.toText(burnBlock) # ")";
                        };
                        case (#Err(err)) {
                          let errText = transfer_error_to_text(err);
                          let burnErrorText = "Burn failed after swap: " # errText;
                          log_event(
                            #Error({ message = burnErrorText }),
                            ?(
                              "Failed burn amount: "
                              # Nat.toText(actualBurnNet)
                              # " (gross: "
                              # Nat.toText(actualBurnGross)
                              # ")"
                            ),
                        null
                          );
                          pending_burn += actualBurnGross;
                          burnNote := "Burn failed (" # errText # "), retrying next swap";
                        };
                      };
                    };

                    log_event(
                      #SwapExecuted({
                        icgAmount = swapNetAmount;
                        icpReceived = icpReceived;
                        burnNet = actualBurnNet;
                        burnGross = actualBurnGross;
                      }),
                      ?(
                        "Swapped via ICPSwap pool: " # Principal.toText(pool)
                        # " | Round " # Nat.toText(distribution_round + 1)
                        # " | Sold " # Nat.toText(swapNetAmount) # " ICG for " # Nat.toText(icpReceived) # " e8s ICP"
                        # " | " # burnNote
                        # " | Team fee: "
                        # (if (actualTeamFee > 0) { Nat.toText(actualTeamFee) # " e8s ICP sent" } else { "none this round" })
                        # " | ICP after team fee: "
                        # Nat.toText(if (icpReceived > actualTeamFee) { icpReceived - actualTeamFee } else { 0 })
                      ),
                  null
                    );

                    // ============================================================================
                    // CYCLE CONVERSION FROM SWAP PROCEEDS (Cycle Mode Only)
                    // ============================================================================
                    // When cycles are needed, we reduce burn from 0.5% → 0.25% of tax.
                    // The saved 0.25% is swapped and converted to cycles.
                    //
                    // CALCULATION:
                    // - In cycle mode: swap 4.75% total
                    //   * Team:   0.5% of tax → 50/475 = 10.53% of ICP (transferred above)
                    //   * Cycles: 0.25% of tax → 25/475 = 5.26% of ICP (converted below)
                    //   * Users:  4.0% of tax → remaining 84.21% (stays in indexer)
                    //
                    // This ensures team always gets their share, while still funding cycles.
                    // ============================================================================
                    if (needsCycleTopup and swapNetAmount > 0) {
                      let icpForCycles = (icpReceived * 25) / 475; // 0.25% of tax for cycles
                      let icpForDistribution = if (icpReceived > actualTeamFee + icpForCycles) { icpReceived - actualTeamFee - icpForCycles } else { 0 };

                      log_debug(
                        "[Cycles] Converting " # Nat.toText(icpForCycles) # " e8s ICP to cycles (0.25% of swap)"
                        # ", keeping " # Nat.toText(icpForDistribution) # " e8s for distribution"
                      );

                      // Convert ICP to cycles immediately (non-blocking)
                      ignore (
                        async {
                          try {
                            let targetCanister = Principal.fromActor(this); // Always top up self

                            let result = await topup_canister_with_icp(icpForCycles, targetCanister);
                            switch (result) {
                              case (#ok(r)) {
                                log_debug(
                                  "[Cycles] Successfully converted " # Nat.toText(icpForCycles)
                                  # " ICP to " # Nat.toText(r.cyclesDeposited) # " cycles"
                                );
                              };
                              case (#err(e)) {
                                log_error("[Cycles] Conversion failed: " # e);
                              };
                            };
                          } catch (e) {
                            log_error("[Cycles] Cycle conversion error: " # Error.message(e));
                          };
                        }
                      );
                    };
                  };
                  case (#err(e)) {
                    let withdrawError = switch (e) {
                      case (#CommonError) "Common error";
                      case (#InternalError(msg)) "Internal error: " # msg;
                      case (#UnsupportedToken(msg)) "Unsupported token: " # msg;
                      case (#InsufficientFunds) "Insufficient funds";
                    };
                    log_event(
                      #PoolWithdrawFailed({
                        pool = Principal.toText(pool);
                        attempted = icpReceived;
                        error = withdrawError;
                      }),
                      ?("ICP amount: " # Nat.toText(icpReceived)),
                      null,
                    );
                    // The swap already executed: the ICP sits in the pool's
                    // unused balance. Record it so admin_retry_rollback() can
                    // withdraw it. last_swap_timestamp is intentionally left
                    // unchanged so the next tick retries.
                    record_stranded_pool_funds(pool, icpCanisterId, icpReceived, icp_token_fee);
                    if (team_fee_account != null) {
                      let swapPct = if (needsCycleTopup) { 475 } else { 450 };
                      pending_team_fee_balance += (icpReceived * 50) / swapPct;
                    };
                    // The burn step was never reached; the next swap burns it first
                    pending_burn += burnAmountGross;
                  };
                };
                } catch (ex) {
                  // A rejected inter-canister call lands here instead of aborting the swap silently.
                  // Nothing in this block can trap, so the events below are committed. (Traps cannot be caught.)
                  let exText = Error.message(ex) # " (" # debug_show (Error.code(ex)) # ")";
                  if (postSwapStep == "withdraw") {
                    record_stranded_pool_funds(pool, icpCanisterId, icpReceived, icp_token_fee);
                    if (team_fee_account != null) {
                      let swapPct = if (needsCycleTopup) { 475 } else { 450 };
                      pending_team_fee_balance += (icpReceived * 50) / swapPct;
                    };
                    pending_burn += burnAmountGross; // burn step never reached
                    log_event(
                      #PoolWithdrawFailed({
                        pool = Principal.toText(pool);
                        attempted = icpReceived;
                        error = "Withdraw call failed: " # exText;
                      }),
                      ?(
                        "Swap done: " # Nat.toText(swapNetAmount) # " ICG sold for " # Nat.toText(icpReceived)
                        # " e8s ICP, credited to the pool's unused balance. The withdraw call failed, so its outcome is unknown:"
                        # " the ICP is still in the pool, or already in the indexer if only the reply was lost."
                        # " Team fee and burn were not processed (" # Nat.toText(burnNetAmount) # " ICG stays in the indexer and is burned first on the next swap)."
                        # " Compare the indexer's ICP balance, then run admin_retry_rollback() if the ICP is still in the pool."
                      ),
                      null,
                    );
                  } else if (postSwapStep == "team_fee") {
                    pending_burn += burnAmountGross; // burn step never reached
                    log_event(
                      #Error({ message = "Swap proceeds withdrawn, but the team fee transfer call failed: " # exText }),
                      ?(
                        "Swap done: " # Nat.toText(swapNetAmount) # " ICG sold for " # Nat.toText(icpReceived)
                        # " e8s ICP, now in the indexer (withdraw confirmed). The team fee transfer outcome is unknown;"
                        # " pending team fee balance is unchanged at " # Nat.toText(pending_team_fee_balance) # " e8s."
                        # " The burn of " # Nat.toText(burnNetAmount) # " ICG was not processed; it is burned first on the next swap. No SwapExecuted event was written."
                      ),
                      null,
                    );
                  } else {
                    log_event(
                      #Error({ message = "Swap and team fee done, but the burn call failed: " # exText }),
                      ?(
                        "Swap done: " # Nat.toText(icpReceived) # " e8s ICP is in the indexer and the team fee step finished."
                        # " The burn of " # Nat.toText(burnAmountGross) # " ICG (gross) has an unknown outcome:"
                        # " the ICG is still in the indexer unless the burn went through."
                        # " total_icg_burned_for_swaps was not updated and no SwapExecuted event was written."
                      ),
                      null,
                    );
                  };
                };
              };
              case (#err(e)) {
                let errorText = switch (e) {
                  case (#CommonError) "Common error";
                  case (#InternalError(msg)) "Internal error: " # msg;
                  case (#UnsupportedToken(msg)) "Unsupported token: " # msg;
                  case (#InsufficientFunds) "Insufficient funds";
                };
                log_event(
                  #SwapFailed({ error = "Step 3 swap failed: " # errorText }),
                  ?("ICG amount: " # Nat.toText(swapNetAmount) # ", Pool: " # Principal.toText(pool)),
                  null
                );
                // [FIX]: Rollback stranded funds
                await execute_swap_rollback(pool, token, actualSwapAmount, icg_token_fee);
              };
            };
          };
          case (#err(e)) {
            let depositError = switch (e) {
              case (#CommonError) "Common error";
              case (#InternalError(msg)) "Internal error: " # msg;
              case (#UnsupportedToken(msg)) "Unsupported token: " # msg;
              case (#InsufficientFunds) "Insufficient funds";
            };
            log_event(
              #SwapFailed({ error = "Step 2 deposit failed: " # depositError }),
              ?("ICG amount: " # Nat.toText(swapNetAmount) # ", txId: " # Nat.toText(txId)),
              null
            );
            log_event(
              #RollbackFailed({ pool = Principal.toText(pool); amount = swapNetAmount }),
              ?("Deposit outcome uncertain or failed after ledger transfer (txId: " # Nat.toText(txId) # "). Journaled for admin_retry_rollback()."),
              null,
            );
          };
        };
      };
      case (#Err(err)) {
        let errText = transfer_error_to_text(err);
        log_event(
          #SwapFailed({ error = "Step 1 transfer failed: " # errText }),
          ?("ICG amount: " # Nat.toText(swapAmountGross)),
          null
        );
      };
    };
  };

  private func record_deposit_tx_id(pool : Principal, token : Principal, txId : Nat, amount : Nat) {
    pending_deposit_tx_ids := Array.append(pending_deposit_tx_ids, [(pool, token, txId, amount)]);
  };

  private func remove_deposit_tx_id(pool : Principal, token : Principal, txId : Nat) {
    pending_deposit_tx_ids := Array.filter<(Principal, Principal, Nat, Nat)>(
      pending_deposit_tx_ids,
      func((p, t, id, _)) { not (p == pool and t == token and id == txId) },
    );
  };

  private func clear_deposit_tx_ids_for(pool : Principal, token : Principal) {
    pending_deposit_tx_ids := Array.filter<(Principal, Principal, Nat, Nat)>(
      pending_deposit_tx_ids,
      func((p, t, _, _)) { not (p == pool and t == token) },
    );
  };

  private func upsert_deposit_entry(pool : Principal, token : Principal, amount : Nat, fee : Nat) {
    var found = false;
    let updated = Buffer.Buffer<(Principal, Principal, Nat, Nat)>(pending_deposit_entries.size() + 1);
    for ((p, t, a, f) in pending_deposit_entries.vals()) {
      if (p == pool and t == token) {
        updated.add((p, t, a + amount, fee));
        found := true;
      } else {
        updated.add((p, t, a, f));
      };
    };
    if (not found) {
      updated.add((pool, token, amount, fee));
    };
    pending_deposit_entries := Buffer.toArray(updated);
  };

  private func subtract_deposit_entry(pool : Principal, token : Principal, amount : Nat) {
    let updated = Buffer.Buffer<(Principal, Principal, Nat, Nat)>(pending_deposit_entries.size());
    for ((p, t, a, f) in pending_deposit_entries.vals()) {
      if (p == pool and t == token) {
        if (a > amount) {
          updated.add((p, t, a - amount, f));
        };
      } else {
        updated.add((p, t, a, f));
      };
    };
    pending_deposit_entries := Buffer.toArray(updated);
  };

  private func subtract_pending_rollback_amount(pool : Principal, token : Principal, recovered : Nat) {
    let updated = Buffer.Buffer<(Principal, Principal, Nat, Nat)>(pending_rollbacks.size());
    for ((p, t, a, f) in pending_rollbacks.vals()) {
      if (p == pool and t == token) {
        if (a > recovered) {
          updated.add((p, t, a - recovered, f));
        };
      } else {
        updated.add((p, t, a, f));
      };
    };
    pending_rollbacks := Buffer.toArray(updated);
  };

  private func upsert_pending_rollback(pool : Principal, token : Principal, amount : Nat, fee : Nat) {
    var found = false;
    let updated = Buffer.Buffer<(Principal, Principal, Nat, Nat)>(pending_rollbacks.size() + 1);
    for ((p, t, a, f) in pending_rollbacks.vals()) {
      if (p == pool and t == token) {
        updated.add((p, t, a + amount, fee));
        found := true;
      } else {
        updated.add((p, t, a, f));
      };
    };
    if (not found) {
      updated.add((pool, token, amount, fee));
    };
    pending_rollbacks := Buffer.toArray(updated);
  };

  // Helper function to recover stranded funds that are stuck in the ICP Pool if a swap fails
  // Record tokens left in the pool's unused balance after a swap succeeded but
  // the follow-up withdraw failed. Without this, the ICP is invisible to
  // admin_retry_rollback() and can only be recovered by a canister upgrade.
  // If a pending record already exists for the same pool and token, the
  // amounts are summed so repeated failures do not overwrite each other.
  private func record_stranded_pool_funds(pool : Principal, token : Principal, amount : Nat, fee : Nat) : () {
    record_stranded_pool_funds_with_stage(pool, token, amount, fee, false);
  };

  private func record_stranded_pool_funds_with_stage(pool : Principal, token : Principal, amount : Nat, fee : Nat, needsDeposit : Bool) : () {
    if (needsDeposit) {
      upsert_deposit_entry(pool, token, amount, fee);
      log_event(
        #RollbackFailed({ pool = Principal.toText(pool); amount = amount }),
        ?("Deposit failed after ledger transfer. Funds stranded in pool deposit subaccount. Use admin_retry_rollback() to deposit and withdraw."),
        null,
      );
      return;
    };

    upsert_pending_rollback(pool, token, amount, fee);

    log_event(
      #RollbackFailed({ pool = Principal.toText(pool); amount = amount }),
      ?("Withdraw failed after a successful swap. Funds stranded in pool unused balance. Use admin_retry_rollback() to recover."),
      null,
    );
  };

  private func query_pool_unused_balance(pool : Principal, token : Principal) : async ?Nat {
    let poolProbe : PoolBalanceProbe = actor (Principal.toText(pool));
    let tokenText = Principal.toText(token);
    try {
      let meta = await poolProbe.metadata();
      let balRes = await poolProbe.getUserUnusedBalance(Principal.fromActor(this));
      switch (meta, balRes) {
        case (#ok(m), #ok(b)) {
          if (m.token0.address == tokenText) {
            ?b.balance0;
          } else if (m.token1.address == tokenText) {
            ?b.balance1;
          } else {
            null;
          };
        };
        case (_, _) null;
      };
    } catch (_) {
      null;
    };
  };

  private func execute_deposit_recovery(pool : Principal, token : Principal, amount : Nat, fee : Nat, isRetry : Bool) : async () {
    let poolSvc : SwapPool = actor (Principal.toText(pool));
    let creditedAmt = if (amount > fee) { amount - fee } else { 0 };

    // Reconcile whether pool.deposit already credited the pool's internal balance
    // (e.g. if the reply was lost or timed out).
    let alreadyCredited = switch (await query_pool_unused_balance(pool, token)) {
      case (?unusedBal) unusedBal >= creditedAmt and creditedAmt > 0;
      case (null) false;
    };

    if (alreadyCredited) {
      if (isRetry) {
        subtract_deposit_entry(pool, token, amount);
        clear_deposit_tx_ids_for(pool, token);
      };
      upsert_pending_rollback(pool, token, creditedAmt, fee);
      await execute_swap_rollback_with_mode(pool, token, creditedAmt, fee, true);
      return;
    };

    let depRes : SwapPoolResult = try {
      await poolSvc.deposit({
        fee = fee;
        token = Principal.toText(token);
        amount = amount;
      });
    } catch (ex) {
      #err(#InternalError(Error.message(ex)));
    };
    switch (depRes) {
      case (#ok(_)) {
        if (isRetry) {
          subtract_deposit_entry(pool, token, amount);
          clear_deposit_tx_ids_for(pool, token);
        };
        if (creditedAmt > 0) {
          upsert_pending_rollback(pool, token, creditedAmt, fee);
          await execute_swap_rollback_with_mode(pool, token, creditedAmt, fee, true);
        };
      };
      case (#err(_)) {
        if (not isRetry) {
          upsert_deposit_entry(pool, token, amount, fee);
        };
        log_event(
          #RollbackFailed({ pool = Principal.toText(pool); amount = amount }),
          ?("CRITICAL: Deposit recovery failed. Funds still in deposit subaccount. Use admin_retry_rollback() to retry."),
          null,
        );
      };
    };
  };

  private func execute_swap_rollback(pool : Principal, token : Principal, amount : Nat, fee : Nat) : async () {
    await execute_swap_rollback_with_mode(pool, token, amount, fee, false);
  };

  private func execute_swap_rollback_with_mode(pool : Principal, token : Principal, amount : Nat, fee : Nat, isRetry : Bool) : async () {
    log_debug("Initiating Rollback: withdrawing " # Nat.toText(amount) # " stranded tokens...");

    log_event(
      #RollbackInitiated({
        pool = Principal.toText(pool);
        token = Principal.toText(token);
        amount = amount;
        reason = "swap_failed";
      }),
      null,
      null,
    );

    let poolSvc : SwapPool = actor (Principal.toText(pool));
    let rollbackResult : SwapPoolResult = try {
      await poolSvc.withdraw({
        fee = fee;
        token = Principal.toText(token);
        amount = amount;
      });
    } catch (ex) {
      #err(#InternalError(Error.message(ex)));
    };

    switch (rollbackResult) {
      case (#ok(_)) {
        // Only subtract from pending_rollbacks when retrying an existing stored entry.
        // A successful fresh rollback was never added to pending_rollbacks.
        if (isRetry) {
          subtract_pending_rollback_amount(pool, token, amount);
        };

        log_event(
          #RollbackCompleted({
            pool = Principal.toText(pool);
            recovered = amount;
          }),
          null,
          null,
        );
        log_debug("Rollback successful: Tokens safely returned to wallet.");
      };
      case (#err(_)) {
        // A retry already has a queued liability. Only new failures add debt.
        // Never restore the retired singleton from an asynchronous response.
        if (not isRetry) {
          upsert_pending_rollback(pool, token, amount, fee);
        };

        log_event(
          #RollbackFailed({ pool = Principal.toText(pool); amount = amount }),
          ?("CRITICAL: Rollback failed. Funds stranded. Use admin_retry_rollback() to recover."),
          null,
        );
      };
    };
  };

  private func retry_pending_recoveries() : async Result.Result<Text, Text> {
    if (recovery_in_progress) return #err("Recovery already in progress");
    if (pending_deposit_entries.size() == 0 and pending_rollbacks.size() == 0) {
      return #err("No pending rollback to retry");
    };
    recovery_in_progress := true;
    try {
      let depItems = pending_deposit_entries;
      for ((p, t, a, _) in depItems.vals()) {
        let tokenFee = if (token_canister == ?t) { icg_token_fee } else { icp_token_fee };
        try {
          await execute_deposit_recovery(p, t, a, tokenFee, true);
        } catch (_) {};
      };
      let items = pending_rollbacks;
      for ((p, t, a, _) in items.vals()) {
        let tokenFee = if (token_canister == ?t) { icg_token_fee } else { icp_token_fee };
        try {
          await execute_swap_rollback_with_mode(p, t, a, tokenFee, true);
        } catch (_) {};
      };
      let remainingCount = pending_deposit_entries.size() + pending_rollbacks.size();
      if (remainingCount == 0) {
        #ok("Rollback retry successful: funds recovered.")
      } else {
        #err("Rollback retry failed again for " # Nat.toText(remainingCount) # " pending entries.")
      };
    } finally {
      recovery_in_progress := false;
    };
  };

  // Admin function to manually retry a failed swap rollback.
  public shared ({ caller }) func admin_retry_rollback() : async Result.Result<Text, Text> {
    assert_owner(caller);
    await retry_pending_recoveries();
  };

  public shared query ({ caller }) func get_pending_recoveries() : async {
    deposits : [(Principal, Principal, Nat, Nat)];
    depositTxIds : [(Principal, Principal, Nat, Nat)];
    withdrawals : [(Principal, Principal, Nat, Nat)];
  } {
    guard_query(caller);
    {
      deposits = pending_deposit_entries;
      depositTxIds = pending_deposit_tx_ids;
      withdrawals = pending_rollbacks;
    };
  };

  // Manual tick (call from a scheduler every minute)
  public shared ({caller}) func admin_tick() : async () {
    assert_owner(caller);
    let result = await step(max_per_tick);
    tracked_account_count := purge_untracked_balances();
    
    log_event(#BalanceSyncCompleted({ 
      accountsSynced = result.accountsSynced; 
      transactionsProcessed = result.transactionsProcessed;
      lastIndex = lastProcessedIndex 
    }), ?"Manual sync from admin_tick", ?caller);
  };

  // === Unified Manual Swap Implementation ===
  
  // Swap direction type - using Types from Types.mo
  public type SwapDirection = Types.SwapDirection;
  
  // Get token balance - now in SwapHelpers module
  private func get_token_balance(
    tokenType : { #ICG; #ICP },
    tokenCanister : Principal
  ) : async Nat {
    await SwapHelpers.get_token_balance(tokenType, tokenCanister, Principal.fromActor(this));
  };
  
  // Validate swap preconditions and determine swap amount
  // Swap validation now in SwapValidation module
  private func validate_swap_preconditions(
    direction : SwapDirection,
    requestedAmount : Nat,
    balance : Nat,
    tokenFee : Nat,
    threshold : ?Nat
  ) : Result.Result<Nat, Text> {
    SwapValidation.validate_swap_preconditions(direction, requestedAmount, balance, tokenFee, threshold);
  };
  
  // Convert swap pool error to text - now in SwapValidation module
  private func format_swap_error(e : SwapPoolError) : Text {
    SwapValidation.format_swap_error(e);
  };
  
  // Unified swap function - public API for swapping tokens
  public shared ({ caller }) func swap(
    direction : SwapDirection,
    amount : Nat
  ) : async ManualSwapResult {
    assert_owner(caller);

    let directionName = switch (direction) {
      case (#ICGToICP) "ICG → ICP";
      case (#ICPToICG) "ICP → ICG";
    };

    log_debug("=== swap [" # directionName # "] START ===");
    log_debug("Requested amount (base units): " # Nat.toText(amount));

    // Get required canister IDs
    log_debug("Step 1: Getting canister IDs...");
    let canisterIds = switch (get_canister_ids()) {
      case (#ok(ids)) {
        log_debug("Token canister: " # Principal.toText(ids.token));
        log_debug("Pool canister: " # Principal.toText(ids.pool));
        log_debug("ICP canister: " # Principal.toText(ids.icp));
        ids;
      };
      case (#err(msg)) {
        log_error("ERROR: " # msg);
        return #err(msg);
      };
    };

    // Determine token types and configuration
    // Note: For tCG/ICG pool, ICG is token0 and tCG is token1, so:
    // - ICG → tCG: zeroForOne = true (token0 → token1)
    // - tCG → ICG: zeroForOne = false (token1 → token0)
    let (tokenInType, _tokenOutType, tokenInCanister, tokenInFee, tokenOutFee, zeroForOne, threshold) = switch (direction) {
      case (#ICGToICP) {
        (#ICG : { #ICG; #ICP }, #ICP, canisterIds.token, icg_token_fee, icp_token_fee, swap_zero_for_one, ?swap_threshold_amount);
      };
      case (#ICPToICG) {
        (#ICP : { #ICG; #ICP }, #ICG, canisterIds.icp, icp_token_fee, icg_token_fee, false, null);
      };
    };

    // Get balance
    log_debug("Step 2: Getting " # (switch (tokenInType) { case (#ICG) "ICG"; case (#ICP) "ICP" }) # " balance...");
    let balance = await get_token_balance(tokenInType, tokenInCanister);
    log_debug("Balance: " # Nat.toText(balance));

    // Validate preconditions and determine swap amount
    log_debug("Step 3: Determining swap amount...");
    let grossSwapAmount = switch (validate_swap_preconditions(direction, amount, balance, tokenInFee, threshold)) {
      case (#ok(amount)) {
        log_debug("Swapping amount: " # Nat.toText(amount));
        amount;
      };
      case (#err(msg)) {
        log_error("ERROR: " # msg);
        return #err(msg);
      };
    };
    var swapAmountGross = grossSwapAmount;
    var swapNetAmount = grossSwapAmount;
    var burnAmountGross : Nat = 0;
    var burnNetAmount : Nat = 0;

    if (direction == #ICGToICP) {
      switch (compute_icg_swap_plan(grossSwapAmount, swap_burn_rate_percent)) {
        case (#ok(plan)) {
          swapAmountGross := plan.swapAmount;
          swapNetAmount := plan.swapNetAmount;
          burnAmountGross := plan.burnAmount;
          burnNetAmount := plan.burnNetAmount;
          log_debug(
            "Manual swap burn split - total: "
            # Nat.toText(grossSwapAmount)
            # ", burn gross: "
            # Nat.toText(burnAmountGross)
            # ", burn net: "
            # Nat.toText(burnNetAmount)
            # ", swap gross: "
            # Nat.toText(swapAmountGross)
            # ", swap net: "
            # Nat.toText(swapNetAmount)
          );
        };
        case (#err(msg)) {
          log_error("[Swap] Sell failed — Insufficient balance. The 5% ICG tax must be deducted before selling. " # msg);
          log_event(#SwapFailed({ error = "[Swap] Sell failed - Insufficient balance. The 5% ICG tax must be deducted before selling. " # msg }), null, null);
          return #err(msg);
        };  
      };
    };

    // Get quote for slippage protection (optional)
    //let minAmountOut = 0; // No slippage protection for testing
    //let quoteAmount : ?Nat = null;
    // [FIX]: Get real quote and enforce slippage protection
    let actualSwapAmount = if (direction == #ICGToICP and swapNetAmount > tokenInFee) { swapNetAmount - tokenInFee } else { swapNetAmount };
    let quoteAmount = await get_swap_quote(canisterIds.pool, actualSwapAmount, zeroForOne);
    let minAmountOut = switch (quoteAmount) {
      case (?quote) quote * 90 / 100; // 10% Slippage tolerance
      case (null) {
        return #err("Swap aborted: Slippage protection failed (Quote returned null)");
      };
    };
    log_debug(
      "Swap amount (net): "
      # Nat.toText(swapNetAmount)
      # ", Swap amount (gross): "
      # Nat.toText(swapAmountGross)
      # ", Burn amount (net): "
      # Nat.toText(burnNetAmount)
      # ", Burn amount (gross): "
      # Nat.toText(burnAmountGross)
      # ", Min out: "
      # Nat.toText(minAmountOut)
    );

    // Execute swap based on direction
    // ICG → ICP: Use 4-step ICRC-1 flow (ICG token doesn't support ICRC-2)
    // ICP → ICG: Use ICRC-2 approval + depositFromAndSwap (ICP supports ICRC-2)

    if (direction == #ICGToICP) {
      // === FOUR-STEP ICRC-1 FLOW FOR ICG → ICP ===
      log_debug("Step 4a: Starting 4-step ICRC-1 swap flow for ICG → ICP...");

      let poolSvc : SwapPool = actor (Principal.toText(canisterIds.pool));
      let tokenSvc : Token = actor (Principal.toText(tokenInCanister));

      // Step 1: Calculate pool subaccount and transfer ICG tokens
      let poolSubaccount = compute_pool_subaccount(Principal.fromActor(this));
      log_debug("Step 4b: Transferring " # Nat.toText(swapAmountGross) # " ICG to pool subaccount...");

      let transferResult = await tokenSvc.icrc1_transfer({
        from_subaccount = null;
        to = {
          owner = canisterIds.pool;
          subaccount = ?poolSubaccount;
        };
        amount = swapAmountGross;
        fee = null;
        memo = Memos.swapManual(distribution_round + 1);
        created_at_time = null;
      });

      switch (transferResult) {
        case (#Ok(txId)) {
          log_debug("Step 4c: Transferred ICG to pool subaccount, txId: " # Nat.toText(txId));

          // Journal the ledger transfer BEFORE calling pool.deposit so lost replies or traps stay recoverable.
          upsert_deposit_entry(canisterIds.pool, tokenInCanister, swapNetAmount, tokenInFee);
          record_deposit_tx_id(canisterIds.pool, tokenInCanister, txId, swapNetAmount);

          // Step 2: Deposit to pool (credits internal balance)
          log_debug("Step 4d: Depositing " # Nat.toText(swapNetAmount) # " ICG to pool...");
          let depositResult : SwapPoolResult = try {
            await poolSvc.deposit({
              fee = tokenInFee;
              token = Principal.toText(tokenInCanister);
              amount = swapNetAmount;
            });
          } catch (ex) {
            #err(#InternalError(Error.message(ex)));
          };

          switch (depositResult) {
            case (#ok(_)) {
              subtract_deposit_entry(canisterIds.pool, tokenInCanister, swapNetAmount);
              remove_deposit_tx_id(canisterIds.pool, tokenInCanister, txId);
              log_debug("Step 4e: Deposit successful");

              // Step 3: Execute swap
              log_debug("Step 4f: Executing swap...");
              let actualSwapAmount = if (swapNetAmount > tokenInFee) { swapNetAmount - tokenInFee } else { 0 };
              let amountInText = Nat.toText(actualSwapAmount);
              let amountOutMinText = Nat.toText(minAmountOut);

              let swapResult = await poolSvc.swap({
                amountIn = amountInText;
                zeroForOne = zeroForOne;
                amountOutMinimum = amountOutMinText;
              });

              switch (swapResult) {
                case (#ok(icpReceived)) {
                  log_debug("Step 4g: Swap successful, received " # Nat.toText(icpReceived) # " ICP");

                  // Step 4: Withdraw ICP to indexer
                  log_debug("Step 4h: Withdrawing " # Nat.toText(icpReceived) # " ICP from pool...");
                  let withdrawResult : SwapPoolResult = try {
                    await poolSvc.withdraw({
                      fee = tokenOutFee;
                      token = Principal.toText(canisterIds.icp);
                      amount = icpReceived;
                    });
                  } catch (ex) {
                    #err(#InternalError(Error.message(ex)));
                  };

                  switch (withdrawResult) {
                    case (#ok(_)) {
                      log_debug("Step 4i: Withdraw successful");
                      last_swap_timestamp := Time.now();

                      if (direction == #ICGToICP and team_fee_account != null) {
                        let teamICPShare = (icpReceived * 50) / 450;
                        pending_team_fee_balance += teamICPShare;
                      };

                      // Handle burn if needed
                      var burnNote : Text = if (burnNetAmount == 0) {
                        if (swap_burn_rate_percent == 0) {
                          "Burn not required (rate 0)";
                        } else {
                          "Burn amount below rounding threshold";
                        };
                      } else {
                        "Burn pending";
                      };

                      if (burnNetAmount > 0) {
                        log_debug("Step 4j: Burning " # Nat.toText(burnNetAmount) # " ICG...");
                        let burnResult = await tokenSvc.burn({
                          from_subaccount = null;
                          amount = burnNetAmount;
                          memo = Memos.burnManual(distribution_round + 1);
                          created_at_time = null;
                        });

                        switch (burnResult) {
                          case (#Ok(_)) {
                            total_icg_burned_for_swaps += burnNetAmount;
                            log_debug("Burned " # Nat.toText(burnNetAmount) # " ICG during manual swap (gross: " # Nat.toText(burnAmountGross) # ")");
                            burnNote := "Burned " # Nat.toText(burnNetAmount) # " ICG";
                          };
                          case (#Err(err)) {
                            let errText = transfer_error_to_text(err);
                            log_event(
                              #Error({ message = "Burn failed after manual swap: " # errText }),
                              ?("Failed burn amount: " # Nat.toText(burnNetAmount) # " (gross: " # Nat.toText(burnAmountGross) # ")"),
                              ?caller
                            );
                            pending_burn += burnNetAmount;
                            burnNote := "Burn failed (" # errText # "), retrying next swap";
                          };
                        };
                      };

                      log_event(
                        #SwapExecuted({
                          icgAmount = swapNetAmount;
                          icpReceived = icpReceived;
                          burnNet = burnNetAmount;
                          burnGross = burnAmountGross;
                        }),
                        ?("Manual swap " # directionName # " via 4-step ICRC-1 flow, " # burnNote),
                        ?caller
                      );

                      log_debug("=== swap [" # directionName # "] SUCCESS ===");
                      #ok({
                          icgAmount = swapNetAmount;
                          icpReceived = icpReceived;
                          transactionId = txId;
                        } : ManualSwapOk
                      );
                    };
                    case (#err(e)) {
                      let errorText = format_swap_error(e);
                      log_error("Withdraw ERROR: " # errorText);
                      log_event(
                        #SwapFailed({ error = "Withdraw failed: " # errorText }),
                        ?("Manual swap " # directionName # " failed at withdraw step"),
                        ?caller
                      );
                      // The swap already executed: the ICP sits in the pool's
                      // unused balance. Record it so admin_retry_rollback() can
                      // withdraw it instead of leaving it stranded.
                      record_stranded_pool_funds(canisterIds.pool, canisterIds.icp, icpReceived, tokenOutFee);
                      if (direction == #ICGToICP and team_fee_account != null) {
                        pending_team_fee_balance += (icpReceived * 50) / 450;
                      };
                      log_debug("=== swap [" # directionName # "] FAILED (Withdraw) ===");
                      #err("Withdraw failed: " # errorText);
                    };
                  };
                };
                case (#err(e)) {
                  let errorText = format_swap_error(e);
                  log_error("Swap ERROR: " # errorText);
                  log_event(
                    #SwapFailed({ error = errorText }),
                    ?("Manual swap " # directionName # " failed at swap step, net amount: " # Nat.toText(swapNetAmount)),
                    ?caller
                  );
                  // [FIX]: Rollback stranded funds
                  await execute_swap_rollback(canisterIds.pool, tokenInCanister, actualSwapAmount, tokenInFee);
                  log_debug("=== swap [" # directionName # "] FAILED (Swap) ===");
                  #err(errorText);
                };
              };
            };
            case (#err(e)) {
              let errorText = format_swap_error(e);
              log_error("Deposit ERROR: " # errorText);
              log_event(
                #SwapFailed({ error = "Deposit failed: " # errorText }),
                ?("Manual swap " # directionName # " failed at deposit step (txId: " # Nat.toText(txId) # ")"),
                ?caller
              );
              log_event(
                #RollbackFailed({ pool = Principal.toText(canisterIds.pool); amount = swapNetAmount }),
                ?("Deposit outcome uncertain or failed after ledger transfer (txId: " # Nat.toText(txId) # "). Journaled for admin_retry_rollback()."),
                null,
              );
              log_debug("=== swap [" # directionName # "] FAILED (Deposit) ===");
              #err("Deposit failed: " # errorText);
            };
          };
        };
        case (#Err(err)) {
          let errText = transfer_error_to_text(err);
          log_error("Transfer ERROR: " # errText);
          log_event(
            #SwapFailed({ error = "Transfer failed: " # errText }),
            ?("Manual swap " # directionName # " failed at transfer step"),
            ?caller
          );
          log_debug("=== swap [" # directionName # "] FAILED (Transfer) ===");
          #err("Transfer failed: " # errText);
        };
      };
    } else {
      // === ICRC-2 APPROVAL FLOW FOR ICP → ICG ===
      log_debug("Step 4: Using ICRC-2 approval flow for ICP → ICG...");

      // Approve pool to spend ICP tokens
      log_debug("Step 4a: Approving pool to spend ICP tokens...");
      let approveResult = await approve_token_spending(
        tokenInType,
        tokenInCanister,
        canisterIds.pool,
        swapNetAmount,
        tokenInFee
      );

      switch (approveResult) {
        case (#ok(allowance)) {
          log_debug("Step 4b: Approval successful. Allowance: " # Nat.toText(allowance));

          // Execute swap using depositFromAndSwap
          log_debug("Step 4c: Calling depositFromAndSwap...");
          let poolSvc : SwapPool = actor (Principal.toText(canisterIds.pool));

          let amountInText = Nat.toText(swapNetAmount);
          let amountOutMinText = Nat.toText(minAmountOut);

          log_debug(
            "Swap params - tokenInFee: " # Nat.toText(tokenInFee)
            # ", amountIn: " # amountInText
            # ", zeroForOne: " # (if (zeroForOne) "true" else "false")
            # ", amountOutMin: " # amountOutMinText
            # ", tokenOutFee: " # Nat.toText(tokenOutFee)
          );

          let swapResult : SwapPoolResult = try {
            await poolSvc.depositFromAndSwap(
              {
                tokenInFee = tokenInFee;
                amountIn = amountInText;
                zeroForOne = zeroForOne;
                amountOutMinimum = amountOutMinText;
                tokenOutFee = tokenOutFee;
              } : DepositAndSwapArgs
            );
          } catch (ex) {
            #err(#InternalError(Error.message(ex)));
          };

          log_debug("Swap result received");
          switch (swapResult) {
            case (#ok(txIdOrAmount)) {
              log_debug("Swap SUCCESS! TxID/Amount: " # Nat.toText(txIdOrAmount));
              let withdrawResult : SwapPoolResult = try {
                await poolSvc.withdraw({
                  fee = tokenOutFee;
                  token = Principal.toText(canisterIds.token);
                  amount = txIdOrAmount;
                });
              } catch (ex) {
                #err(#InternalError(Error.message(ex)));
              };
              switch (withdrawResult) {
                case (#ok(_)) {
                  last_swap_timestamp := Time.now();

                  log_event(
                    #SwapExecuted({
                      icgAmount = txIdOrAmount;
                      icpReceived = swapNetAmount;
                      burnNet = 0;
                      burnGross = 0;
                    }),
                    ?("Manual swap " # directionName # " via ICPSwap depositFromAndSwap, amount out: " # Nat.toText(txIdOrAmount)),
                    ?caller
                  );

                  log_debug("=== swap [" # directionName # "] SUCCESS ===");
                  #ok({
                      icgAmount = txIdOrAmount;
                      icpReceived = swapNetAmount;
                      transactionId = txIdOrAmount;
                  } : ManualSwapOk);
                };
                case (#err(e)) {
                  await execute_swap_rollback(canisterIds.pool, canisterIds.token, txIdOrAmount, tokenOutFee);
                  #err("Withdraw failed: " # format_swap_error(e));
                };
              };
            };
            case (#err(e)) {
              let errorText = format_swap_error(e);
              log_error("Swap ERROR: " # errorText);
              log_event(
                #SwapFailed({ error = errorText }),
                ?("Manual swap " # directionName # " failed, net amount: " # Nat.toText(swapNetAmount)),
                ?caller
              );
              // [FIX]: Rollback stranded ICP funds if the swap fails after deposit
              await execute_swap_rollback(canisterIds.pool, tokenInCanister, swapNetAmount, tokenInFee);
              log_debug("=== swap [" # directionName # "] FAILED ===");
              #err(errorText);
            };
          };
        };
        case (#err(e)) {
          log_error("Approval ERROR: " # e);
          log_event(
            #SwapFailed({ error = "Approval failed: " # e }),
            ?("Manual swap approval failed"),
            ?caller
          );
          log_debug("=== swap [" # directionName # "] FAILED (Approval) ===");
          #err("Approval failed: " # e);
        };
      };
    };
  };

  // Generic utility to process any array in chunks (prevents canister call limits)
  private func process_in_chunks<T>(
    items : [T],
    chunkSize : Nat,
    process : ([T]) -> async ()
  ) : async () {
    var offset : Nat = 0;
    while (offset < items.size()) {
      let end = if (offset + chunkSize > items.size()) items.size() else (offset + chunkSize);
      let currentChunkSize = if (end > offset) end - offset else 0;
      let chunk = Array.tabulate<T>(currentChunkSize, func(i) { items[offset + i] });
      
      await process(chunk);
      
      offset += chunkSize;
    };
  };

  // One indexing step
  private func step(maxPerTick : Nat) : async {
    accountsSynced : Nat;
    transactionsProcessed : Nat;
  } {
    await step_internal(maxPerTick, false);
  };

  private func step_internal(maxPerTick : Nat, fromDistribution : Bool) : async {
    accountsSynced : Nat;
    transactionsProcessed : Nat;
  } {
    if (not fromDistribution and distribution_in_progress) {
      return { accountsSynced = 0; transactionsProcessed = 0 };
    };
    let entryEpoch = sync_epoch;
    let token = switch (token_canister) {
      case (?t) t;
      case (null) return { accountsSynced = 0; transactionsProcessed = 0 };
    };
    let svc : Token = actor (Principal.toText(token));
    let start : Nat = switch (lastProcessedIndex) {
      case (null) 0;
      case (?i) i + 1;
    };
    if (maxPerTick == 0) return {
      accountsSynced = 0;
      transactionsProcessed = 0;
    };
    let resp = await svc.get_transactions({ start = start; length = maxPerTick });
    if ((not fromDistribution and distribution_in_progress) or sync_epoch != entryEpoch) {
      return { accountsSynced = 0; transactionsProcessed = 0 };
    };

    // Legacy get_transactions returns live transactions and archive references
    // separately. Only consume a contiguous prefix starting at our cursor: an
    // unavailable archive must never let a later archive/live page skip history.
    let end = Nat.min(start + maxPerTick, resp.log_length);
    // Token.mo exposes the first retained ledger index, even when this request
    // starts later; its returned live array starts at max(request start, first_index).
    let firstLive = Nat.max(start, resp.first_index);
    let transactions = Buffer.Buffer<Types.Transaction>(Nat.min(maxPerTick, 500));
    var next = start;
    label collect while (next < end) {
      if (next >= firstLive) {
        let offset = next - firstLive;
        if (offset < resp.transactions.size()) {
          let count = Nat.min(end - next, resp.transactions.size() - offset);
          var i = 0;
          while (i < count) {
            transactions.add(resp.transactions[offset + i]);
            i += 1;
          };
          next += count;
          break collect;
        };
      };

      // Archive references are not guaranteed to be ordered. Find the range
      // covering exactly the next transaction, including a partially read range.
      var found = false;
      label ranges for (archive in resp.archived_transactions.vals()) {
        let archiveEnd = archive.start + archive.length;
        if (archive.start <= next and next < archiveEnd) {
          found := true;
          let length = Nat.min(end - next, archiveEnd - next);
          let page = await archive.callback({ start = next; length = length });
          let count = Nat.min(length, page.transactions.size());
          var i = 0;
          while (i < count) {
            transactions.add(page.transactions[i]);
            i += 1;
          };
          next += count;
          // Retry from this exact position next tick if the archive caps its page.
          if (count < length) break collect;
          break ranges;
        };
      };
      if (not found) break collect;
    };
    if (start < end and transactions.size() == 0) {
      throw Error.reject("Transaction history unavailable at index " # Nat.toText(start));
    };

    // Deduplicate accounts in this batch to minimize downstream balance queries
    let touched = Buffer.Buffer<Account>(16);
    // Sized for a normal tick (up to 16 transfers); a burst grows it by doubling
    let seen = HashMap.HashMap<Account, ()>(500, AccountUtils.accountEq, AccountUtils.accountHash);

    for (t in transactions.vals()) {
      switch (t.mint) { case (?m) { addUnique(touched, seen, m.to) }; case (null) {} };
      switch (t.transfer) {
        case (?x) { addUnique(touched, seen, x.from); addUnique(touched, seen, x.to) };
        case (null) {};
      };
      switch (t.burn) {
        case (?b) { addUnique(touched, seen, b.from) };
        case (null) {};
      };
    };

    var syncAborted = false;
    if (touched.size() > 0) {
      let accounts = Buffer.toArray(touched);
      // ICRC-4 limit safeguard
      // Heavy traffic: Token canister trap if we request > 200 balances at once, so we chunk accounts to avoid exceeding canister limits and prevent traps
      // [User Optimization]: Token canister max balances raised to 1000, so we can fetch 1000 at a time!
      let batchSize : Nat = 1000;
      // Use our generic chunking utility to fetch balances safely (max 1000 per call)
      await process_in_chunks<Account>(
        accounts,
        batchSize,
        func(chunk : [Account]) : async () {
          let balancesArr = await svc.icrc4_balance_of_batch({
            accounts = chunk;
          });
          if (balancesArr.size() != chunk.size()) {
            throw Error.reject("Token returned an incomplete balance batch");
          };
          if ((not fromDistribution and distribution_in_progress) or sync_epoch != entryEpoch) {
            syncAborted := true;
            return;
          };
          var i : Nat = 0;
          while (i < chunk.size()) {
            let bal = balancesArr[i];
            if (should_cache_account(chunk[i]) and bal >= min_holder_balance) {
              balances.put(chunk[i], bal);
            } else {
              // Always evict: pending_rewards are stored separately and paid
              // regardless of whether the account appears in the balance cache.
              ignore balances.remove(chunk[i]);
            };
            i += 1;
          };
        },
      );
    };
    if (syncAborted or (not fromDistribution and distribution_in_progress) or sync_epoch != entryEpoch) {
      return { accountsSynced = 0; transactionsProcessed = 0 };
    };
    // Update cursors if we actually processed anything
    if (transactions.size() > 0) {
      lastProcessedIndex := ?(next - 1);
      last_updated_at_nanos := Time.now();
    };
    let syncedCount = touched.size();
    let processedCount = transactions.size();
    return {
      accountsSynced = syncedCount;
      transactionsProcessed = processedCount;
    };
  };

  // === Read APIs ===
  public shared query ({ caller }) func status() : async {
    token : ?Principal;
    lastIndex : ?Nat;
    accounts : Nat;
    updatedAtNanos : Int;
    dexCanister : ?Principal;
    poolCanister : ?Principal;
    icpCanister : ?Principal;
    swapThreshold : Nat;
    swapIntervalMinutes : Nat;
    icgTokenFee : Nat;
    icpTokenFee : Nat;
    swapZeroForOne : Bool;
    swapBurnRatePercent : Nat;
    totalIcgBurnedForSwaps : Nat;
    balanceSyncTimerRunning : Bool;
    balanceSyncIntervalMinutes : Nat;
    distributionTimerRunning : Bool;
    distributionIntervalMinutes : Nat;
    swapTimerRunning : Bool;
    distributionBatchSize : Nat;
    parallelTransferLimit : Nat;
    minRewardThreshold : Nat;
    lastDistributionTimestamp : Int;
    distributionRound : Nat;
    streakSyncFails : Nat;
  } {
    guard_query(caller);
    {
      token = token_canister;
      lastIndex = lastProcessedIndex;
      accounts = tracked_account_count;
      updatedAtNanos = last_updated_at_nanos;
      dexCanister = dex_canister_id;
      poolCanister = pool_canister_id;
      icpCanister = icp_canister_id;
      swapThreshold = swap_threshold_amount;
      swapIntervalMinutes = swap_interval_minutes;
      icgTokenFee = icg_token_fee;
      icpTokenFee = icp_token_fee;
      swapZeroForOne = swap_zero_for_one;
      swapBurnRatePercent = swap_burn_rate_percent;
      totalIcgBurnedForSwaps = total_icg_burned_for_swaps;
      balanceSyncTimerRunning = balance_sync_timer_running;
      balanceSyncIntervalMinutes = balance_sync_interval_minutes;
      distributionTimerRunning = distribution_timer_running;
      distributionIntervalMinutes = distribution_interval_minutes;
      swapTimerRunning = swap_timer_running;
      distributionBatchSize = parallel_transfer_limit;
      parallelTransferLimit = parallel_transfer_limit;
      minRewardThreshold = min_reward_threshold;
      lastDistributionTimestamp = last_distribution_timestamp;
      distributionRound = distribution_round;
      streakSyncFails = sync_fail_streak;
    }
  };

  // Query function for cycle management metrics
  public shared query ({ caller }) func cycle_status() : async {
    autoTopupEnabled : Bool;
    minCyclesThreshold : Nat;
    topupAmountCycles : Nat;
    minIcpReserve : Nat;
    targetCanisterForTopup : ?Principal;
    totalCyclesDeposited : Nat;
    lastTopupTimestamp : Int;
    cycleTopupCount : Nat;
    reducedBurnRatePercent : Nat;
  } {
    guard_query(caller);
    {
      autoTopupEnabled = auto_topup_enabled;
      minCyclesThreshold = min_cycles_threshold;
      topupAmountCycles = topup_amount_cycles;
      minIcpReserve = min_icp_reserve;
      targetCanisterForTopup = target_canister_for_topup;
      totalCyclesDeposited = total_cycles_deposited;
      lastTopupTimestamp = last_topup_timestamp;
      cycleTopupCount = cycle_topup_count;
      reducedBurnRatePercent = reduced_burn_rate_percent;
    }
  };

  // Query helpers now in QueryHelpers module
  public shared query ({ caller })func get_nonzero_accounts_page(offset : Nat, limit : Nat) : async [{ account : Account; balance : Nat }] {
    assert_owner(caller);
    QueryHelpers.get_accounts_page(balances, offset, limit);
  };

  // Get paginated preview of accounts with ICG balances and calculated ICP rewards
  public shared ({caller}) func get_rewards_preview(offset : Nat, limit : Nat) : async {
    availableICP : Nat;
    totalUserBalances : Nat;
    accounts : [{ account : Account; balance : Nat; reward : Nat }];
    totalAccounts : Nat;
  } {
    assert_owner(caller);
    let icpCanister = switch (icp_canister_id) {
      case (?icp) icp;
      case (null) {
        return {
          availableICP = 0;
          totalUserBalances = 0;
          accounts = [];
          totalAccounts = 0;
        };
      };
    };

    let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));

    // Get indexer canister's ICP balance
    let indexerAccount : Account = {
      owner = Principal.fromActor(this);
      subaccount = null;
    };
    let ledgerBalance = await icpLedger.icrc1_balance_of(indexerAccount);
    // An uncertain transfer may already have spent these funds, or may still
    // need them. Do not allocate that liability to another holder.
    let reservedICP = reserved_unknown_icp() + pending_team_fee_balance;
    let availableICP = if (ledgerBalance > reservedICP) { ledgerBalance - reservedICP } else { 0 };
    // Pending rewards are claims on funds already held by the Indexer.
    // Only the remainder can create new proportional rewards this round.
    let pendingICP = reserved_pending_icp();
    let newRewardPool = if (availableICP > pendingICP) { availableICP - pendingICP } else { 0 };

    // Calculate total user ICG balances
    let totalUserBalances = calculate_total_user_balances();

    if (limit == 0) {
      return {
        availableICP = availableICP;
        totalUserBalances = totalUserBalances;
        accounts = [];
        totalAccounts = 0;
      };
    };

    let feePerTransfer : Nat = 10_000;
    type RewardRow = { account : Account; balance : Nat; reward : Nat };

    // Top-K selection instead of a full sort: keep only the k = offset + limit
    // highest rewards in a min-heap while scanning. O(n log k) time, O(k) memory,
    // and every account is considered, so the page is always the true top slice.
    let maxPreviewLimit : Nat = 200;
    let pageLimit = Nat.min(limit, maxPreviewLimit);
    let k = offset + pageLimit;
    let topK = Heap.Heap<RewardRow>(func(a, b) { Nat.compare(a.reward, b.reward) });
    var kept : Nat = 0;
    var total : Nat = 0;

    for ((account, balance) in balances.entries()) {
      if (should_track_account(account) and balance > 0 and totalUserBalances > 0) {
        let icpReward = get_user_total_icp_reward(account, balance, totalUserBalances, newRewardPool);
        if (icpReward.total > feePerTransfer + min_reward_threshold) {
          total += 1;
          let row : RewardRow = { account = account; balance = balance; reward = icpReward.total - feePerTransfer };
          if (kept < k) {
            topK.put(row);
            kept += 1;
          } else {
            switch (topK.peekMin()) {
              case (?smallest) {
                if (row.reward > smallest.reward) {
                  ignore topK.removeMin();
                  topK.put(row);
                };
              };
              case (null) {};
            };
          };
        };
      };
    };

    // A holder can sell all ICG yet still be owed a reward from an earlier
    // round. Include that pending claim in the same preview as distribution.
    for ((account, pendingAmount) in pending_rewards.entries()) {
      let balance = switch (balances.get(account)) { case (?b) b; case (null) 0 };
      if (balance == 0 and should_track_account(account) and pendingAmount > feePerTransfer + min_reward_threshold) {
        total += 1;
        let row : RewardRow = { account = account; balance = 0; reward = pendingAmount - feePerTransfer };
        if (kept < k) {
          topK.put(row);
          kept += 1;
        } else {
          switch (topK.peekMin()) {
            case (?smallest) {
              if (row.reward > smallest.reward) {
                ignore topK.removeMin();
                topK.put(row);
              };
            };
            case (null) {};
          };
        };
      };
    };

    if (offset >= total) {
      return {
        availableICP = availableICP;
        totalUserBalances = totalUserBalances;
        accounts = [];
        totalAccounts = total;
      };
    };

    // Drain the heap: removeMin yields ascending order, so index (kept-1-j) is the j-th highest
    let ascending = Buffer.Buffer<RewardRow>(kept);
    label drain loop {
      switch (topK.removeMin()) {
        case (?row) ascending.add(row);
        case (null) break drain;
      };
    };

    let out = Buffer.Buffer<RewardRow>(kept - offset);
    var j : Nat = offset;
    while (j < kept) {
      out.add(ascending.get(kept - 1 - j));
      j += 1;
    };

    {
      availableICP = availableICP;
      totalUserBalances = totalUserBalances;
      accounts = Buffer.toArray(out);
      totalAccounts = total;
    };
  };

  private func addUnique(buf : Buffer.Buffer<Account>, seen : HashMap.HashMap<Account, ()>, acc : Account) : () {
    let canonical = AccountUtils.canonicalize(acc);
    if (should_cache_account(canonical)) {
      AccountUtils.addUnique(buf, seen, canonical);
    } else {
      ignore balances.remove(canonical);
    };
  };

  // === Reward Distribution ===
  
  // Excluded accounts stay in balances so they can become eligible again,
  // but their holdings must not dilute the current holders' rewards.
  private func calculate_total_user_balances() : Nat {
    var total : Nat = 0;
    for ((account, balance) in balances.entries()) {
      if (should_track_account(account)) { total += balance };
    };
    total;
  };

  /// Check if a principal belongs to a canister or a user
  /// 
  /// Principal Types on the Internet Computer:
  /// - User principals (self-authenticating): Exactly 29 bytes
  ///   * Derived from public keys
  ///   * Examples: "eiv3a-p7fkw-...", "3rumk-veqtb-..."
  /// 
  /// - Canister principals: 10 bytes
  ///   * Assigned by the IC
  ///   * Examples: "udbuc-haaaa-...", "qbrg2-kaaaa-..."
  /// 
  /// Assumption: this length check relies on the IC's current behaviour of assigning
  /// 10-byte canister IDs. The spec does not fix the length of canister IDs (class byte
  /// 0x01); a 29-byte one would be treated as a user. Signed users are always 29 bytes
  /// (SHA-224 of the public key + class byte 0x02), so no user is misclassified.
  ///
  /// This distinction is critical for reward distribution - we only distribute
  /// rewards to real users, not to smart contracts/canisters.
  /// 
  /// @param p - Principal to check
  /// @return true if canister principal, false if user principal
  private func is_canister_principal(p : Principal) : Bool {
    let blob = Principal.toBlob(p);
    blob.size() < 29
  };

  private func is_registered_compounder_vault(p : Principal) : Bool {
    Array.find<Principal>(compounder_vaults, func(c) { c == p }) != null;
  };

  // Queries are free only when called from a wallet; calls from other canisters are paid by us
  private func guard_query(caller : Principal) {
    if (not Principal.isAnonymous(caller) and is_canister_principal(caller)) {
      D.trap("Inter-canister query calls are not allowed");
    };
  };

  /// Determine if an account should be cached during balance sync.
  /// Excluded users remain cached so removing an exclusion restores their
  /// current holdings without replaying historical token transactions.
  /// 
  /// Filtering rules:
  /// 1. Exclude the indexer canister itself (self)
  /// 2. Exclude all canister principals (only track human users)
  /// 3. Explicitly check pool and dex canisters for clarity
  /// 
  /// Why filter canisters?
  /// - Rewards are meant for token holders (users), not smart contracts
  /// - Canisters like pools, DEXes hold tokens temporarily during swaps
  /// - Including them would dilute rewards for actual users
  /// 
  /// @param account - Account to evaluate
  /// @return true if account should be tracked, false otherwise
  private func should_cache_account(account : Account) : Bool {
    // Filter out indexer canister itself
    if (account.owner == Principal.fromActor(this)) {
      return false;
    };
    // Registered vaults remain cached even when temporarily reward-excluded.
    if (is_registered_compounder_vault(account.owner)) {
      return true;
    };

    // Filter out all canister principals (keep only user principals)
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

    // Allow user principals (29 bytes)
    true;
  };

  /// Eligibility is separate from the balance cache: excluded balances must
  /// not dilute the distribution denominator or receive new rewards.
  private func should_track_account(account : Account) : Bool {
    should_cache_account(account) and not is_excluded_from_rewards(account.owner);
  };

  // Refresh the eligible count without removing cached balances.
  private func update_tracked_account_count() : () {
    var count : Nat = 0;
    for ((account, _) in balances.entries()) {
      if (should_track_account(account)) {
        count += 1;
      };
    };
    tracked_account_count := count;
  };

  // Remove non-cacheable and settled zero balances; return eligible count.
  private func purge_untracked_balances() : Nat {
    let toRemove = Buffer.Buffer<Account>(8);
    var eligibleCount : Nat = 0;
    for ((account, balance) in balances.entries()) {
      let eligible = should_track_account(account);
      if (eligible) { eligibleCount += 1 };
      if (not should_cache_account(account)) {
        // Always remove untracked accounts (canisters, self)
        toRemove.add(account);
      } else if (balance == 0 or balance < min_holder_balance) {
        // Evict dust/zero balances unconditionally. pending_rewards are stored
        // in a separate map and paid out regardless of balance cache membership.
        toRemove.add(account);
        if (eligible) { eligibleCount -= 1 };
      };
    };
    for (account in toRemove.vals()) {
      ignore balances.remove(account);
    };
    eligibleCount;
  };

  // Distribute ICP rewards proportionally based on user ICG balances (chunked implementation)
  public shared ({ caller }) func distribute_rewards() : async {
    totalAccounts : Nat;
    successful : Nat;
    failed : Nat;
    availableICP : Nat;
    totalUserBalances : Nat;
    distributedICP : Nat;
    feePerTransfer : Nat;
    results : [TransferResult];
    distributionRound : Nat;
  } {
    //assert if the callet is the owner
    assert_owner(caller);
    await distribute_rewards_impl();
  };
  
  // The amount includes any older pending debt included in this payout.
  // Replace it so a failed or partial attempt does not count that debt twice.
  private func set_pending_reward(acc : Account, amount : Nat) {
    pending_rewards.put(acc, amount);
  };

  // Read: Returns the user's pending reward safely (0 if none).
  private func get_pending_reward(acc : Account) : Nat {
    switch (pending_rewards.get(acc)) { case (?v) v; case (null) 0 }
  };

  private func get_user_total_icp_reward(account : Account, balance : Nat, totalUserBalances : Nat, availableICP : Nat) : { total : Nat; pending : Nat } {
    let icpReward = DistributionCalculations.calculate_reward(balance, totalUserBalances, availableICP);
    let previousPending = get_pending_reward(account);
    return { total = icpReward + previousPending; pending = previousPending };
  };

  // Delete: Safely removes the user's debt once it has been processed.
  private func clear_pending_reward(acc : Account) {
    pending_rewards.delete(acc);
  };

  private func remove_unknown_transfer(t : UnknownTransfer) {
    unknown_transfers := Array.filter<UnknownTransfer>(unknown_transfers, func(x) {
      x.round != t.round or x.created_at_time != t.created_at_time or not accountEq(x.account, t.account)
    });
  };

  private func reserved_unknown_icp() : Nat {
    var reserved : Nat = 0;
    for (t in unknown_transfers.vals()) { reserved += t.amount + t.fee };
    for (t in unresolved_transfers.vals()) { reserved += t.amount + t.fee };
    reserved;
  };

  private func reserved_pending_icp() : Nat {
    var reserved : Nat = 0;
    for ((_, amount) in pending_rewards.entries()) { reserved += amount };
    reserved;
  };

  private func add_rewarded_wallet_total(wallet : Principal, netReward : Nat, round : Nat) {
    let prev : WalletRewardRecord = switch (rewarded_wallet_totals.get(wallet)) {
      case (?r) r;
      case (null) { { total = 0; lastRound = 0; lastAmount = 0 } };
    };
    let (lastRound, lastAmount) =
      if (round > prev.lastRound) { (round, netReward) }                          // newer payment
      else if (round == prev.lastRound) { (round, prev.lastAmount + netReward) }  // same round, e.g. 2 subaccounts
      else { (prev.lastRound, prev.lastAmount) };                                 // late settle of an older round
    let total = prev.total + netReward;
    rewarded_wallet_totals.put(wallet, { total; lastRound; lastAmount });

    // Only this wallet's total changed. Rank at most six candidates, rather
    // than sorting the entire wallet map after each payment.
    let candidates = Buffer.Buffer<(Principal, Nat)>(6);
    for (entry in top_rewarded_wallets.vals()) {
      if (entry.0 != wallet) { candidates.add(entry) };
    };

    candidates.add((wallet, total));
    let ranked = Array.sort<(Principal, Nat)>(Buffer.toArray(candidates), func(a, b) {
      if (a.1 > b.1) { #less }
      else if (a.1 < b.1) { #greater }
      else { Text.compare(Principal.toText(a.0), Principal.toText(b.0)) };
    });

    let count = if (ranked.size() < 5) { ranked.size() } else { 5 };
    top_rewarded_wallets := Array.tabulate<(Principal, Nat)>(count, func(i) { ranked[i] });
  };

  // Re-sends each unknown-outcome transfer with identical arguments. The ledger
  // answers #Duplicate if the original went through, so nobody is paid twice.
  // Only called from distribute_rewards_inner, inside the distribution lock.
  private func settle_unknown_transfers(icpLedger : ICPLedger) : async* () {
    for (t in unknown_transfers.vals()) {
      let result : ?TransferResult = try {
        ?(await icpLedger.icrc1_transfer({
          from_subaccount = null;
          to = t.account;
          amount = t.amount;
          fee = ?t.fee;
          memo = t.memo;
          created_at_time = ?t.created_at_time;
        }))
      } catch (_) { null };

      let resolved = switch (result) {
        case (null) { false }; // Still unknown; try again next round
        case (?#Ok(_) or ?#Err(#Duplicate(_))) {
          // Paid exactly once: count it now
          add_rewarded_wallet_total(t.account.owner, t.amount, t.round);
          ignore Set.put(unique_rewarded_wallets, Set.phash, t.account.owner);
          total_net_rewards_distributed += t.amount;
          total_user_rewards_distributed += t.amount + t.fee;
          log_event(
            #UnknownTransferSettled({
              originalRound = t.round;
              settledAtRound = distribution_round;
              wallet = t.account.owner;
              amount = t.amount;
            }),
            null,
            null,
          );
          true;
        };
        case (?#Err(#TooOld)) {
          // Past the ledger's 24h dedup window: cannot tell if it was paid.
          // Never auto-pay; keep it for a manual ledger check.
          unresolved_transfers := Array.append<UnknownTransfer>(unresolved_transfers, [t]);
          log_event(
            #Info({ message = "Unknown transfer past dedup window; check ledger manually" }),
            ?(Principal.toText(t.account.owner) # " round " # Nat.toText(t.round) # " amount " # Nat.toText(t.amount)),
            null,
          );
          true;
        };
        case (?#Err(_)) {
          // An error from this retry cannot resolve the earlier unknown attempt.
          false;
        };
      };

      if (resolved) {
        remove_unknown_transfer(t);
      };
    };
  };


  // Implementation shared by both public and internal functions
  /// Core distribution implementation with parallel transfer execution
  /// 
  /// Distribution Flow:
  /// 1. Get indexer's accumulated ICP balance (from swaps)
  /// 2. Calculate total ICG token balances across all tracked users
  /// 3. Calculate proportional rewards for each user: (user_balance / total_balance) * available_ICP
  /// 4. Filter out dust amounts (rewards below threshold)
  /// 5. Execute ICP transfers to users in parallel batches
  /// 
  /// Performance Optimizations:
  /// - Hardcoded ICP fee (10,000 e8s) - no async call needed
  /// - Cached balance - check once at start, track locally
  /// - Parallel execution - fire up to 50 transfers simultaneously per batch
  /// 
  /// Time Complexity:
  /// - Sequential (old): O(n) time, ~0.4s per transfer
  ///   * 9 users: 3.71 seconds
  ///   * 1000 users: ~7 minutes
  /// 
  /// - Parallel (new): O(ceil(n/50)) batches, ~0.5s per batch
  ///   * 9 users: 0.49 seconds (7.6x speedup!)
  ///   * 1000 users: ~10 seconds (20 batches × 0.5s)
  /// 
  /// @return Distribution results including success/failure counts and detailed metrics
  private func distribute_rewards_impl() : async DistributionResult {
    if (distribution_in_progress) {
      return {
        totalAccounts = 0;
        successful = 0;
        failed = 0;
        availableICP = 0;
        totalUserBalances = 0;
        distributedICP = 0;
        feePerTransfer = 10_000;
        results = [];
        distributionRound = distribution_round
      };
    };
    distribution_in_progress := true;
    sync_epoch += 1;
    try { await* distribute_rewards_inner() }
    finally { distribution_in_progress := false };
  };

  private func distribute_rewards_inner() : async* DistributionResult {
    // Capture start timestamp
    let startTimestamp = Time.now();
    
    // Get ICP canister
    let icpCanister = switch (icp_canister_id) {
      case (?icp) icp;
      case (null) D.trap(Types.Errors.ICP_CANISTER_NOT_SET);
    };
    
    let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));

    // OPTIMIZATION: Hardcode ICP fee instead of async call
    // ICP transfer fee is standard: 10,000 e8s (0.0001 ICP)
    // This value is consistent across ICP ledger and doesn't change
    // Savings: 1 async call (~200ms)
    let feePerTransfer : Nat = 10_000;

    // Settle transfers whose outcome was unknown in an earlier round,
    // before reading the balance this round distributes.
    await* settle_unknown_transfers(icpLedger);

    // Get indexer canister's ICP balance (accumulated from swaps)
    let indexerAccount : Account = {
      owner = Principal.fromActor(this);
      subaccount = null;
    };
    let ledgerBalance = await icpLedger.icrc1_balance_of(indexerAccount);
    // Unknown ledger outcomes and team fee pending balance remain liabilities until resolved.
    let reservedICP = reserved_unknown_icp() + pending_team_fee_balance;
    let availableICP = if (ledgerBalance > reservedICP) { ledgerBalance - reservedICP } else { 0 };
    // Prior pending debts use this balance before any new proportional award.
    let pendingICP = reserved_pending_icp();
    let newRewardPool = if (availableICP > pendingICP) { availableICP - pendingICP } else { 0 };

    if (availableICP == 0) {
      return {
        totalAccounts = 0;
        successful = 0;
        failed = 0;
        availableICP = 0;
        totalUserBalances = 0;
        distributedICP = 0;
        feePerTransfer = feePerTransfer;
        results = [];
        distributionRound = distribution_round;
      };
    };

    // Ensure the indexer is caught up with the token ledger before distributing
    // so stale cached balances (e.g. from a >500 tx burst) cannot receive payouts.
    if (token_canister != null and max_per_tick > 0) {
      var syncResult = await step_internal(max_per_tick, true);
      while (syncResult.transactionsProcessed > 0) {
        syncResult := await step_internal(max_per_tick, true);
      };
    };

    // Refresh all cached balances in one pass so all reward weights reflect
    // a consistent ledger state (prevents cross-page transfer inflation).
    switch (token_canister) {
      case (?t) {
        let svc : Token = actor (Principal.toText(t));
        let cachedAccounts = Buffer.Buffer<Account>(balances.size());
        for ((acc, _) in balances.entries()) {
          cachedAccounts.add(acc);
        };
        if (cachedAccounts.size() > 0) {
          let allAccounts = Buffer.toArray(cachedAccounts);
          await process_in_chunks<Account>(
            allAccounts,
            1000,
            func(chunk : [Account]) : async () {
              let balancesArr = await svc.icrc4_balance_of_batch({ accounts = chunk });
              if (balancesArr.size() != chunk.size()) {
                throw Error.reject("Token returned an incomplete balance batch");
              };
              var i : Nat = 0;
              while (i < chunk.size()) {
                let bal = balancesArr[i];
                if (should_cache_account(chunk[i]) and bal >= min_holder_balance) {
                  balances.put(chunk[i], bal);
                } else {
                  ignore balances.remove(chunk[i]);
                };
                i += 1;
              };
            },
          );
          if (max_per_tick > 0) {
            var postRefreshSync = await step_internal(max_per_tick, true);
            while (postRefreshSync.transactionsProcessed > 0) {
              postRefreshSync := await step_internal(max_per_tick, true);
            };
          };
        };
      };
      case (null) {};
    };

    // Calculate total user ICG balances (for proportional distribution)
    let totalUserBalances = calculate_total_user_balances();

    // Collect all accounts with balances and calculate rewards
    // Fee is charged to users (deducted from their reward), so we don't pay fees
    // User's net reward = calculated_reward - feePerTransfer
    let accountsWithRewards = Buffer.Buffer<{ account : Account; balance : Nat; reward : Nat }>(32);
    for ((account, balance) in balances.entries()) {
      if (should_track_account(account) and balance > 0 and totalUserBalances > 0) {
        // Calculate proportional ICP reward: (user_balance / total_balances) * available_ICP
        // Add any previously failed/pending rewards for this account
        let icpReward= get_user_total_icp_reward(account, balance, totalUserBalances, newRewardPool);
        // Deduct fee from user's reward (they pay the fee, not us)
        // Only include rewards that are above threshold + fee (so user gets something after fee)
        if (icpReward.total > feePerTransfer + min_reward_threshold) {
          // User's net reward after fee deduction
          let userNetReward = icpReward.total - feePerTransfer;
          accountsWithRewards.add({ account = account; balance = balance; reward = userNetReward });

        };
      };
    };

    // Process "Ghost Users": Accounts that sold their tokens (balance=0) but still have pending rewards
    for ((account, pendingAmount) in pending_rewards.entries()) {
      let balance = switch (balances.get(account)) { case (?b) b; case (null) 0 };

      if (balance == 0 and should_track_account(account) and pendingAmount > feePerTransfer + min_reward_threshold) {
        let userNetReward = pendingAmount - feePerTransfer;
        accountsWithRewards.add({ account = account; balance = 0; reward = userNetReward });

      };
    };

    if (accountsWithRewards.size() == 0) {
      return {
        totalAccounts = 0;
        successful = 0;
        failed = 0;
        availableICP = availableICP;
        totalUserBalances = totalUserBalances;
        distributedICP = 0;
        feePerTransfer = feePerTransfer;
        results = [];
        distributionRound = distribution_round;
      };
    };

    // Process transfers in chunks
    let transferResults = Buffer.Buffer<TransferResult>(0);
    var successful : Nat = 0;
    var failed : Nat = 0;
    var distributedICP : Nat = 0;
    var currentBalance = availableICP;
    
    // Track recipients and their actual rewards for snapshot
    let recipientRewards = Buffer.Buffer<(Account, Nat)>(accountsWithRewards.size());
    // Keep confirmed transfers in the durable journal until all round totals
    // are written. An upgrade between ledger replies can then settle them.
    let confirmedTransfers = Buffer.Buffer<UnknownTransfer>(accountsWithRewards.size());
    
    let totalAccounts = accountsWithRewards.size();
    var offset : Nat = 0;
    
    // ============================================================================
    // PARALLEL BATCH PROCESSING
    // ============================================================================
    // Process transfers in batches with parallel execution for maximum speed.
    // 
    // How it works:
    // 1. Divide users into batches of size `parallel_transfer_limit` (default: 50)
    // 2. For each batch:
    //    a. Fire ALL transfer calls simultaneously (don't await yet)
    //    b. Store the promises for later processing
    //    c. After all calls are fired, await them together
    // 3. Process results and update counters
    // 
    // Why this is fast:
    // - IC allows ~50 parallel inter-canister calls per source
    // - All transfers execute concurrently on the ICP ledger
    // - Network latency is paid once per batch, not per transfer
    // 
    // Example: 9 users in 1 batch
    // - Sequential: transfer1 → wait → transfer2 → wait ... (3.71s total)
    // - Parallel: fire all 9 → wait once → process results (0.49s total)
    // ============================================================================
    

    // A fresh install has no historical rewards to migrate. Mark its first
    // round complete without changing the status of upgraded installations.
    if (distribution_round == 0 and not reward_totals_initialized) {
      reward_totals_initialized := true;
      reward_totals_complete := true;
    };

    // Increment early(BEFORE the batch loop, NOT after) to ensure batch logs and snapshots share the exact same round number
    distribution_round += 1;
    let round = distribution_round;
    var sendFailed = false;
    var unknownCount : Nat = 0;

    // One timestamp for every transfer in this round, so a retry is deduplicated by the ledger
    let roundCreatedAt : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
    var batchNumber : Nat = 0; 
    label BatchLoop while (offset < totalAccounts) {
      batchNumber += 1;
      let batchStartTime = Time.now();
      
      // OPTIMIZATION: Use cached balance instead of checking each batch
      // We track balance locally after each transfer
      if (currentBalance < feePerTransfer) {
        // Abort early: Insufficient funds. Queue remaining users as pending debts
        var j = offset;
        while (j < totalAccounts) {
          let remainingItem = accountsWithRewards.get(j);
          set_pending_reward(remainingItem.account, remainingItem.reward + feePerTransfer);
          j += 1;
        };

        log_event(
          #DistributionFailed({ error = "Insufficient balance to continue" }),
          ?("Batch " # Nat.toText(batchNumber) # ": Remaining balance too low"),
          null
        );
        break BatchLoop;
      };
      
      // Calculate batch end (use parallel_transfer_limit for batch size)
      let batchEnd = if (totalAccounts < offset + parallel_transfer_limit) {
        totalAccounts;
      } else {
        offset + parallel_transfer_limit;
      };
      
      // Track failed transfers specifically for this batch to log them accurately
      var batchFailed : Nat = 0;
      let batchSize = batchEnd - offset;
      
      // === PARALLEL EXECUTION: Fire all transfers in batch without awaiting ===
      // Key insight: Motoko async is non-blocking - we can fire multiple calls
      // and collect the promises, then await them all together.
      // Store promises with their metadata for later processing
      let batchPromises = Buffer.Buffer<{
        promise: async TransferResult;
        item: { account: Account; balance: Nat; reward: Nat };
        actualReward: Nat;
        transfer: UnknownTransfer;
      }>(batchSize);
      
      var i = offset;
      while (i < batchEnd) {
        let item = accountsWithRewards.get(i);
        
        // item.reward is already the user's net reward (after fee deduction)
        // Total needed = item.reward + feePerTransfer
        let totalNeeded = item.reward + feePerTransfer;
        
        // Calculate actual transfer amount based on current cached balance
        let actualReward = if (currentBalance >= totalNeeded) {
          item.reward; // User's net reward (fee already deducted in calculation)
        } else if (currentBalance > feePerTransfer) {
          // Reduce reward to fit available balance, but ensure fee is covered
          let availableForReward = currentBalance - feePerTransfer;
          availableForReward;
        } else {
          // Not enough for fee, skip
          0;
        };

        if (actualReward > 0 and not sendFailed) {
          let transfer : UnknownTransfer = {
            account = item.account;
            amount = actualReward;
            fee = feePerTransfer;
            memo = Memos.reward(round);
            created_at_time = roundCreatedAt;
            round = round;
          };
          // Persist the exact transfer before the asynchronous call. Keep
          // only the unpaid shortfall in pending_rewards while it is in flight.
          unknown_transfers := Array.append<UnknownTransfer>(unknown_transfers, [transfer]);
          if (actualReward < item.reward) {
            set_pending_reward(item.account, item.reward - actualReward);
          } else {
            clear_pending_reward(item.account);
          };

          let sent = try {
            ?icpLedger.icrc1_transfer({
              from_subaccount = null;
              to = transfer.account;
              amount = transfer.amount;
              fee = ?transfer.fee;
              memo = transfer.memo;
              created_at_time = ?transfer.created_at_time;
            })
          } catch (_) { null };   // call never left the canister: definitely not paid

          switch (sent) {
            case (?promise) {
              batchPromises.add({ promise = promise; item = item; actualReward = actualReward; transfer = transfer });
              currentBalance -= actualReward + feePerTransfer;
            };
            case (null) {
              remove_unknown_transfer(transfer);
              set_pending_reward(item.account, item.reward + feePerTransfer);
              sendFailed := true;
              failed += 1;
              batchFailed += 1;
            };
          };
        } else {
          // Transfer skipped due to insufficient balance. Save total amount (reward + fee) as pending debt.
          failed += 1;
          batchFailed += 1;
          set_pending_reward(item.account, item.reward + feePerTransfer);
        };
        
        i += 1;
      };
      
      // === AWAIT all promises in this batch ===
      // Now that all transfers are fired concurrently, we await their results.
      // The IC processes them in parallel on the ICP ledger, so this is much
      // faster than waiting after each individual transfer.
      var batchSuccessful : Nat = 0;
      
      for (promiseInfo in batchPromises.vals()) {
        // This await happens after all transfers are already in flight
        var firstAttemptUnknown = false;
        let transferResult : ?TransferResult = try {
          ?(await promiseInfo.promise)
        } catch (_) {
          // Unknown outcome: retry with identical arguments; the ledger
          // answers #Duplicate if the first attempt already went through
          firstAttemptUnknown := true;
          try {
            ?(await icpLedger.icrc1_transfer({
              from_subaccount = null;
              to = promiseInfo.transfer.account;
              amount = promiseInfo.transfer.amount;
              fee = ?promiseInfo.transfer.fee;
              memo = promiseInfo.transfer.memo;
              created_at_time = ?promiseInfo.transfer.created_at_time;
            }))
          } catch (_) {
            null // Still unknown: may or may not have been paid
          };
        };

        switch (transferResult) {
          case (null) {
            // The transfer stays in the durable journal for later settlement.
            unknownCount += 1;
          };
          case (?result) {
            switch (result) {
              case (#Ok(_)) {
                confirmedTransfers.add(promiseInfo.transfer);
                transferResults.add(result);
                successful += 1;
                batchSuccessful += 1;
                distributedICP += promiseInfo.actualReward + feePerTransfer;
                recipientRewards.add((promiseInfo.item.account, promiseInfo.actualReward));
              };
              case (#Err(#Duplicate(_))) {
                confirmedTransfers.add(promiseInfo.transfer);
                transferResults.add(result);
                successful += 1;
                batchSuccessful += 1;
                distributedICP += promiseInfo.actualReward + feePerTransfer;
                recipientRewards.add((promiseInfo.item.account, promiseInfo.actualReward));
              };
              case (#Err(#TooOld)) {
                transferResults.add(result);
                if (firstAttemptUnknown) {
                  // The original may have paid before deduplication expired.
                  remove_unknown_transfer(promiseInfo.transfer);
                  unresolved_transfers := Array.append<UnknownTransfer>(unresolved_transfers, [promiseInfo.transfer]);
                  unknownCount += 1;
                } else {
                  remove_unknown_transfer(promiseInfo.transfer);
                  set_pending_reward(promiseInfo.item.account, promiseInfo.item.reward + feePerTransfer);
                  failed += 1;
                  batchFailed += 1;
                  currentBalance += promiseInfo.actualReward + feePerTransfer;
                };
              };
              case (#Err(_)) {
                transferResults.add(result);
                if (firstAttemptUnknown) {
                  // A failed retry cannot establish whether the first call paid.
                  unknownCount += 1;
                } else {
                  remove_unknown_transfer(promiseInfo.transfer);
                  set_pending_reward(promiseInfo.item.account, promiseInfo.item.reward + feePerTransfer);
                  failed += 1;
                  batchFailed += 1;
                  currentBalance += promiseInfo.actualReward + feePerTransfer;
                };
              };
            };
          };
        };
      };

      offset := batchEnd;
    };

    if (unknownCount > 0) {
      log_event(
        #Info({ message = "Transfers with unknown outcome queued for settlement" }),
        ?("Round " # Nat.toText(round) # ": " # Nat.toText(unknownCount) # " unknown"),
        null,
      );
    };

    // Capture end timestamp
    let endTimestamp = Time.now();
    
    // Update distribution tracking
    last_distribution_timestamp := endTimestamp;

    // Single final log event for the entire distribution round
    if (successful == 0 and failed == 0 and unknownCount == 0) {
      log_event(
        #DistributionCompleted({
          round = round;
          totalAccounts = totalAccounts;
          successful = 0;
          failed = 0;
          distributedICP = 0;
          recipients = [];
        }),
        ?("Empty Batch: No users qualified for rewards (Zero/Dust balances)."),
        null
      );
    } else if (successful == 0 and failed > 0) {
      // Complete Failure (All attempted transfers failed)
      log_event(
        #DistributionFailed({ error = "All attempted transfers failed" }),
        ?("Total: " # Nat.toText(totalAccounts) # ", Failed: " # Nat.toText(failed)),
        null,
      );
    } else {
      // Partial or full success — one log with ALL recipients
      let statusNote = if (failed > 0) {
        "Partial: " # Nat.toText(failed) # " failed";
      } else {
        "All succeeded";
      };
      log_event(
        #DistributionCompleted({
          round = round;
          totalAccounts = totalAccounts;
          successful = successful;
          failed = failed;
          distributedICP = distributedICP;
          recipients = [];
        }),
        ?(statusNote # ". Available ICP: " # Nat.toText(availableICP) # ", Total users: " # Nat.toText(totalAccounts)),
        null,
      );
    };
    
    // Sort recipients by reward amount (descending) and get top 10
    let allRecipients = Buffer.toArray(recipientRewards);
    let sortedRecipients = Array.sort<(Account, Nat)>(
      allRecipients,
      func(a : (Account, Nat), b : (Account, Nat)) : { #less; #equal; #greater } {
        if (a.1 > b.1) { #less }
        else if (a.1 < b.1) { #greater }
        else { #equal }
      }
    );
    
    // Take top 10 (or all if less than 10)
    let topCount = if (sortedRecipients.size() > 10) { 10 } else { sortedRecipients.size() };
    let topRecipients = Array.tabulate<(Account, Nat)>(topCount, func(i) {
      sortedRecipients[i]
    });
    
    // Create distribution snapshot (team fees now handled during swap, not distribution)
    let snapshot : DistributionSnapshot = {
      round = round;
      startTimestamp = startTimestamp;
      endTimestamp = endTimestamp;
      totalAccounts = totalAccounts;
      successful = successful;
      failed = failed;
      availableICP = availableICP; // Available ICP for user distribution
      totalUserBalances = totalUserBalances;
      distributedICP = distributedICP;
      feePerTransfer = feePerTransfer;
      topRecipients = topRecipients;
    };
    
    // Update cumulative distribution totals
    total_user_rewards_distributed += distributedICP;
    total_net_rewards_distributed += distributedICP - (successful * feePerTransfer);

    // The leaderboard counts only ICP received by holders, excluding ledger
    // fees. recipientRewards includes successful and duplicate-confirmed pays.
    for ((account, netReward) in recipientRewards.vals()) {
      add_rewarded_wallet_total(account.owner, netReward, round);
    };

    // Add unique rewarded wallet principals to the Set
    for ((acc, _) in recipientRewards.vals()) {
      ignore Set.put(unique_rewarded_wallets, Set.phash, acc.owner);
    };

    // Append snapshot to history (keep last max_snapshots)
    let all = distribution_snapshots.size() + 1;
    let drop = if (all > max_snapshots) { all - max_snapshots } else { 0 };
    distribution_snapshots := Array.tabulate<DistributionSnapshot>(all - drop, func(i) {
      let j = i + drop;
      if (j < distribution_snapshots.size()) { distribution_snapshots[j] } else { snapshot }
    });

    // All confirmed transfers are reflected in the round totals and snapshot.
    // Keep the journal until this point so an upgrade between replies can
    // recover any payment whose aggregate update did not finish.
    for (transfer in confirmedTransfers.vals()) {
      remove_unknown_transfer(transfer);
    };

    {
      totalAccounts = totalAccounts; //'transferResults' ignores skipped users, 'totalAccounts' is the true total.
      successful = successful;
      failed = failed;
      availableICP = availableICP;
      totalUserBalances = totalUserBalances;
      distributedICP = distributedICP;
      feePerTransfer = feePerTransfer;
      results = Buffer.toArray(transferResults);
      distributionRound = round;
    };
  };
  
  // Query all distribution snapshots (most recent first)
  public query ({ caller }) func get_distribution_history(offset : ?Nat, limit : ?Nat) : async [DistributionSnapshot] {
    guard_query(caller);
    let n = distribution_snapshots.size();
    if (no_paging(offset, limit, false)) return newest_first_page(distribution_snapshots, 0, n);
    newest_first_page(distribution_snapshots, Option.get(offset, 0), page_count(limit, false, n));
  };
  
  // Get specific distribution snapshot by round
  public query ({ caller }) func get_distribution_snapshot(round : Nat) : async ?DistributionSnapshot {
    guard_query(caller);
    Array.find<DistributionSnapshot>(distribution_snapshots, func(s) { s.round == round });
  };
  
  // Get recent snapshots (last N)
  // limit  — max snapshots to return (0 = server default max)
  // offset — skip this many from the newest (omit for first page)
  public query ({ caller }) func get_recent_snapshots(
    limit  : Nat,   // max snapshots; 0 = server default
    offset : ?Nat,  // snapshots to skip from newest (omit for page 1)
  ) : async [DistributionSnapshot] {
    guard_query(caller);
    newest_first_page(distribution_snapshots, Option.get(offset, 0), clamp_page_limit(limit));
  };
  /// Distribution Statistics: total ICP distributed, USD value, total rounds, and unique wallets
  public query ({ caller }) func get_distribution_stats() : async {
    netDistributedICP : Nat;
    totalDistributedICP : Nat;
    uniqueWalletsRewarded : Nat;
    totalRoundsCompleted : Nat;
  } {
    guard_query(caller);
    {
      netDistributedICP = total_net_rewards_distributed;
      totalDistributedICP = total_user_rewards_distributed;
      uniqueWalletsRewarded = Set.size(unique_rewarded_wallets);
      totalRoundsCompleted = distribution_round;
    };
  };

  /// Top five wallets by cumulative net ICP rewards actually paid.
  /// Reads persisted records directly; historical reward migration must already
  /// be complete before deploying this version. No event-history audit is run.
  public query ({ caller }) func get_top_rewarded_wallets() : async {
    complete : Bool;
    wallets : [(Text, Nat)];
    latestRound : Nat;
    lastPaid : [(Text, Nat, Nat)]; // (wallet, round, amount) for each top wallet
  } {
    guard_query(caller);
    let complete = if (reward_totals_initialized) { reward_totals_complete } else { distribution_round == 0 };
    {
      complete = complete;
      wallets = if (complete) {
        Array.map<(Principal, Nat), (Text, Nat)>(top_rewarded_wallets, func(entry) {
          (Principal.toText(entry.0), entry.1);
        });
      } else { [] };
      latestRound = distribution_round;
      lastPaid = if (complete) {
        Array.map<(Principal, Nat), (Text, Nat, Nat)>(top_rewarded_wallets, func(entry) {
          switch (rewarded_wallet_totals.get(entry.0)) {
            case (?r) (Principal.toText(entry.0), r.lastRound, r.lastAmount);
            case (null) (Principal.toText(entry.0), 0, 0);
          };
        });
      } else { [] };
    };
  };

  /// Owner: transfers awaiting settlement, and ones that need a manual ledger check
  public query ({ caller }) func get_unknown_transfers() : async {
    pending : [UnknownTransfer];
    needs_manual_check : [UnknownTransfer];
  } {
    assert_owner(caller);
    { pending = unknown_transfers; needs_manual_check = unresolved_transfers };
  };

  /// Owner: record the verified ledger result of a payout past the ledger's
  /// 24 h deduplication window. Each transfer is resolved at most once.
  /// paid = true  → count the payment in wallet totals and net/gross metrics.
  /// paid = false → return the gross amount to pending_rewards for the next round.
  public shared ({ caller }) func admin_resolve_unresolved_transfer(
    account : Account, round : Nat, created_at_time : Nat64, paid : Bool
  ) : async Result.Result<Text, Text> {
    assert_owner(caller);
    if (distribution_in_progress) return #err("Distribution in progress");
    let matches = func (x : UnknownTransfer) : Bool {
      x.round == round and x.created_at_time == created_at_time and accountEq(x.account, account)
    };
    let t = switch (Array.find<UnknownTransfer>(unresolved_transfers, matches)) {
      case (?t) t;
      case (null) return #err("No matching unresolved transfer");
    };
    unresolved_transfers := Array.filter<UnknownTransfer>(unresolved_transfers, func (x) { not matches(x) });
    if (paid) {
      add_rewarded_wallet_total(t.account.owner, t.amount, t.round);
      ignore Set.put(unique_rewarded_wallets, Set.phash, t.account.owner);
      total_net_rewards_distributed += t.amount;
      total_user_rewards_distributed += t.amount + t.fee;
    } else {
      set_pending_reward(t.account, get_pending_reward(t.account) + t.amount + t.fee);
    };
    log_event(
      #Info({ message = "Unresolved transfer resolved manually: " # Principal.toText(t.account.owner) # " round " # Nat.toText(round) # " paid=" # debug_show(paid) }),
      ?(Nat.toText(t.amount) # " e8s"),
      ?caller
    );
    #ok(if (paid) "Recorded as paid" else "Returned to pending rewards");
  };

  /// Public: a wallet's lifetime rewards and what it received in the latest round.
  /// Amounts are net ICP in e8s. Totals are per principal (all subaccounts).
  public query ({ caller }) func get_wallet_rewards(wallet : Principal) : async {
    complete : Bool;     // true once historical migration is verified
    total : Nat;         // net ICP received across all rounds
    latestRound : Nat;
    thisRound : Nat;     // net ICP received in latestRound (0 if not paid in it)
    lastPaidRound : Nat; // most recent round this wallet was paid (0 if never)
    pending : Nat;       // owed and carried to the next round, default account
  } {
    guard_query(caller);
    let complete = if (reward_totals_initialized) { reward_totals_complete } else { distribution_round == 0 };
    let r : WalletRewardRecord = switch (rewarded_wallet_totals.get(wallet)) {
      case (?r) r;
      case (null) { { total = 0; lastRound = 0; lastAmount = 0 } };
    };
    {
      complete = complete;
      total = r.total;
      latestRound = distribution_round;
      thisRound = if (r.lastRound == distribution_round) { r.lastAmount } else { 0 };
      lastPaidRound = r.lastRound;
      pending = get_pending_reward({ owner = wallet; subaccount = null });
    };
  };

  // Get distribution timer information for countdown
  public query ({ caller }) func get_distribution_timer_info() : async {
    nextDistributionTime : Int;
    secondsRemaining : Nat;
    distributionIntervalMinutes : Nat;
    isTimerRunning : Bool;
    lastDistributionTime : Int;
  } {
    guard_query(caller);
    let now = Time.now();
    let intervalNanos = Int.abs(distribution_interval_minutes * 60 * 1_000_000_000);
    
    // Optimization: Calculate next distribution time using O(1) division to prevent CPU instruction limit traps (DoS)
    // that sequentially occur in while-loops if the canister was stopped/paused for long periods
    let anchorTime = if (last_distribution_timestamp > 0) {
      last_distribution_timestamp;
    } else if (distribution_timer_started_timestamp > 0) {
      distribution_timer_started_timestamp;
    } else {
      now;
    };

    let nextDistTime = if (anchorTime > 0 and intervalNanos > 0) {
      let elapsedNat = Int.abs(now - anchorTime);
      let missedIntervals = elapsedNat / intervalNanos;
      anchorTime + ((missedIntervals + 1) * intervalNanos);
    } else {
      now // If never started, next is now
    };
    
    // Calculate seconds remaining (always positive or 0)
    let nanosRemaining = if (nextDistTime > now) {
      Int.abs(nextDistTime - now)
    } else {
      0
    };
    let secondsRemaining = nanosRemaining / 1_000_000_000;
    
    {
      nextDistributionTime = nextDistTime;
      secondsRemaining = secondsRemaining;
      distributionIntervalMinutes = distribution_interval_minutes;
      isTimerRunning = distribution_timer_running;
      lastDistributionTime = last_distribution_timestamp;
    };
  };
  
  /// Check whether a reward distribution round is actively in progress
  public query ({ caller }) func is_distribution_in_progress() : async Bool {
    guard_query(caller);
    distribution_in_progress;
  };

  // Get team fee configuration.
  // Note: teamFeeAccountPrincipal duplicates the owner field of teamFeeAccount as Text so
  // the Candid UI JSON tab can render the response (Principal is not JSON-serialisable).
  public query ({ caller }) func get_team_fee_config() : async {
    teamFeeAccount : ?Account;
    teamFeeAccountPrincipal : ?Text; // owner principal as text — for JSON tab readability
    teamFeePercentage : Nat;
    teamFeePercentageDecimal : Text; // Human-readable (e.g., "0.5%")
    totalFeesCollected : Nat;
    isEnabled : Bool;
  } {
    guard_query(caller);
    // Note on formatting: We divide by 100 so that 100 is treated as 1%.
    // Instead of using multiple 'if' statements for small numbers,
    // we rely on simple integer division. Motoko naturally handles
    // things like 15 / 100 by safely returning 0, which perfectly
    // formats as "0.15%" without any extra logic.
    // Quick examples:
    // - 150 -> whole = 1, remainder = 50 -> "1.50%"
    // - 15  -> whole = 0, remainder = 15 -> "0.15%" (No extra 'if' needed)
    // - 5   -> whole = 0, remainder = 5  -> "0.05%"
    // - 0   -> whole = 0, remainder = 0  -> "0%"
    let whole = team_fee_percentage / 100;
    let remainder = team_fee_percentage % 100;
    let percentageDecimal = if (remainder == 0) {
      Nat.toText(whole) # "%"
    } else if (remainder < 10) {
      Nat.toText(whole) # ".0" # Nat.toText(remainder) # "%"
    } else {
      Nat.toText(whole) # "." # Nat.toText(remainder) # "%"
    };

    let accountPrincipalText : ?Text = switch (team_fee_account) {
      case (?acc) ?Principal.toText(acc.owner);
      case (null) null;
    };

    {
      teamFeeAccount = team_fee_account;
      teamFeeAccountPrincipal = accountPrincipalText;
      teamFeePercentage = team_fee_percentage;
      teamFeePercentageDecimal = percentageDecimal;
      totalFeesCollected = total_team_fees_collected;
      isEnabled = team_fee_account != null and team_fee_percentage > 0;
    };
  };
  
  // Get team fee record history
  public query ({ caller }) func get_team_fee_records(offset : ?Nat, limit : ?Nat) : async [TeamFeeRecord] {
    guard_query(caller);
    if (no_paging(offset, limit, false)) return team_fee_records;
    in_order_page(team_fee_records, Option.get(offset, 0), page_count(limit, false, team_fee_records.size()));
  };
  
  // Get team fee record for specific round
  public query ({ caller }) func get_team_fee_record(round : Nat) : async ?TeamFeeRecord {
    guard_query(caller);
    Array.find<TeamFeeRecord>(team_fee_records, func(tfr) { tfr.round == round })
  };

  // Get comprehensive team fee statistics including pending and distributed
  public query ({ caller }) func get_team_fee_stats() : async {
    pendingAmount : Nat;
    totalDistributed : Nat;
    totalCollectedGross : Nat;
    canSendNow : Bool;
  } {
    guard_query(caller);
    {
      pendingAmount = pending_team_fee_balance;
      totalDistributed = total_team_fees_distributed;
      totalCollectedGross = total_team_fees_collected;
      canSendNow = pending_team_fee_balance > icp_token_fee + min_reward_threshold;
    };
  };

  /// Owner: inspect the original attempt, including expired transfers that
  /// require checking the ledger before any new payment can be made.
  public query ({ caller }) func get_pending_team_transfer() : async ?TeamFeeTransfer {
    assert_owner(caller);
    pending_team_transfer;
  };

  // Both automatic payments and manual flushes use this journal and lock.
  // The journaled gross amount stays in pending_team_fee_balance while unknown.
  private func send_pending_team_fee(memo : ?Blob, round : Nat, availableICPBeforeFee : Nat) : async* Result.Result<Nat, Text> {
    if (team_transfer_in_progress) {
      return #err("Team fee transfer already in progress");
    };
    team_transfer_in_progress := true;
    try {
      let isRetry = pending_team_transfer != null;
      let transfer = switch (pending_team_transfer) {
        case (?saved) saved;
        case (null) {
          let account = switch (team_fee_account) {
            case (?configured) configured;
            case (null) return #err("Team fee account not configured");
          };
          let ledger = switch (icp_canister_id) {
            case (?configured) configured;
            case (null) return #err("ICP canister not set");
          };
          if (pending_team_fee_balance <= icp_token_fee) {
            return #err("Pending balance too small to cover transfer fee");
          };
          let now = Nat64.fromNat(Int.abs(Time.now()));
          // Two new payments must not collide even when IC time is unchanged.
          let created_at_time = if (now > last_team_transfer_timestamp) { now } else { last_team_transfer_timestamp + 1 };
          last_team_transfer_timestamp := created_at_time;
          let fresh : TeamFeeTransfer = {
            ledger = ledger;
            account = account;
            amount = pending_team_fee_balance - icp_token_fee;
            fee = icp_token_fee;
            memo = memo;
            created_at_time = created_at_time;
            round = round;
            feePercentage = team_fee_percentage;
            availableICPBeforeFee = availableICPBeforeFee;
            needs_manual_check = false;
          };
          pending_team_transfer := ?fresh;
          fresh;
        };
      };
      if (transfer.needs_manual_check) {
        return #err("Team fee transfer requires manual ledger review; original payment remains reserved");
      };

      let ledger : ICPLedger = actor (Principal.toText(transfer.ledger));
      let result : ?TransferResult = try {
        ?(await ledger.icrc1_transfer({
          from_subaccount = null;
          to = transfer.account;
          amount = transfer.amount;
          fee = ?transfer.fee;
          memo = transfer.memo;
          created_at_time = ?transfer.created_at_time;
        }))
      } catch (_) { null };

      switch (result) {
        case (null) {
          #err("Team fee transfer outcome unknown; original arguments saved for retry");
        };
        case (?#Ok(_) or ?#Err(#Duplicate(_))) {
          let gross = transfer.amount + transfer.fee;
          // Other swaps can accrue fees during the await. Only remove this
          // confirmed payment; never clear the whole pending balance.
          pending_team_fee_balance -= gross;
          total_team_fees_collected += gross;
          total_team_fees_distributed += transfer.amount;
          pending_team_transfer := null;

          let record : TeamFeeRecord = {
            round = transfer.round;
            timestamp = Time.now();
            teamFeeAmount = gross;
            teamFeeRecipient = ?transfer.account;
            teamFeePercentage = transfer.feePercentage;
            availableICPBeforeFee = transfer.availableICPBeforeFee;
            success = true;
            skipped = 0;
            pendingTotal = pending_team_fee_balance;
          };
          let records = Array.append<TeamFeeRecord>(team_fee_records, [record]);
          let count = Nat.min(records.size(), max_team_fee_records);
          team_fee_records := Array.tabulate<TeamFeeRecord>(count, func(i) {
            records[records.size() - count + i];
          });
          log_event(
            #Info({ message = "Team fee transfer confirmed" }),
            ?("Round " # Nat.toText(transfer.round) # ": " # Nat.toText(transfer.amount)
              # " e8s net to " # Principal.toText(transfer.account.owner)
              # ", fee " # Nat.toText(transfer.fee)
              # ", pending gross " # Nat.toText(pending_team_fee_balance)),
            null,
          );
          #ok(gross);
        };
        case (?#Err(err)) {
          if (not isRetry) {
            // A definite rejection of the first send leaves unpaid debt, but
            // there is no older unknown result to reconcile.
            pending_team_transfer := null;
          } else {
            switch (err) {
              case (#TooOld) {
                pending_team_transfer := ?{ transfer with needs_manual_check = true };
              };
              case (_) {};
            };
          };
          #err("Team fee transfer: " # transfer_error_to_text(err));
        };
      };
    } finally {
      team_transfer_in_progress := false;
    };
  };

  // Settle any existing attempt first; a later call can send newer accruals.
  public shared ({ caller }) func admin_flush_pending_team_fee() : async Result.Result<Text, Text> {
    assert_owner(caller);
    switch (await* send_pending_team_fee(Memos.teamFlush(distribution_round), distribution_round, pending_team_fee_balance)) {
      case (#ok(gross)) {
        #ok("Confirmed team fee payment of " # Nat.toText(gross) # " e8s including transfer fee");
      };
      case (#err(message)) { #err(message) };
    };
  };

  /// Owner: record the verified ledger result of a team fee payment that
  /// needs a manual check (expired deduplication window). Each transfer is
  /// resolved at most once.
  /// paid = true  → debit the confirmed gross amount from pending_team_fee_balance.
  /// paid = false → leave the balance pending so the next flush re-sends it.
  public shared ({ caller }) func admin_resolve_team_transfer(paid : Bool) : async Result.Result<Text, Text> {
    assert_owner(caller);
    if (team_transfer_in_progress) return #err("Team fee transfer in progress");
    let t = switch (pending_team_transfer) {
      case (?t) { if (not t.needs_manual_check) return #err("Transfer does not need manual review"); t };
      case (null) return #err("No pending team transfer");
    };
    if (paid) {
      let gross = t.amount + t.fee;
      pending_team_fee_balance -= gross;
      total_team_fees_collected += gross;
      total_team_fees_distributed += t.amount;
      // Record the confirmed payment so it appears in get_recent_team_fee_records
      let record : TeamFeeRecord = {
        round = t.round;
        timestamp = Time.now();
        teamFeeAmount = gross;
        teamFeeRecipient = ?t.account;
        teamFeePercentage = t.feePercentage;
        availableICPBeforeFee = t.availableICPBeforeFee;
        success = true;
        skipped = 0;
        pendingTotal = pending_team_fee_balance;
      };
      let records = Array.append<TeamFeeRecord>(team_fee_records, [record]);
      let count = Nat.min(records.size(), max_team_fee_records);
      team_fee_records := Array.tabulate<TeamFeeRecord>(count, func(i) {
        records[records.size() - count + i];
      });
    };
    // If unpaid, the gross amount stays in pending_team_fee_balance and the next flush sends it.
    pending_team_transfer := null;
    log_event(
      #Info({ message = "Team fee transfer resolved manually: round " # Nat.toText(t.round) # " paid=" # debug_show(paid) }),
      ?(Nat.toText(t.amount + t.fee) # " e8s"),
      ?caller
    );
    #ok(if (paid) "Recorded as paid" else "Released for re-send");
  };

  // === Token Cycle Auto Top-up Query Functions ===
  /// Get token cycle auto top-up status and statistics
  public query ({ caller }) func get_token_cycle_status() : async {
    timer_running : Bool;
    auto_topup_enabled : Bool;
    token_canister_id : ?Principal;
    min_threshold : Nat;
    topup_amount : Nat;
    total_cycles_sent : Nat;
    topup_count : Nat;
    last_topup : Int;
    last_check : Int;
    failures : Nat;
    last_result : Text;
    consecutive_failures : Nat;
    last_token_balance : Nat;
  } {
    guard_query(caller);
    {
      timer_running = token_cycle_timer_running;
      auto_topup_enabled = token_auto_topup_enabled;
      token_canister_id = token_canister_id;
      min_threshold = token_min_cycles_threshold;
      topup_amount = token_topup_cycles_amount;
      total_cycles_sent = total_token_cycles_sent;
      topup_count = token_topup_count;
      last_topup = last_token_topup_timestamp;
      last_check = last_token_cycle_check;
      failures = token_topup_failures;
      last_result = token_last_result;
      consecutive_failures = token_consecutive_failures;
      last_token_balance = last_token_balance_seen;
    }
  };
  
  // Get recent team fee records, newest first.
  // limit  — max number of records to return (0 = server default max)
  // offset — skip this many records from the newest end (for pagination; omit for first page)
  public query ({ caller }) func get_recent_team_fee_records(
    limit  : Nat,     // max records to return; 0 = server default
    offset : ?Nat,    // records to skip from the newest (omit for page 1)
  ) : async [TeamFeeRecord] {
    guard_query(caller);
    let n = team_fee_records.size();
    let skip = Option.get(offset, 0);
    if (skip >= n) return [];
    let end = n - skip;
    let count = Nat.min(clamp_page_limit(limit), end);
    Array.subArray<TeamFeeRecord>(team_fee_records, end - count, count);
  };
  
  // === Event Log Query Functions ===

  private func clamp_page_limit(limit : Nat) : Nat {
    if (limit == 0 or limit > max_query_page_size) max_query_page_size else limit;
  };

  // Optional paging shared by the list queries. With no options a method behaves as it always
  // did. offset skips entries, limit sets the page size (0 or missing = max_query_page_size).
  // get_events and get_events_by_type also take `all` (#Yes = everything from offset on). The
  // options only cut a page out of the same list, in the same order, that the method returns
  // without them. A reply is capped by the IC at about 2 MiB; `all` fails with an error past
  // that, and paging still works.
  private func no_paging(offset : ?Nat, limit : ?Nat, all : Bool) : Bool {
    offset == null and limit == null and not all;
  };

  private func page_count(limit : ?Nat, all : Bool, available : Nat) : Nat {
    if (all) available else clamp_page_limit(Option.get(limit, 0));
  };

  // Page read from the end of `items` (newest first): offset 0 is the last element.
  private func newest_first_page<T>(items : [T], offset : Nat, count : Nat) : [T] {
    let n = items.size();
    if (offset >= n) return [];
    let take = Nat.min(count, n - offset);
    Array.tabulate<T>(take, func(j) { items[n - 1 - offset - j] });
  };

  // Page in stored order: offset 0 is the first element.
  private func in_order_page<T>(items : [T], offset : Nat, count : Nat) : [T] {
    let n = items.size();
    if (offset >= n) return [];
    Array.subArray<T>(items, offset, Nat.min(count, n - offset));
  };

  // Events come back most-recent-first, so capping keeps the newest matches.
  private func cap_events(events : [Event]) : [Event] {
    if (events.size() > max_query_page_size) Array.subArray(events, 0, max_query_page_size) else events;
  };

  // Most recent first. Without options: the newest max_query_page_size events.
  public query ({ caller }) func get_events(offset : ?Nat, limit : ?Nat, all : { #No; #Yes }) : async [Event] {
    guard_query(caller);
    newest_first_page(event_log, Option.get(offset, 0), page_count(limit, all == #Yes, event_log.size()));
  };

  // Paginated, most-recent-first. offset 0 is the newest event. total is the log size.
  // offset — 0-based position from the newest event
  // limit  — page size (0 = server default max)
  public query ({ caller }) func get_events_page(
    offset : Nat,  // position from newest (0 = start from the latest)
    limit  : Nat,  // page size; 0 = server default
  ) : async { events : [Event]; total : Nat } {
    guard_query(caller);
    let n = event_log.size();
    let pageLimit = clamp_page_limit(limit);
    if (offset >= n) return { events = []; total = n };
    let end = Nat.min(n, offset + pageLimit);
    let out = Buffer.Buffer<Event>(end - offset);
    var j : Nat = offset;
    while (j < end) {
      out.add(event_log[n - 1 - j]);
      j += 1;
    };
    { events = Buffer.toArray(out); total = n };
  };

  // limit  — max events to return (0 = server default max)
  // offset — skip this many from newest end (omit for first page)
  public query ({ caller }) func get_recent_events(
    limit  : Nat,   // max events; 0 = server default
    offset : ?Nat,  // events to skip from newest (omit for page 1)
  ) : async [Event] {
    guard_query(caller);
    newest_first_page(event_log, Option.get(offset, 0), clamp_page_limit(limit));
  };

  public query ({ caller }) func get_event(id : Nat) : async ?Event {
    guard_query(caller);
    LoggingHelpers.get_event(event_log, id);
  };

  // Without options: the newest max_query_page_size matches (unchanged behavior).
  // offset / limit page through all matches, most recent first.
  public query ({ caller }) func get_events_range(startTime : Int, endTime : Int, offset : ?Nat, limit : ?Nat) : async [Event] {
    guard_query(caller);
    if (no_paging(offset, limit, false)) return cap_events(LoggingHelpers.get_events_range(event_log, startTime, endTime));
    let inRange = func(e : Event) : Bool { e.timestamp >= startTime and e.timestamp <= endTime };
    LoggingHelpers.page_matching(event_log, inRange, Option.get(offset, 0), page_count(limit, false, event_log.size())).events;
  };

  public query ({ caller }) func get_events_count() : async Nat {
    guard_query(caller);
    LoggingHelpers.get_events_count(event_log);
  };

  // offset / limit page through all matches; all = #Yes returns every match from offset on.
  public query ({ caller }) func get_events_by_type(filter : Types.EventTypeFilter, offset : ?Nat, limit : ?Nat, all : { #No; #Yes }) : async [Event] {
    guard_query(caller);
    let everything = all == #Yes;
    if (no_paging(offset, limit, everything)) return cap_events(LoggingHelpers.get_events_by_type(event_log, filter));
    let ofType = func(e : Event) : Bool { LoggingHelpers.matches_type(e, filter) };
    LoggingHelpers.page_matching(event_log, ofType, Option.get(offset, 0), page_count(limit, everything, event_log.size())).events;
  };

  // Admin: Set debug mode
  public shared ({ caller }) func admin_set_debug_mode(enabled : Bool) : async () {
    assert_owner(caller);
    let oldMode = debug_mode;
    debug_mode := enabled;
    log_event(
      #ConfigChanged({
        setting = "debug_mode";
        oldValue = if (oldMode) "true" else "false";
        newValue = if (enabled) "true" else "false";
      }),
      null,
      ?caller
    );
  };
  
  // Admin: Set max events
  public shared ({ caller }) func admin_set_max_events(size : Nat) : async () {
    assert_owner(caller);
    let oldMax = max_events;
    max_events := size;
    log_event(
      #ConfigChanged({
        setting = "max_events";
        oldValue = Nat.toText(oldMax);
        newValue = Nat.toText(size);
      }),
      null,
      ?caller
    );
  };
  
  // Admin: Clear all events
  public shared ({ caller }) func admin_clear_events() : async () {
    assert_owner(caller);
    let count = event_log.size();
    event_log := [];
    log_event(#Info({ message = "Event log cleared" }), ?("Previous count: " # Nat.toText(count)), ?caller);
  };

  // === Upgrade hooks ===
  system func preupgrade() {
    // snapshot all balances
    let tmp = Buffer.Buffer<(Account, Nat)>(32);
    let tmpPending = Buffer.Buffer<(Account, Nat)>(32);
    
    for ((k, v) in balances.entries()) {
      if (should_cache_account(k)) {
        tmp.add((k, v));
      };
    };

    for ((k, v) in pending_rewards.entries()) {
      if (v > 0) { tmpPending.add((k, v)) };
    };

    balances_snapshot := Buffer.toArray(tmp);
    pending_rewards_snapshot := Buffer.toArray(tmpPending);

    let tmpRewardTotals = Buffer.Buffer<(Principal, WalletRewardRecord)>(rewarded_wallet_totals.size());
    for (entry in rewarded_wallet_totals.entries()) { tmpRewardTotals.add(entry) };

    rewarded_wallet_records_snapshot := Buffer.toArray(tmpRewardTotals);
    rewarded_wallet_totals_snapshot := []; // old format, migrated; keep empty
  };

  system func postupgrade() {
    if (pending_topup_blocks.size() == 0) {
      switch (pending_topup_block_index, pending_topup_target) {
        case (?idx, ?t) { pending_topup_blocks := [(idx, t)] };
        case (_, _) {};
      };
    };
    if (pending_rollbacks.size() == 0) {
      switch (pending_rollback_pool, pending_rollback_token, pending_rollback_amount) {
        case (?p, ?t, ?a) {
          let f = switch (pending_rollback_fee) { case (?fee) fee; case (null) icp_token_fee };
          pending_rollbacks := [(p, t, a, f)];
        };
        case (_, _, _) {};
      };
    };
    // Consume the legacy record once; the queues are authoritative from here on.
    pending_rollback_pool := null;
    pending_rollback_token := null;
    pending_rollback_amount := null;
    pending_rollback_fee := null;

    balances := HashMap.fromIter<Account, Nat>(
      Iter.fromArray(balances_snapshot),
      balances_snapshot.size(),
      accountEq,
      accountHash
    );

    // Initialize tracked account count cache (counts only user accounts, not canisters)
    update_tracked_account_count();

    // Preserve every owed amount when legacy null/zero aliases become one key.
    pending_rewards := HashMap.HashMap<Account, Nat>(
      pending_rewards_snapshot.size(),
      accountEq,
      accountHash
    );
    for ((account, amount) in pending_rewards_snapshot.vals()) {
      let canonical = AccountUtils.canonicalize(account);
      let previous = switch (pending_rewards.get(canonical)) {
        case (?owed) owed;
        case (null) 0;
      };
      pending_rewards.put(canonical, previous + amount);
    };

    // Backfill cumulative net distributed ICP from wallet totals on first upgrade
    if (total_net_rewards_distributed == 0 and total_user_rewards_distributed > 0) {
      for ((_, r) in rewarded_wallet_totals.entries()) {
        total_net_rewards_distributed += r.total;
      };
    };

    // Removed purge_untracked_balances() from here
    // Purging immediately after upgrade is dangerous — a bug in should_track_account
    // would wipe all user balances instantly with no rollback mechanism
    // Purge now runs safely inside balance_sync_timer_callback after each sync
    
    // Restart balance sync timer if it was running before upgrade
    if (balance_sync_timer_running) {
      if (token_canister != null) {
        let intervalSeconds = balance_sync_interval_minutes * 60;
        balance_sync_timer_id := ?Timer.recurringTimer<system>(#seconds(intervalSeconds), func() : async () {
          await balance_sync_timer_callback();
        });
      } else {
        balance_sync_timer_running := false;
      };
    };
    
    // Restart distribution timer if it was running before upgrade
    if (distribution_timer_running) {
      if (icp_canister_id != null and token_canister != null) {
        let intervalSeconds = distribution_interval_minutes * 60;
        distribution_timer_id := ?Timer.recurringTimer<system>(#seconds(intervalSeconds), func() : async () {
          await distribution_timer_callback();
        });
      } else {
        distribution_timer_running := false;
      };
    };
    
    // Restart swap timer if it was running before upgrade
    if (swap_timer_running) {
      if ((pool_canister_id != null or dex_canister_id != null) and icp_canister_id != null and token_canister != null) {
        let intervalSeconds = swap_interval_minutes * 60;
        swap_timer_id := ?Timer.recurringTimer<system>(#seconds(intervalSeconds), func() : async () {
          await swap_icg_for_icp_internal();
        });
      } else {
        swap_timer_running := false;
      };
    };
    
    // Restart token cycle monitoring timer if it was running before upgrade
    if (token_cycle_timer_running) {
      if (token_canister_id != null and token_auto_topup_enabled) {
        token_cycle_timer_id := ?Timer.recurringTimer<system>(#seconds(60), func() : async () {
          await token_cycle_check_callback();
        });
      } else {
        token_cycle_timer_running := false;
      };
    };
  };

  /// Calculate estimated rewards based on trading volume (in USD) and user ICG holdings
  /// 
  /// This function simulates the reward distribution process for calculator purposes:
  /// 1. Takes 4% tax from the trading volume (in USD)
  /// 2. Converts that USD amount to ICP using current ICP price
  /// 3. Calculates user's proportional share based on their ICG holdings
  /// 
  /// @param volumeUSD - Trading volume in USD (e8s, 8 decimals representing cents)
  /// @param icpPriceUSD - Current ICP price in USD (e8s, 8 decimals)
  /// @param userBalanceICG - User's ICG token holdings (e8s, 8 decimals)
  /// @return Estimated reward calculation details
  public shared query ({ caller }) func calculate_estimated_rewards(
    volumeUSD : Nat,
    icpPriceUSD : Nat,
    userBalanceICG : Nat
  ) : async {
    taxCollectedUSD : Nat;
    totalICGSupply : Nat;
    userSharePercent : Nat;
    userDailyRewardICP : Nat;
  } {
    guard_query(caller);
    // Validate inputs
    if (volumeUSD == 0 or icpPriceUSD == 0) {
      return {
        taxCollectedUSD = 0;
        totalICGSupply = 0;
        userSharePercent = 0;
        userDailyRewardICP = 0;
      };
    };

    // Step 1: Calculate 4% tax from volume (in USD)
    let taxPercent = 4;
    let taxCollectedUSD = (volumeUSD * taxPercent) / 100;

    // Step 2: Convert tax USD to ICP amount
    // Formula: ICP amount = USD amount / ICP price
    // Both values are in e8s (8 decimals)
    let taxCollectedICP = (taxCollectedUSD * 100_000_000) / icpPriceUSD;

    // Step 3: Get total ICG held by all users
    let totalUserBalances = calculate_total_user_balances();

    // Step 4: Calculate user's proportional share and reward
    let userSharePercent = if (totalUserBalances > 0) {
      // Return percentage as integer (e.g., 5% = 500, representing 5.00%)
      // Multiply by 100 to get 2 decimal places of precision
      (userBalanceICG * 10000) / totalUserBalances
    } else {
      0
    };

    let userDailyRewardICP = if (totalUserBalances > 0) {
      (userBalanceICG * taxCollectedICP) / totalUserBalances
    } else {
      0
    };

    {
      taxCollectedUSD = taxCollectedUSD;
      totalICGSupply = totalUserBalances;
      userSharePercent = userSharePercent;
      userDailyRewardICP = userDailyRewardICP;
    };
  };

}






