import Principal "mo:base/Principal";
import ICRC4 "mo:icrc4-mo/ICRC4";
import ICPSwapPool "ICPSwapPool";

module Types {

  // ============================================================================
  // === Core Account & Transaction Types ===
  // ============================================================================
  
  // ICRC Account type
  public type Account = { owner : Principal; subaccount : ?Blob };
  
  // Transaction types from token's IDL
  public type Mint = { to : Account; amount : Nat; created_at_time : ?Nat64; memo : ?Blob };
  
  public type Transfer = {
    from : Account; 
    to : Account; 
    amount : Nat; 
    fee : ?Nat;
    spender : ?Account; 
    created_at_time : ?Nat64; 
    memo : ?Blob
  };
  
  public type Burn = { 
    from : Account; 
    amount : Nat; 
    created_at_time : ?Nat64; 
    memo : ?Blob; 
    spender : ?Account 
  };

  public type BurnArgs = {
    from_subaccount : ?Blob;
    amount : Nat;
    memo : ?Blob;
    created_at_time : ?Nat64;
  };
  
  public type Approve = {
    from : Account; 
    spender : Account; 
    amount : Nat; 
    fee : ?Nat;
    expected_allowance : ?Nat; 
    expires_at : ?Nat64; 
    created_at_time : ?Nat64; 
    memo : ?Blob
  };
  
  public type Transaction = {
    kind : Text;
    timestamp : Nat64;
    mint : ?Mint;
    transfer : ?Transfer;
    burn : ?Burn;
    approve : ?Approve;
  };
  
  public type GetTransactionsResponse = {
    first_index : Nat;
    log_length : Nat;
    transactions : [Transaction];
    archived_transactions : [
      { 
        start : Nat; 
        length : Nat; 
        callback : shared ([{ start : Nat; length : Nat }]) -> async {
          archived_blocks : [{ id : Nat; block : {}}]; 
          log_length : Nat
        } 
      }
    ];
  };

  // ============================================================================
  // === Actor Interface Types ===
  // ============================================================================
  
  // Token service interface (subset used)
  // Note: Using 'shared' instead of 'shared query' so we can call from update functions
  public type Token = actor {
    get_transactions : shared { start : Nat; length : Nat } -> async GetTransactionsResponse;
    icrc4_balance_of_batch : shared { accounts : [Account] } -> async [Nat];
    icrc1_balance_of : shared Account -> async Nat;  // Changed from shared query to shared
    icrc1_transfer : shared (args : {
      from_subaccount : ?Blob;
      to : Account;
      amount : Nat;
      fee : ?Nat;
      memo : ?Blob;
      created_at_time : ?Nat64;
    }) -> async TransferResult;
    icrc4_transfer_batch : shared ICRC4.TransferBatchArgs -> async ICRC4.TransferBatchResults;
    icrc1_fee : shared () -> async Nat;  // Changed from shared query to shared
    burn : shared BurnArgs -> async TransferResult;
    icrc2_approve : shared (args : {
      spender : Account;
      amount : Nat;
      expected_allowance : ?Nat;
      expires_at : ?Nat64;
      fee : ?Nat;
      memo : ?Blob;
      created_at_time : ?Nat64;
      from_subaccount : ?Blob;
    }) -> async {
      #Ok : Nat;
      #Err : {
        #BadFee : { expected_fee : Nat };
        #InsufficientFunds : { balance : Nat };
        #AllowanceChanged : { current_allowance : Nat };
        #Expired : { ledger_time : Nat64 };
        #TooOld;
        #CreatedInFuture : { ledger_time : Nat64 };
        #Duplicate : { duplicate_of : Nat };
        #TemporarilyUnavailable;
        #GenericError : { error_code : Nat; message : Text };
      };
    };
    // Note: icrc2_allowance is a query function, but we skip checking it to avoid inter-canister query call issues
    // We just approve directly - if approval fails, we'll catch the error
  };
  
  // ICP Ledger Interface
  // TransferResult from ICP Ledger uses variant { Ok : Nat; Err : TransferError }
  public type TransferError = {
    #BadFee : { expected_fee : Nat };
    #BadBurn : { min_burn_amount : Nat };
    #InsufficientFunds : { balance : Nat };
    #Duplicate : { duplicate_of : Nat };
    #TemporarilyUnavailable;
    #GenericError : { error_code : Nat; message : Text };
    #TooOld;
    #CreatedInFuture : { ledger_time : Nat64 };
  };
  
  public type TransferResult = {
    #Ok : Nat;
    #Err : TransferError;
  };
  
  public type ICPLedger = actor {
    // ICRC-1 functions
    icrc1_balance_of : shared query Account -> async Nat;
    icrc1_fee : shared query () -> async Nat;
    icrc1_transfer : shared (args : {
      from_subaccount : ?Blob;
      to : Account;
      amount : Nat;
      fee : ?Nat;
      memo : ?Blob;
      created_at_time : ?Nat64;
    }) -> async TransferResult;
    
    // Legacy ICP Ledger functions (required for CMC top-ups)
    transfer : shared (args : {
      to : Blob;  // AccountIdentifier as Blob (32 bytes)
      fee : { e8s : Nat64 };
      memo : Nat64;
      from_subaccount : ?Blob;
      amount : { e8s : Nat64 };
      created_at_time : ?{ timestamp_nanos : Nat64 };
    }) -> async {
      #Ok : Nat64;  // Block index
      #Err : {
        #TxTooOld : { allowed_window_nanos : Nat64 };
        #BadFee : { expected_fee : { e8s : Nat64 } };
        #TxDuplicate : { duplicate_of : Nat64 };
        #TxCreatedInFuture;
        #InsufficientFunds : { balance : { e8s : Nat64 } };
      };
    };
    
    account_identifier : shared query (args : {
      owner : Principal;
      subaccount : ?Blob;
    }) -> async Blob;
    
    // ICRC-2 functions
    icrc2_approve : shared (args : {
      spender : Account;
      amount : Nat;
      expected_allowance : ?Nat;
      expires_at : ?Nat64;
      fee : ?Nat;
      memo : ?Blob;
      created_at_time : ?Nat64;
      from_subaccount : ?Blob;
    }) -> async {
      #Ok : Nat;
      #Err : {
        #BadFee : { expected_fee : Nat };
        #InsufficientFunds : { balance : Nat };
        #AllowanceChanged : { current_allowance : Nat };
        #Expired : { ledger_time : Nat64 };
        #TooOld;
        #CreatedInFuture : { ledger_time : Nat64 };
        #Duplicate : { duplicate_of : Nat };
        #TemporarilyUnavailable;
        #GenericError : { error_code : Nat; message : Text };
      };
    };
    icrc2_allowance : shared query (args : {
      account : Account;
      spender : Account;
    }) -> async { allowance : Nat; expires_at : ?Nat64 };
  };

  // ============================================================================
  // === Swap Types ===
  // ============================================================================
  
  // Swap direction type (public for external use)
  public type SwapDirection = { #ICGToICP; #ICPToICG };
  
  // Manual swap result type - using direct variant for Candid compatibility (matches ICPSwap pattern)
  public type ManualSwapOk = {
    icgAmount : Nat;
    icpReceived : Nat;
    transactionId : Nat;
  };
  
  public type ManualSwapResult = {
    #ok : ManualSwapOk;
    #err : Text;
  };
  
  // Re-export ICPSwap types for convenience
  public type SwapPool = ICPSwapPool.SwapPool;
  public type DepositAndSwapArgs = ICPSwapPool.DepositAndSwapArgs;
  public type SwapArgs = ICPSwapPool.SwapArgs;
  public type DepositArgs = ICPSwapPool.DepositArgs;
  public type SwapPoolResult = ICPSwapPool.Result;
  public type SwapPoolError = ICPSwapPool.Error;
  
  // Keep Dex alias for backward compatibility
  public type Dex = SwapPool;

  // ============================================================================
  // === Distribution & Event Types ===
  // ============================================================================
  
  // Distribution Snapshot (comprehensive history)
  public type DistributionSnapshot = {
    round : Nat;                    // Distribution round number
    startTimestamp : Int;           // When distribution started
    endTimestamp : Int;             // When distribution completed
    totalAccounts : Nat;            // Total accounts eligible
    successful : Nat;              // Successful transfers
    failed : Nat;                  // Failed transfers
    availableICP : Nat;            // ICP available at start
    totalUserBalances : Nat;       // Total ICG token balances
    distributedICP : Nat;          // Total ICP distributed (including fees)
    feePerTransfer : Nat;          // Fee charged per transfer
    topRecipients : [(Account, Nat)]; // Top 20 addresses and their rewards
  };
  
  // Distribution transfer whose outcome is unknown (call threw twice).
  // Retried later with identical args so the ledger dedupes it.
  public type UnknownTransfer = {
    account : Account;
    amount : Nat;          // net reward sent, excluding fee
    fee : Nat;
    memo : ?Blob;
    created_at_time : Nat64;
    round : Nat;
  };

  // Per-wallet reward stats: lifetime total and the most recent paid round
  public type WalletRewardRecord = { total : Nat; lastRound : Nat; lastAmount : Nat };

  // Team Fee Record - Separate type to avoid breaking stable memory compatibility
  public type TeamFeeRecord = {
    round : Nat;                    // Corresponding distribution round
    timestamp : Int;                // When fee was collected
    teamFeeAmount : Nat;            // ICP sent to team (gross, incl fee)
    teamFeeRecipient : ?Account;    // Team address (snapshot)
    teamFeePercentage : Nat;        // Percentage used (basis points)
    availableICPBeforeFee : Nat;    // Total ICP before fee deduction
    success : Bool;                 // Whether fee transfer succeeded
    skipped : Nat;            // Amount deferred this round (below transfer threshold)
    pendingTotal : Nat;       // Cumulative deferred balance carried forward
  };
  
  // Event Logging System
  public type EventType = {
    #DistributionStarted;
    #DistributionCompleted : { round : Nat; totalAccounts : Nat; successful : Nat; failed : Nat; distributedICP : Nat; recipients : [(Text, Nat)] };
    #DistributionFailed : { error : Text };

    // === Unknown Transfer Settled ===
    #UnknownTransferSettled : {
      originalRound : Nat;
      settledAtRound : Nat;
      wallet : Principal;
      amount : Nat;
    };

    #BalanceSyncCompleted : { accountsSynced : Nat; transactionsProcessed : Nat; lastIndex : ?Nat };
    #BalanceSyncFailed : { error : Text };
    #SwapExecuted : { icgAmount : Nat; icpReceived : Nat; burnNet : Nat; burnGross : Nat };
    #SwapFailed : { error : Text };
    #PoolWithdrawCompleted : { pool : Text; token : Text; amount : Nat; swapTxId : Nat };
    #PoolWithdrawFailed : { pool : Text; attempted : Nat; error : Text };
    #RollbackInitiated : { pool : Text; token : Text; amount : Nat; reason : Text };
    #RollbackCompleted : { pool : Text; recovered : Nat };
    #RollbackFailed : { pool : Text; amount : Nat };
    #CycleTopupCompleted : { icpSpent : Nat; cyclesReceived : Nat; target : Text; blockIndex : Nat };
    #CycleTopupFailed : { icpSpent : Nat; error : Text; blockIndex : ?Nat };
    #TeamFeeSkipped : { skipped : Nat; pendingBalance : Nat; round : Nat };
    #TimerStarted : { timer : Text };
    #TimerStopped : { timer : Text };
    #ConfigChanged : { setting : Text; oldValue : Text; newValue : Text };
    #Error : { message : Text };
    #Info : { message : Text };
  };

  // Used as a filter selector in get_events_by_type — renders as a dropdown on the ICP Dashboard
  public type EventTypeFilter = {
    #DistributionStarted;
    #DistributionCompleted;
    #DistributionFailed;
    #UnknownTransferSettled;
    #BalanceSyncCompleted;
    #BalanceSyncFailed;
    #SwapExecuted;
    #SwapFailed;
    #PoolWithdrawCompleted;
    #PoolWithdrawFailed;
    #RollbackInitiated;
    #RollbackCompleted;
    #RollbackFailed;
    #CycleTopupCompleted;
    #CycleTopupFailed;
    #TeamFeeSkipped;
    #TimerStarted;
    #TimerStopped;
    #ConfigChanged;
    #Error;
    #Info;
  };

  public type Event = {
    id : Nat;
    timestamp : Int;
    eventType : EventType;
    details : ?Text;
    caller : ?Principal;
  };

  // ============================================================================
  // === Cycles Management Canister (CMC) Types ===
  // ============================================================================
  
  // CMC canister ID on mainnet
  public let CMC_CANISTER_ID : Text = "rkp4c-7iaaa-aaaaa-aaaca-cai";
  
  // CMC notify_top_up result
  public type NotifyTopUpResult = {
    #Ok : Nat;  // Just the cycles amount, not a record
    #Err : NotifyError;
  };

  public type NotifyError = {
    #Refunded : { 
      reason : Text; 
      block_index : ?Nat64 
    };
    #InvalidTransaction : Text;
    #Processing;
    #TransactionTooOld : Nat64;
    #Other : { error_message : Text; error_code : Nat64 };
  };

  // CMC actor interface
  public type CyclesManagementCanister = actor {
    notify_top_up : shared {
      block_index : Nat64;
      canister_id : Principal;
    } -> async NotifyTopUpResult;
    
    get_icp_xdr_conversion_rate : shared query () -> async { 
      data : { 
        xdr_permyriad_per_icp : Nat64;
        timestamp_seconds : Nat64;
      } 
    };
  };

  // ============================================================================
  // === Error Constants Module ===
  // ============================================================================
  
  public module Errors {
    public let UNAUTHORIZED = "Unauthorized";
    public let BATCH_SIZE_ZERO = "Batch size must be > 0";
    public let ICP_CANISTER_NOT_SET = "ICP canister not set";
    public let TOKEN_CANISTER_NOT_CONFIGURED = "Token canister not configured";
    public let POOL_CANISTER_NOT_CONFIGURED = "Pool canister not configured";
    public let ICG_BALANCE_BELOW_THRESHOLD = "ICG balance below threshold";
    public let INSUFFICIENT_ICG_BALANCE = "Insufficient ICG balance";
    public let INSUFFICIENT_ICP_BALANCE = "Insufficient ICP balance";
    public let ICP_BALANCE_TOO_LOW = "ICP balance too low";
    public let CMC_NOT_CONFIGURED = "CMC canister not configured";
    public let TARGET_CANISTER_NOT_SET = "Target canister for top-up not set";
    public let INSUFFICIENT_ICP_FOR_CYCLES = "Insufficient ICP for cycle conversion";
  };
};

