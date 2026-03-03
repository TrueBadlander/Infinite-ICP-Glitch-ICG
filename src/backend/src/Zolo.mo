import Buffer "mo:base/Buffer";
import D "mo:base/Debug";
import Principal "mo:base/Principal";
import Blob "mo:base/Blob";
import Array "mo:base/Array";
import CertifiedData "mo:base/CertifiedData";
import CertTree "mo:ic-certification/CertTree";
import Map "mo:map/Map";

import ICRC1 "mo:icrc1-mo/ICRC1";
import ICRC3 "mo:icrc3-mo/";
import ICRC3Legacy "mo:icrc3-mo/legacy";
import ICRC4 "mo:icrc4-mo/ICRC4";
import ClassPlus "mo:class-plus";

/// ZOLO Token - ICRC-1/3/4 Standard Implementation
/// Includes transaction history (ICRC-3) and batch operations (ICRC-4)

shared persistent actor class Zolo(
  args: ?{
    icrc1 : ?ICRC1.InitArgs;
    icrc3 : ICRC3.InitArgs;
    icrc4 : ?ICRC4.InitArgs;
  }
) = this {

  D.print("Initializing ZOLO token (ICRC-1/3/4)");
  
  transient let owner = Principal.fromText("utvbn-hhmsq-vxs5n-pg2kr-rhurv-jjeww-fiyhh-3exfb-tqjk7-lsk4b-3qe"); // testID - admin
  transient let _manager = ClassPlus.ClassPlusInitializationManager(Principal.fromActor(this), Principal.fromActor(this), true);

  // === TAXATION SYSTEM STATE VARIABLES ===
  
  // Registry of approved DEX pool principals (ICPSwap pools)
  stable var dex_registry_map = Map.new<Principal, Bool>();
  
  // Treasury account to receive 5% tax from swap operations
  stable var treasury_account : ?ICRC1.Account = null;
  
  // Indexer account for tax exemption (both sender and recipient checks)
  stable var indexer_account : ?ICRC1.Account = null;

  // Default configuration for ZOLO token
  let default_icrc1_args : ICRC1.InitArgs = {
    name = ?"ZOLO";
    symbol = ?"ZOLO";
    logo = ?"data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9IiM0QjAwODIiLz48L3N2Zz4=";
    decimals = 8;
    fee = ?#Fixed(10000);
    minting_account = ?{
      owner = owner;
      subaccount = null;
    };
    max_supply = null;
    min_burn_amount = ?10000;
    max_memo = ?64;
    advanced_settings = null;
    metadata = null;
    fee_collector = null;
    transaction_window = null;
    permitted_drift = null;
    max_accounts = ?100000000;
    settle_to_accounts = ?99999000;
  };

  let default_icrc3_args : ICRC3.InitArgs = {
    maxActiveRecords = 3000;
    settleToRecords = 2000;
    maxRecordsInArchiveInstance = 500_000;
    maxArchivePages = 62500;
    archiveIndexType = #Stable;
    maxRecordsToArchive = 8000;
    archiveCycles = 20_000_000_000_000;
    archiveControllers = null;
    supportedBlocks = [
      {
        block_type = "1xfer"; 
        url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      },
      {
        block_type = "1mint"; 
        url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      },
      {
        block_type = "1burn"; 
        url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      }
    ];
  };

  let default_icrc4_args : ICRC4.InitArgs = {
    max_balances = ?200;
    max_transfers = ?200;
    fee = ?#ICRC1;
  };

  // Parse initialization arguments
  let icrc1_args : ICRC1.InitArgs = switch(args){
    case(null) default_icrc1_args;
    case(?args){
      switch(args.icrc1){
        case(null) default_icrc1_args;
        case(?val){
          {
            val with minting_account = switch(val.minting_account){
              case(?val) ?val;
              case(null) {?{
                owner = owner;
                subaccount = null;
              }};
            };
          };
        };
      };
    };
  };

  let icrc3_args : ICRC3.InitArgs = switch(args){
    case(null) default_icrc3_args;
    case(?args){
      switch(?args.icrc3){
        case(null) default_icrc3_args;
        case(?val) val;
      };
    };
  };

  let icrc4_args : ICRC4.InitArgs = switch(args){
    case(null) default_icrc4_args;
    case(?args){
      switch(args.icrc4){
        case(null) default_icrc4_args;
        case(?val) val;
      };
    };
  };

  // Initialize migration states
  let icrc1_migration_state = ICRC1.init(
    ICRC1.initialState(), 
    #v0_1_0(#id), 
    ?icrc1_args, 
    owner
  );

  let icrc4_migration_state = ICRC4.init(
    ICRC4.initialState(), 
    #v0_1_0(#id), 
    ?icrc4_args, 
    owner
  );

  let icrc3_migration_state = ICRC3.initialState();
  transient let cert_store : CertTree.Store = CertTree.newStore();
  transient let ct = CertTree.Ops(cert_store);

  var icrc3_migration_state_new = icrc3_migration_state;

  // Extract state
  let icrc1_state_current = switch (icrc1_migration_state) {
    case (#v0_1_0(#data(state))) state;
    case (#v0_1_0(#id)) D.trap("ICRC1 initialization returned #id instead of #data");
    case (#v0_0_0(_)) D.trap("ICRC1 initialization returned unexpected v0_0_0 format");
  };

  let icrc4_state_current = switch (icrc4_migration_state) {
    case (#v0_1_0(#data(state))) state;
    case (#v0_1_0(#id)) D.trap("ICRC4 initialization returned #id instead of #data");
    case (#v0_0_0(_)) D.trap("ICRC4 initialization returned unexpected v0_0_0 format");
  };

  transient var _icrc1 : ?ICRC1.ICRC1 = null;
  transient var _icrc4 : ?ICRC4.ICRC4 = null;

  private func _get_icrc1_state() : ICRC1.CurrentState {
    return icrc1_state_current;
  };

  private func _get_icrc4_state() : ICRC4.CurrentState {
    return icrc4_state_current;
  };

  private func updated_certification(cert: Blob, lastIndex: Nat) : Bool{
    ct.setCertifiedData();
    return true;
  };

  private func get_certificate_store() : CertTree.Store {
    return cert_store;
  };

  private func get_icrc3_environment() : ICRC3.Environment{
    {
      updated_certification = ?updated_certification;
      get_certificate_store = ?get_certificate_store;
    };
  };

  func ensure_block_types(icrc3Class: ICRC3.ICRC3) : () {
    let supportedBlocks = Buffer.fromIter<ICRC3.BlockType>(icrc3Class.supported_block_types().vals());

    let blockequal = func(a : {block_type: Text}, b : {block_type: Text}) : Bool {
      a.block_type == b.block_type;
    };

    if(Buffer.indexOf<ICRC3.BlockType>({block_type = "1xfer"; url="";}, supportedBlocks, blockequal) == null){
      supportedBlocks.add({
        block_type = "1xfer"; 
        url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      });
    };

    if(Buffer.indexOf<ICRC3.BlockType>({block_type = "1mint";url="";}, supportedBlocks, blockequal) == null){
      supportedBlocks.add({
        block_type = "1mint"; 
        url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      });
    };

    if(Buffer.indexOf<ICRC3.BlockType>({block_type = "1burn";url="";}, supportedBlocks, blockequal) == null){
      supportedBlocks.add({
        block_type = "1burn"; 
        url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      });
    };

    icrc3Class.update_supported_blocks(Buffer.toArray(supportedBlocks));
  };

  transient let icrc3 = ICRC3.Init<system>({
    manager = _manager;
    initialState = icrc3_migration_state_new;
    args = ?icrc3_args;
    pullEnvironment = ?get_icrc3_environment;
    onInitialize = ?(func(newClass: ICRC3.ICRC3) : async*(){
       ensure_block_types(newClass);
    });
    onStorageChange = func(state: ICRC3.State){
      icrc3_migration_state_new := state;
    };
  });

  private func get_icrc1_environment() : ICRC1.Environment {
    {
      get_time = null;
      get_fee = null;
      add_ledger_transaction = ?icrc3().add_record;
    };
  };

  func icrc1() : ICRC1.ICRC1 {
    switch(_icrc1){
      case(null){
        let initclass : ICRC1.ICRC1 = ICRC1.ICRC1(
          ?icrc1_migration_state, 
          Principal.fromActor(this), 
          get_icrc1_environment()
        );
        ignore initclass.register_supported_standards({
          name = "ICRC-3";
          url = "https://github.com/dfinity/ICRC/ICRCs/icrc-3/"
        });
        ignore initclass.register_supported_standards({
          name = "ICRC-10";
          url = "https://github.com/dfinity/ICRC/blob/main/ICRCs/ICRC-10/"
        });
        _icrc1 := ?initclass;
        initclass;
      };
      case(?val) val;
    };
  };

  private func get_icrc4_environment() : ICRC4.Environment {
    {
      icrc1 = icrc1();
      get_fee = null;
    };
  };

  func icrc4() : ICRC4.ICRC4 {
    switch(_icrc4){
      case(null){
        let initclass : ICRC4.ICRC4 = ICRC4.ICRC4(
          ?icrc4_migration_state, 
          Principal.fromActor(this), 
          get_icrc4_environment()
        );
        _icrc4 := ?initclass;
        ignore icrc1().register_supported_standards({
          name = "ICRC-4";
          url = "https://github.com/dfinity/ICRC/blob/main/ICRCs/ICRC-4"
        });
        initclass;
      };
      case(?val) val;
    };
  };

  // ============================================================================
  // === TAXATION HELPER FUNCTIONS ===
  // ============================================================================
  
  /// Calculates the 5% tax on a given amount.
  /// Used for DEX swap taxation - 5% of the gross swap amount.
  private func calculate_tax(amount : Nat) : Nat {
    (amount * 5) / 100
  };

  /// Checks if a principal is registered in the DEX registry.
  /// Only registered DEXes can perform swap operations with taxation.
  private func is_registered_dex(principal : Principal) : Bool {
    switch(Map.get(dex_registry_map, Map.phash, principal)){
      case(?true) true;
      case(_) false;
    }
  };

  /// Compares two optional subaccounts for equality.
  /// Used for account matching in tax exemption logic.
  private func subaccount_equal(a : ?Blob, b : ?Blob) : Bool {
    switch (a, b) {
      case (?sa, ?sb) sa == sb;
      case (null, null) true;
      case (_) false;
    };
  };

  /// Compares two ICRC1 accounts for full equality (owner + subaccount).
  /// Used to check if an account matches the indexer account for tax exemption.
  private func accounts_equal(a : ICRC1.Account, b : ICRC1.Account) : Bool {
    a.owner == b.owner and subaccount_equal(a.subaccount, b.subaccount);
  };

  /// Checks if an account matches the configured indexer account.
  /// Used in tax exemption logic to identify indexer-related transfers.
  private func is_indexer_account_match(account : ICRC1.Account) : Bool {
    switch (indexer_account) {
      case (?idx) accounts_equal(account, idx);
      case (null) false;
    };
  };

  /// Detects if a principal is a canister (not a user identity).
  /// Canister principals have exactly 10 bytes when encoded.
  /// Used to distinguish between user transfers and canister transfers.
  private func is_canister_principal(principal : Principal) : Bool {
    let bytes = Blob.toArray(Principal.toBlob(principal));
    Array.size(bytes) == 10;
  };

  /// Determines if tax should be skipped for a DEX transfer involving the indexer account.
  /// Tax exemption applies when transfers involve the indexer account (bidirectional).
  /// This allows the indexer to swap without paying tax, facilitating pool operations.
  private func should_skip_tax_for_dex_transfer(args : ICRC1.TransferArgs, caller : Principal) : Bool {
    switch (indexer_account) {
      case (?idx) {
        // Skip tax if recipient is indexer account (pool sends TO indexer)
        if (accounts_equal(args.to, idx)) {
          return true;
        };
        // Skip tax if sender is indexer account (indexer sends TO pool)
        // For icrc1_transfer, sender is caller's account: { owner = caller; subaccount = args.from_subaccount }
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
  };

  // ============================================================================
  // === TAX TRANSFER LOGIC ===
  // ============================================================================

  /// Executes a plain transfer without tax logic.
  /// Used when tax is exempted (indexer account) or when caller is not a registered DEX.
  private func plain_transfer(caller : Principal, args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    switch (await* icrc1().transfer_tokens(caller, args, false, null)) {
      case (#trappable(val)) val;
      case (#awaited(val)) val;
      case (#err(#trappable(err))) D.trap(err);
      case (#err(#awaited(err))) D.trap(err);
    };
  };

  /// Executes a transfer with 5% tax as ADDITIONAL cost.
  /// Tax is NOT deducted from transfer amount - it's ADDED on top.
  /// If transferring 100 to pool, user needs 100 + 5% tax = 105 total in balance.
  /// This ensures pool receives EXACTLY the amount specified (matches amountIn parameter).
  private func transfer_with_tax(caller : Principal, args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    // Get transfer fee (standard ICRC1 fee, e.g., 10,000)
    let transfer_fee = icrc1().fee();
    
    // Calculate tax (5% of transfer amount - this is ADDITIONAL, not deducted)
    let tax_amount = calculate_tax(args.amount);
    
    // Get treasury account (must be set at this point)
    let treasury = switch(treasury_account){
      case(?acc) acc;
      case(null) D.trap("Treasury not set");
    };
    
    // Calculate total amount needed from sender's balance
    // = Full transfer amount + Tax amount + 2 transfer fees (one for each transfer)
    let total_required = args.amount + tax_amount + (2 * transfer_fee);
    
    // Check sender's balance upfront
    let sender_account : ICRC1.Account = {
      owner = caller;
      subaccount = args.from_subaccount;
    };
    let sender_balance = icrc1().balance_of(sender_account);
    
    // Fail early if insufficient funds
    if (sender_balance < total_required) {
      return #Err(#InsufficientFunds { balance = sender_balance });
    };
    
    // Transfer 1: Sender → Recipient (FULL amount - pool gets exactly what it expects!)
    let recipient_transfer_args : ICRC1.TransferArgs = {
      to = args.to;
      amount = args.amount;  // FULL amount, no tax deduction
      fee = null;
      memo = args.memo;
      from_subaccount = args.from_subaccount;
      created_at_time = args.created_at_time;
    };

    let recipient_result = switch(await* icrc1().transfer_tokens(caller, recipient_transfer_args, false, null)){
      case(#trappable(val)) val;
      case(#awaited(val)) val;
      case(#err(#trappable(err))) D.trap(err);
      case(#err(#awaited(err))) D.trap(err);
    };

    // Transfer 2: Sender → Treasury (5% tax as separate transfer)
    let tax_transfer_args : ICRC1.TransferArgs = {
      to = treasury;
      amount = tax_amount;
      fee = null;
      memo = args.memo;
      from_subaccount = args.from_subaccount;
      created_at_time = args.created_at_time;
    };
    
    return switch(await* icrc1().transfer_tokens(caller, tax_transfer_args, false, null)){
      case(#trappable(index)) index;
      case(#awaited(index)) index;
      case(#err(#trappable(err))) D.trap(err);
      case(#err(#awaited(err))) D.trap(err);
    };
  };

  // ============================================================================
  // === ICRC-1 Standard Interface ===
  // ============================================================================

  public shared query func icrc1_name() : async Text {
    icrc1().name();
  };

  public shared query func icrc1_symbol() : async Text {
    icrc1().symbol();
  };

  public shared query func icrc1_decimals() : async Nat8 {
    icrc1().decimals();
  };

  public shared query func icrc1_fee() : async ICRC1.Balance {
    icrc1().fee();
  };

  public shared query func icrc1_metadata() : async [ICRC1.MetaDatum] {
    icrc1().metadata()
  };

  public shared query func icrc1_total_supply() : async ICRC1.Balance {
    icrc1().total_supply();
  };

  public shared query func icrc1_minting_account() : async ?ICRC1.Account {
    ?icrc1().minting_account();
  };

  public shared query func icrc1_balance_of(args : ICRC1.Account) : async ICRC1.Balance {
    icrc1().balance_of(args);
  };

  public shared query func icrc1_supported_standards() : async [ICRC1.SupportedStandard] {
    icrc1().supported_standards();
  };

  public shared query func icrc10_supported_standards() : async [ICRC1.SupportedStandard] {
    icrc1().supported_standards();
  };

  // ============================================================================
  // === ICRC-1 TRANSFER WITH TAX DETECTION ===
  // ============================================================================
  
  /// ICRC1 Transfer function with 5% tax detection for DEX swaps.
  /// 
  /// TAX DETECTION LOGIC (4 cases):
  /// 
  /// CASE 1: Storage Deposit (User → Pool Subaccount)
  ///   - Caller: User (non-canister)
  ///   - Recipient: Pool subaccount (args.to.subaccount != null)
  ///   - Action: Normal transfer, NO TAX (storage only)
  ///
  /// CASE 2: Pool Deposit (ZOLO Entering Pool)
  ///   - Caller: Pool (registered DEX)
  ///   - Recipient: Pool default account (args.to.owner == caller && args.to.subaccount == null)
  ///   - Action: Apply 5% TAX (ZOLO entering pool = selling ZOLO)
  ///
  /// CASE 3: Pool Withdraw (ZOLO Leaving Pool)
  ///   - Caller: Pool (registered DEX)
  ///   - Recipient: User (not a canister principal)
  ///   - Action: Apply 5% TAX (ZOLO leaving pool = buying ZOLO)
  ///
  /// CASE 4: Direct Transfer (User → User)
  ///   - Caller: Any user
  ///   - Recipient: Any account
  ///   - Action: Normal transfer, NO TAX
  ///
  /// TAX EXEMPTION:
  ///   - If sender OR recipient is indexer_account, skip tax
  ///   - Allows indexer to perform swaps without taxation
  ///
  /// BOT PROTECTION:
  ///   - Unregistered canister callers are blocked
  ///   - Only registered DEX pools can call as canisters
  ///
  public shared ({ caller }) func icrc1_transfer(args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    // STEP 1: Bot Protection - TEMPORARILY DISABLED for pool creation
    // if (is_canister_principal(caller) and not is_registered_dex(caller)) {
    //   D.trap("Canister transfers not permitted - caller must be a registered DEX");
    // };

    // STEP 2: Check if treasury is configured
    let treasury_configured = treasury_account != null;
    
    // STEP 3: CASE 1 - User → DEX subaccount (deposit)
    // Users deposit tokens to pool subaccounts (both liquidity and swaps use this)
    // TAX UPFRONT: User pays 5% tax from their wallet before depositing to pool
    // To deposit 100 ZOLO, user needs 105 ZOLO (100 to pool + 5 to treasury)
    // ===== TAXATION DISABLED FOR TESTING =====
    // if (treasury_configured and is_registered_dex(args.to.owner) and args.to.subaccount != null) {
    //   // Check if indexer is depositing (should skip tax)
    //   // FIXED: Pass caller instead of args.to.owner to properly check sender
    //   if (should_skip_tax_for_dex_transfer(args, caller)) {
    //     return await plain_transfer(caller, args);
    //   };
    //   
    //   // Apply upfront tax: user pays 5% extra, pool receives full requested amount
    //   return await transfer_with_tax(caller, args);
    // };
    // ===== END TAXATION DISABLED =====

    // STEP 4: Check if caller is a registered DEX pool
    let caller_is_pool = is_registered_dex(caller);
    
    // STEP 5: Tax Detection for DEX-initiated transfers
    if (caller_is_pool and treasury_configured) {
      
      // STEP 5a: Check tax exemption (indexer account transfers)
      if (should_skip_tax_for_dex_transfer(args, caller)) {
        return await plain_transfer(caller, args);
      };

      // STEP 5b: CASE 2 - Pool internal transfers (subaccount → default)
    // NO TAX HERE - tax was already collected upfront when user deposited (CASE 1)
    // Pool is just moving tokens internally
    if (args.to.owner == caller and args.to.subaccount == null) {
      return await plain_transfer(caller, args);
    };

    // STEP 5c: CASE 3 - Pool sending to user from default account (ZOLO leaving pool)
    // NO TAX HERE - tax was already collected upfront when user deposited (CASE 1)
    // This is the swap output, tax already paid by user
    if (args.from_subaccount == null and not is_canister_principal(args.to.owner)) {
      return await plain_transfer(caller, args);
    };

    // STEP 5d: Other pool transfers (e.g., pool-to-pool, pool subaccount operations) - no tax
    return await plain_transfer(caller, args);
    };

    // STEP 6: CASE 4 - Normal transfers (no tax)
    // - User-to-user transfers
    // - Any transfer when caller is not a registered DEX
    // - Any transfer when treasury is not set
    switch(await* icrc1().transfer_tokens(caller, args, false, null)){
      case(#trappable(val)) val;
      case(#awaited(val)) val;
      case(#err(#trappable(err))) D.trap(err);
      case(#err(#awaited(err))) D.trap(err);
    };
  };

  // ============================================================================
  // === ICRC-3 Standard Interface (Transaction History) ===
  // ============================================================================

  public query func icrc3_get_blocks(args: ICRC3.GetBlocksArgs) : async ICRC3.GetBlocksResult{
    return icrc3().get_blocks(args);
  };

  public query func icrc3_get_archives(args: ICRC3.GetArchivesArgs) : async ICRC3.GetArchivesResult{
    return icrc3().get_archives(args);
  };

  public query func icrc3_supported_block_types() : async [ICRC3.BlockType] {
    return icrc3().supported_block_types();
  };

  public query func get_tip() : async ICRC3.Tip {
    return icrc3().get_tip();
  };

  // Legacy get_transactions method (for backward compatibility with older indexers)
  // This wraps the ICRC-3 get_blocks function to return the legacy transaction format
  public query func get_transactions(args: ICRC3Legacy.GetBlocksRequest) : async ICRC3Legacy.GetTransactionsResponse {
    return icrc3().get_blocks_legacy(args);
  };

  // ============================================================================
  // === ICRC-4 Standard Interface (Batch Operations) ===
  // ============================================================================

  public shared query func icrc4_balance_of_batch(request : ICRC4.BalanceQueryArgs) : async ICRC4.BalanceQueryResult {
    icrc4().balance_of_batch(request);
  };

  public shared ({ caller }) func icrc4_transfer_batch(args: ICRC4.TransferBatchArgs) : async ICRC4.TransferBatchResults {
    switch(await* icrc4().transfer_batch_tokens(caller, args, null, null)){
      case(#trappable(val)) val;
      case(#awaited(val)) val;
      case(#err(#trappable(err))) {
        let errorText = debug_show(err);
        D.trap(errorText);
      };
      case(#err(#awaited(err))) {
        let errorText = debug_show(err);
        D.trap(errorText);
      };
    };
  };

  public shared query func icrc4_maximum_update_batch_size() : async ?Nat {
    ?icrc4().get_state().ledger_info.max_transfers;
  };

  public shared query func icrc4_maximum_query_batch_size() : async ?Nat {
    ?icrc4().get_state().ledger_info.max_balances;
  };

  // ============================================================================
  // === Admin Functions ===
  // ============================================================================

  public shared ({ caller }) func mint(args : ICRC1.Mint) : async ICRC1.TransferResult {
    switch(await* icrc1().mint_tokens(caller, args)){
      case(#trappable(val)) val;
      case(#awaited(val)) val;
      case(#err(#trappable(err))) D.trap(err);
      case(#err(#awaited(err))) D.trap(err);
    };
  };

  public shared ({ caller }) func burn(args : ICRC1.BurnArgs) : async ICRC1.TransferResult {
    switch(await* icrc1().burn_tokens(caller, args, false)){
      case(#trappable(val)) val;
      case(#awaited(val)) val;
      case(#err(#trappable(err))) D.trap(err);
      case(#err(#awaited(err))) D.trap(err);
    };
  };

  // ============================================================================
  // === TAXATION ADMIN FUNCTIONS ===
  // ============================================================================

  /// Registers a DEX pool principal in the registry.
  /// Only registered DEXes can perform canister-to-canister transfers and trigger tax logic.
  /// Typically used to register ICPSwap pool canisters.
  public shared ({ caller }) func admin_register_dex(dex_principal : Principal) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    Map.set(dex_registry_map, Map.phash, dex_principal, true);
    return true;
  };

  /// Removes a DEX pool principal from the registry.
  /// After removal, the canister can no longer perform transfers through this token.
  public shared ({ caller }) func admin_unregister_dex(dex_principal : Principal) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    Map.delete(dex_registry_map, Map.phash, dex_principal);
    return true;
  };

  /// Sets the treasury account that receives tax revenue from DEX swaps.
  /// When a registered DEX performs a swap (and tax is not exempted), 5% tax
  /// is collected and sent to this treasury account.
  /// Typically set to the indexer canister's account.
  public shared ({ caller }) func admin_set_treasury(account : ICRC1.Account) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    treasury_account := ?account;
    return true;
  };

  /// Removes the treasury account, disabling tax collection.
  /// After removal, swaps will proceed without tax (plain transfers).
  public shared ({ caller }) func admin_remove_treasury() : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    treasury_account := null;
    return true;
  };

  /// Sets the indexer account for tax exemption.
  /// Transfers involving this account (as sender or recipient) are exempt from tax.
  /// This allows the indexer to swap without paying tax, facilitating pool operations.
  public shared ({ caller }) func admin_set_indexer_account(account : ICRC1.Account) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    indexer_account := ?account;
    return true;
  };

  /// Removes the indexer account, disabling tax exemption for indexer transfers.
  public shared ({ caller }) func admin_remove_indexer_account() : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    indexer_account := null;
    return true;
  };

  // ============================================================================
  // === TAXATION QUERY FUNCTIONS ===
  // ============================================================================

  /// Returns the current treasury account (receives 5% tax).
  public query func get_treasury_account() : async ?ICRC1.Account {
    treasury_account;
  };

  /// Returns the current indexer account (tax-exempt).
  public query func get_indexer_account() : async ?ICRC1.Account {
    indexer_account;
  };

  /// Checks if a principal is registered as a DEX pool.
  public query func is_dex_registered(principal : Principal) : async Bool {
    is_registered_dex(principal);
  };

  /// Returns all registered DEX pool principals.
  public query func get_registered_dexes() : async [Principal] {
    let keys = Map.keys(dex_registry_map);
    let buffer = Buffer.Buffer<Principal>(0);
    for (key in keys) {
      buffer.add(key);
    };
    Buffer.toArray(buffer);
  };

  /// Returns all taxation configuration in a single call.
  /// Includes: registered DEXes, indexer account, and treasury account.
  public query func get_tax_config() : async {
    dexes : [Principal];
    indexer_account : ?ICRC1.Account;
    treasury_account : ?ICRC1.Account;
    tax_rate : Nat; // 5 (represents 5%)
  } {
    let keys = Map.keys(dex_registry_map);
    let buffer = Buffer.Buffer<Principal>(0);
    for (key in keys) {
      buffer.add(key);
    };
    {
      dexes = Buffer.toArray(buffer);
      indexer_account = indexer_account;
      treasury_account = treasury_account;
      tax_rate = 5;
    };
  };

  /// Calculates how much balance is needed to transfer a specific amount with 5% tax.
  /// Tax is ADDITIONAL (not deducted from transfer amount).
  /// Example: To transfer 100 ZOLO to pool, you need 100 + 5 (tax) + 2*fee = 105.0002 total
  /// The pool will receive EXACTLY 100 ZOLO (matching the amountIn parameter).
  public query func calculate_net_amount_after_tax(transfer_amount : Nat) : async {
    tax_amount : Nat;
    fee_amount : Nat;
    recipient_receives : Nat;  // What the recipient (pool) gets
    total_balance_needed : Nat;  // What you need in your balance
  } {
    let transfer_fee = icrc1().fee();
    let tax_amount = calculate_tax(transfer_amount);  // 5% of transfer amount
    let total_fees = 2 * transfer_fee;  // Two transfers: to recipient + to treasury
    let total_balance_needed = transfer_amount + tax_amount + total_fees;
    
    {
      tax_amount = tax_amount;
      fee_amount = total_fees;
      recipient_receives = transfer_amount;  // Recipient gets FULL amount (no deduction)
      total_balance_needed = total_balance_needed;  // What you need in balance
    };
  };

};
