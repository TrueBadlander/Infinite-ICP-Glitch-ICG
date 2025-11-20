import Buffer "mo:base/Buffer";
import D "mo:base/Debug";
import ExperimentalCycles "mo:base/ExperimentalCycles";

import Principal "mo:base/Principal";
import Time "mo:base/Time";
import Blob "mo:base/Blob";
import Array "mo:base/Array";

import CertifiedData "mo:base/CertifiedData";
import CertTree "mo:ic-certification/CertTree";

import ICRC1 "mo:icrc1-mo/ICRC1";
import ICRC2 "mo:icrc2-mo/ICRC2";
import ICRC2Service "mo:icrc2-mo/ICRC2/service";
import ICRC3Legacy "mo:icrc3-mo/legacy";
import ICRC3 "mo:icrc3-mo/";
import ICRC4 "mo:icrc4-mo/ICRC4";

import Error "mo:base/Error";
import Iter "mo:base/Iter";

import UpgradeArchive = "mo:icrc3-mo/upgradeArchive";

import ClassPlus "mo:class-plus";

shared ({ caller = _owner }) actor class Token  (args: ?{
    icrc1 : ?ICRC1.InitArgs;
    icrc2 : ?ICRC2.InitArgs;
    icrc3 : ICRC3.InitArgs; //already typed nullable
    icrc4 : ?ICRC4.InitArgs;
  }
) = this{


    let Map = ICRC2.Map;
    let Set = ICRC2.Set;

    D.print("loading the state");
    let manager = ClassPlus.ClassPlusInitializationManager(_owner, Principal.fromActor(this), true);

    let default_icrc1_args : ICRC1.InitArgs = {
      name = ?"Test Token";
      symbol = ?"TTT";
      logo = ?"data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9InJlZCIvPjwvc3ZnPg==";
      decimals = 8;
      fee = ?#Fixed(10000);
      minting_account = ?{
        owner = _owner;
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

    let default_icrc2_args : ICRC2.InitArgs = {
      max_approvals_per_account = ?10000;
      max_allowance = ?#TotalSupply;
      fee = ?#ICRC1;
      advanced_settings = null;
      max_approvals = ?10000000;
      settle_to_approvals = ?9990000;
    };

    let default_icrc3_args : ICRC3.InitArgs = {
      maxActiveRecords = 3000;
      settleToRecords = 2000;
      maxRecordsInArchiveInstance = 500_000;
      maxArchivePages = 62500;
      archiveIndexType = #Stable;
      maxRecordsToArchive = 8000;
      archiveCycles = 20_000_000_000_000;
      archiveControllers = null; //??[put cycle ops prinicpal here];
      supportedBlocks = [
        {
          block_type = "1xfer"; 
          url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
        },
        {
          block_type = "2xfer"; 
          url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
        },
        {
          block_type = "2approve"; 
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

    let icrc1_args : ICRC1.InitArgs = switch(args){
      case(null) default_icrc1_args;
      case(?args){
        switch(args.icrc1){
          case(null) default_icrc1_args;
          case(?val){
            {
              val with minting_account = switch(
                val.minting_account){
                  case(?val) ?val;
                  case(null) {?{
                    owner = _owner;
                    subaccount = null;
                  }};
                };
            };
          };
        };
      };
    };

    let icrc2_args : ICRC2.InitArgs = switch(args){
      case(null) default_icrc2_args;
      case(?args){
        switch(args.icrc2){
          case(null) default_icrc2_args;
          case(?val) val;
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

    stable let icrc1_migration_state = ICRC1.init(ICRC1.initialState(), #v0_1_0(#id),?icrc1_args, _owner);
    stable let icrc2_migration_state = ICRC2.init(ICRC2.initialState(), #v0_1_0(#id),?icrc2_args, _owner);
    stable let icrc4_migration_state = ICRC4.init(ICRC4.initialState(), #v0_1_0(#id),?icrc4_args, _owner);
    stable let icrc3_migration_state = ICRC3.initialState();
    stable let cert_store : CertTree.Store = CertTree.newStore();
    let ct = CertTree.Ops(cert_store);


    stable var owner = _owner;

    stable var icrc3_migration_state_new = icrc3_migration_state;


    // === DEX Registry and Treasury/Pool-related State Variables ===

    // Map of registered DEXs (Decentralized Exchanges). Principal keys map to Bool (true = registered).
    // Use Map.set and Map.get to manage/lookup allowed pool/dex canisters for e.g. tax routing.
    stable var dex_registry_map = Map.new<Principal, Bool>();

    // The "treasury" account - account where taxes are routed and can be distributed from (if taxation enabled).
    // Set via admin_set_treasury and must not be null if using the tax system.
    stable var treasury_account : ?ICRC1.Account = null;

    // DEPRECATED: These are kept for upgrade compatibility but are completely unused.
    // All canisters must be registered in DEX registry - these variables are ignored.
    stable var indexer_canister : ?Principal = null;
    stable var pool_canister : ?Principal = null;

    // Optional indexer account (distinct from indexer canister principal).
    // This is the account under which the indexer receives funds or is referenced for ledger purposes.
    stable var indexer_account : ?ICRC1.Account = null;




    let #v0_1_0(#data(icrc1_state_current)) = icrc1_migration_state;

    private var _icrc1 : ?ICRC1.ICRC1 = null;

    private func get_icrc1_state() : ICRC1.CurrentState {
      return icrc1_state_current;
    };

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
        let initclass : ICRC1.ICRC1 = ICRC1.ICRC1(?icrc1_migration_state, Principal.fromActor(this), get_icrc1_environment());
        ignore initclass.register_supported_standards({
          name = "ICRC-3";
          url = "https://github.com/dfinity/ICRC/ICRCs/icrc-3/"
        });
        ignore initclass.register_supported_standards({
          name = "ICRC-10";
          url = "https://github.com/dfinity/ICRC/ICRCs/icrc-10/"
        });
        ignore initclass.register_supported_standards({
          name = "ICRC-106";
          url = "https://github.com/dfinity/ICRC/blob/main/ICRCs/ICRC-106"
        });

        _icrc1 := ?initclass;
        initclass;
      };
      case(?val) val;
    };
  };

  let #v0_1_0(#data(icrc2_state_current)) = icrc2_migration_state;

  private var _icrc2 : ?ICRC2.ICRC2 = null;

  private func get_icrc2_state() : ICRC2.CurrentState {
    return icrc2_state_current;
  };

  private func get_icrc2_environment() : ICRC2.Environment {
    {
      icrc1 = icrc1();
      get_fee = null;

    };
  };

  func icrc2() : ICRC2.ICRC2 {
    switch(_icrc2){
      case(null){
        let initclass : ICRC2.ICRC2 = ICRC2.ICRC2(?icrc2_migration_state, Principal.fromActor(this), get_icrc2_environment());
        _icrc2 := ?initclass;
        ignore icrc1().register_supported_standards({
          name = "ICRC-103";
          url = "https://github.com/dfinity/ICRC/blob/main/ICRCs/ICRC-103"
        });
        initclass;
      };
      case(?val) val;
    };
  };

  let #v0_1_0(#data(icrc4_state_current)) = icrc4_migration_state;

  private var _icrc4 : ?ICRC4.ICRC4 = null;

  private func get_icrc4_state() : ICRC4.CurrentState {
    return icrc4_state_current;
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
        let initclass : ICRC4.ICRC4 = ICRC4.ICRC4(?icrc4_migration_state, Principal.fromActor(this), get_icrc4_environment());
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

  private func updated_certification(cert: Blob, lastIndex: Nat) : Bool{

    // D.print("updating the certification " # debug_show(CertifiedData.getCertificate(), ct.treeHash()));
    ct.setCertifiedData();
    // D.print("did the certification " # debug_show(CertifiedData.getCertificate()));
    return true;
  };

  private func get_certificate_store() : CertTree.Store {
    // D.print("returning cert store " # debug_show(cert_store));
    return cert_store;
  };

  // ============================================================================
  // === CUSTOM TAX SYSTEM ===
  // ============================================================================
  
  /// Calculates the 5% tax on a given amount.
  /// Used for DEX swap taxation - 5% of the gross swap amount.
  /// @param amount The amount to calculate tax on (in base units)
  /// @return The tax amount (5% of input)
  private func calculate_tax(amount : Nat) : Nat {
    (amount * 5) / 100
  };

  /// Checks if a principal is registered in the DEX registry.
  /// Only registered DEXes can perform canister-to-canister transfers/swaps.
  /// This is the single source of truth for allowed canister operations.
  /// @param principal The principal to check
  /// @return true if the principal is a registered DEX, false otherwise
  private func is_registered_dex(principal : Principal) : Bool {
    switch(Map.get(dex_registry_map, Map.phash, principal)){
      case(?true) true;
      case(_) false;
    }
  };

  // ============================================================================
  // === HELPER FUNCTIONS FOR ACCOUNT COMPARISON ===
  // ============================================================================
  
  /// Compares two optional subaccounts for equality.
  /// Used for account matching in tax exemption logic.
  /// @param a First subaccount (optional)
  /// @param b Second subaccount (optional)
  /// @return true if both are null or both are equal blobs
  private func subaccount_equal(a : ?Blob, b : ?Blob) : Bool {
    switch (a, b) {
      case (?sa, ?sb) sa == sb;
      case (null, null) true;
      case (_) false;
    };
  };

  /// Compares two ICRC1 accounts for full equality (owner + subaccount).
  /// Used to check if an account matches the indexer account for tax exemption.
  /// @param a First account
  /// @param b Second account
  /// @return true if both owner and subaccount match
  private func accounts_equal(a : ICRC1.Account, b : ICRC1.Account) : Bool {
    a.owner == b.owner and subaccount_equal(a.subaccount, b.subaccount);
  };

  /// Checks if an account matches the configured indexer account.
  /// Used in tax exemption logic to identify indexer-related transfers.
  /// @param account The account to check
  /// @return true if the account matches the indexer account
  private func is_indexer_account_match(account : ICRC1.Account) : Bool {
    switch (indexer_account) {
      case (?idx) accounts_equal(account, idx);
      case (null) false;
    };
  };

  /// Detects if a principal is a canister (not a user identity).
  /// Canister principals have exactly 10 bytes when encoded.
  /// Used to distinguish between user transfers and canister transfers.
  /// @param principal The principal to check
  /// @return true if the principal is a canister, false if it's a user identity
  private func is_canister_principal(principal : Principal) : Bool {
    let bytes = Blob.toArray(Principal.toBlob(principal));
    Array.size(bytes) == 10;
  };

  /// Checks if a canister principal is allowed to perform operations.
  /// Now uses the DEX registry as the single source of truth.
  /// @param principal The principal to check
  /// @return true if the canister is a registered DEX
  private func is_allowed_canister(principal : Principal) : Bool {
    is_registered_dex(principal);
  };

  /// Asserts that a principal is allowed to perform canister operations.
  /// Blocks canister principals that are not registered DEXes.
  /// Regular users (non-canisters) are always allowed.
  /// @param principal The principal to validate
  /// @throws Traps with error message if canister is not registered as DEX
  private func assert_canister_allowed(principal : Principal) : () {
    if (is_canister_principal(principal) and not is_registered_dex(principal)) {
      D.trap("Canister transfers not permitted - must be a registered DEX");
    };
  };

  /// Determines if tax should be skipped for a DEX transfer involving the indexer account.
  /// Tax exemption applies when transfers involve the indexer account (bidirectional).
  /// This allows the indexer to swap without paying tax, facilitating pool operations.
  /// @param args The transfer arguments (contains to/from information)
  /// @param caller The principal making the transfer call
  /// @return true if tax should be skipped (indexer account involved), false otherwise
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

  /// Determines if tax should be skipped for a DEX transfer_from involving the indexer account.
  /// Tax exemption applies when transfers involve the indexer account (bidirectional).
  /// Used for pull-based transfers (swaps) where the pool pulls tokens from the indexer.
  /// @param args The transfer_from arguments (contains from/to information)
  /// @return true if tax should be skipped (indexer account involved), false otherwise
  private func should_skip_tax_for_dex_transfer_from(args : ICRC2.TransferFromArgs) : Bool {
    switch (indexer_account) {
      case (?idx) {
        // Skip tax if recipient is indexer account (pool sends TO indexer)
        if (accounts_equal(args.to, idx)) {
          return true;
        };
        // Skip tax if sender is indexer account (indexer sends TO pool)
        if (accounts_equal(args.from, idx)) {
          return true;
        };
      };
      case (null) {};
    };
    false;
  };

  /// Executes a plain transfer without tax logic.
  /// Used when tax is exempted (indexer account) or when caller is not a registered DEX.
  /// @param caller The principal making the transfer
  /// @param args Transfer arguments
  /// @return Transfer result with transaction index
  private func plain_transfer(caller : Principal, args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    switch (await* icrc1().transfer_tokens(caller, args, false, null)) {
      case (#trappable(val)) val;
      case (#awaited(val)) val;
      case (#err(#trappable(err))) D.trap(err);
      case (#err(#awaited(err))) D.trap(err);
    };
  };

  /// Executes a plain transfer_from without tax logic.
  /// Used when tax is exempted (indexer account) or when caller is not a registered DEX.
  /// @param caller The principal making the transfer_from call
  /// @param args TransferFrom arguments
  /// @return TransferFrom response with transaction index
  private func plain_transfer_from(caller : Principal, args : ICRC2.TransferFromArgs) : async ICRC2.TransferFromResponse {
    switch (await* icrc2().transfer_tokens_from(caller, args, null)) {
      case (#trappable(val)) val;
      case (#awaited(val)) val;
      case (#err(#trappable(err))) D.trap(err);
      case (#err(#awaited(err))) D.trap(err);
    };
  };

  // ============================================================================
  // === PUBLIC QUERY WRAPPERS (for testing/debugging) ===
  // ============================================================================

  public query func checK_IS_CANISTER(principal : Principal) : async Bool {
    is_canister_principal(principal);
  };

  public query func check_is_allowed_canister(principal : Principal) : async Bool {
    is_allowed_canister(principal);
  };

  public query func check_is_indexer_account_match(account : ICRC1.Account) : async Bool {
    is_indexer_account_match(account);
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

    if(Buffer.indexOf<ICRC3.BlockType>({block_type = "2xfer"; url="";}, supportedBlocks, blockequal) == null){
      supportedBlocks.add({
            block_type = "2xfer"; 
            url="https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
          });
    };

    if(Buffer.indexOf<ICRC3.BlockType>({block_type = "2approve";url="";}, supportedBlocks, blockequal) == null){
      supportedBlocks.add({
            block_type = "2approve"; 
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

 

  let icrc3 = ICRC3.Init<system>({
    manager = manager;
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

  

  /// Functions for the ICRC1 token standard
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
  // === CUSTOM TRANSFER LOGIC WITH BOT BLOCKING AND TAX SYSTEM ===
  // ============================================================================
  
  /// ICRC1 Transfer function with custom bot blocking and tax logic.
  /// 
  /// FLOW:
  /// 1. Bot Detection: Blocks all canister callers that are not registered DEXes
  /// 2. Tax Exemption Check: If transfer involves indexer account, skip tax
  /// 3. Tax Calculation: For registered DEX swaps, apply 5% tax
  /// 4. Dual Transfer: Send net amount to recipient, tax amount to treasury
  /// 
  /// SECURITY:
  /// - Only registered DEXes can perform canister-to-canister transfers
  /// - Regular users (non-canisters) can always transfer normally
  /// - Bots/unregistered canisters are blocked immediately
  /// 
  /// TAX LOGIC:
  /// - Registered DEX + Treasury set → Apply tax (unless indexer account involved)
  /// - Indexer account transfers → Tax exempted (bidirectional)
  /// - Regular users → No tax
  /// 
  /// @param args Transfer arguments (to, amount, memo, etc.)
  /// @param caller The principal making the transfer call
  /// @return Transfer result with transaction index
  public shared ({ caller }) func icrc1_transfer(args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
      // STEP 1: Bot Blocking - Block canister callers that are not registered DEXes
      // This includes indexer and pool canisters if they're not in the DEX registry
      // Regular users (non-canisters) pass through this check
      if (is_canister_principal(caller) and not is_registered_dex(caller)) {
        D.trap("Canister transfers not permitted - caller must be a registered DEX");
      };

      // STEP 2: Tax Logic for Registered DEX Swaps
      // Only applies if caller is a registered DEX AND treasury is configured
      if (is_registered_dex(caller) and treasury_account != null) {
        // STEP 2a: Check for tax exemption (indexer account transfers)
        if (should_skip_tax_for_dex_transfer(args, caller)) {
          return await plain_transfer(caller, args);
        };
        
        // STEP 2b: Calculate tax and fees
        // Get transfer fee (standard ICRC1 fee, e.g., 10,000)
        let transfer_fee = icrc1().fee();
        
        // Calculate tax (5% of gross amount)
        let tax_gross = calculate_tax(args.amount);
        
        // Calculate tax_net: tax amount after accounting for transfer fee
        // If tax_gross <= transfer_fee, we can't collect tax (would be negative)
        let tax_net = if (tax_gross > transfer_fee) {
          tax_gross - transfer_fee;
        } else {
          0;
        };

        // STEP 2c: Calculate user amounts
        // Only deduct tax_gross if we're actually going to collect it (tax_net > 0)
        // If tax_net = 0, don't deduct tax - send full amount (minus fee) to user
        let user_gross = if (tax_net > 0) {
          args.amount - tax_gross;
        } else {
          args.amount; // Don't deduct tax if we're not collecting it
        };

        // User net amount after transfer fee
        let user_net = if (user_gross > transfer_fee) {
          user_gross - transfer_fee;
        } else {
          0;
        };

        // STEP 2d: Validation
        // Ensure at least one transfer will execute (user or tax)
        if (user_net == 0 and tax_net == 0) {
          D.trap("Transfer amount too small - both user and tax transfers would be zero");
        };

        // Calculate fees only for transfers that will actually execute
        let user_fee = if (user_net > 0) transfer_fee else 0;
        let tax_fee = if (tax_net > 0) transfer_fee else 0;
        let total_required = user_net + tax_net + user_fee + tax_fee;

        // Verify we don't exceed available balance
        if (total_required > args.amount) {
          D.trap("Transfer amount insufficient for fees");
        };
        
        // Get treasury account (must be set at this point)
        let treasury = switch(treasury_account){
          case(?acc) acc;
          case(null) D.trap("Treasury not set");
        };
        
        // STEP 2e: Execute dual transfers
        // Tax and fees are DEDUCTED from the swap amount
        // User wants to swap args.amount, but after tax and fees, pool receives user_net
        // Pool should calculate swap based on the NET amount it receives (after tax deduction)
        let user_transfer_args : ICRC1.TransferArgs = {
          to = args.to;
          amount = user_net;
          fee = null;
          memo = args.memo;
          from_subaccount = args.from_subaccount;
          created_at_time = args.created_at_time;
        };

        // Transfer 1: User → Recipient (net amount after tax and fees)
        let user_result = switch(await* icrc1().transfer_tokens(caller, user_transfer_args, false, null)){
          case(#trappable(val)) val;
          case(#awaited(val)) val;
          case(#err(#trappable(err))) D.trap(err);
          case(#err(#awaited(err))) D.trap(err);
        };

        // Transfer 2: User → Treasury (tax amount, if tax_net > 0)
        if (tax_net > 0) {
          let tax_transfer_args : ICRC1.TransferArgs = {
            to = treasury;
            amount = tax_net;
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
        } else {
          return user_result;
        };
        
      } 
      else {
        // STEP 3: Fallback - Normal transfer (no tax)
        // Applies when:
        // - Caller is not a registered DEX, OR
        // - Treasury is not set
        // Regular users always take this path (no tax, no restrictions)
        return await plain_transfer(caller, args);
      };
  };
  


  public query( { caller }) func icrc130_get_allowances(args: ICRC2Service.GetAllowancesArgs) : async ICRC2Service.AllowanceResult {
      return icrc2().getAllowances(caller, args);
  };

  stable var upgradeError = "";
  stable var upgradeComplete = false;

  public query ({caller}) func getUpgradeError() : async Text {
    if(caller != _owner){ D.trap("Unauthorized")};
    return upgradeError;
  };

  public shared ({ caller }) func upgradeArchive(bOverride : Bool) : async () {
    if(caller != _owner){ D.trap("Unauthorized")};
    if(bOverride == true or upgradeComplete == false){} else {
      D.trap("Upgrade already complete");
    };
    try{ 
      let result = await UpgradeArchive.upgradeArchive(Iter.toArray<Principal>(Map.keys(icrc3().get_state().archives)));
      upgradeComplete := true;
    } catch(e){
      upgradeError := Error.message(e);
    };

    
  };

  

  public shared({caller}) func update_archive_controllers() : async () {
    if(_owner != caller){ D.trap("Unauthorized")};
    
      for (archive in Map.keys(icrc3().get_state().archives)){
        switch(icrc3().get_state().constants.archiveProperties.archiveControllers){
          case(?val){
            let final_list = switch(val){
              case(?list){
                let a_set = Set.fromIter<Principal>(list.vals(), Map.phash);
                Set.add(a_set, Map.phash, Principal.fromActor(this));
                Set.add(a_set, Map.phash, _owner);
                ?Set.toArray(a_set);
              };
              case(null){
                ?[Principal.fromActor(this), _owner];
              };
            };
            let ic : ICRC3.IC = actor("aaaaa-aa");
            ignore ic.update_settings(({canister_id = archive; settings = {
                      controllers = final_list;
                      freezing_threshold = null;
                      memory_allocation = null;
                      compute_allocation = null;
            }}));
          };
          case(_){};    
        };
      };

  };
  

  stable var icrc106IndexCanister : ?Principal = null;

  public type Icrc106Error = {
    #GenericError : { description : Text; error_code : Nat };
    #IndexPrincipalNotSet;
  };

  public query func icrc106_get_index_principal() : async { #Ok : Principal; #Err : Icrc106Error } {
    switch(icrc106IndexCanister) {
      case (?val) { #Ok(val) };
      case (null) { #Err(#IndexPrincipalNotSet) };
    };
  };

  public shared({caller}) func set_icrc106_index_principal(principal : ?Principal) : async () {
    if(caller != owner){ D.trap("Unauthorized")};

    icrc106IndexCanister := principal;
  };

  public shared ({ caller }) func mint(args : ICRC1.Mint) : async ICRC1.TransferResult {
      if(caller != owner){ D.trap("Unauthorized")};

      switch( await* icrc1().mint_tokens(caller, args)){
        case(#trappable(val)) val;
        case(#awaited(val)) val;
        case(#err(#trappable(err))) D.trap(err);
        case(#err(#awaited(err))) D.trap(err);
      };
  };

  public shared ({ caller }) func burn(args : ICRC1.BurnArgs) : async ICRC1.TransferResult {
      switch( await*  icrc1().burn_tokens(caller, args, false)){
        case(#trappable(val)) val;
        case(#awaited(val)) val;
        case(#err(#trappable(err))) D.trap(err);
        case(#err(#awaited(err))) D.trap(err);
      };
  };

   public query ({ caller }) func icrc2_allowance(args: ICRC2.AllowanceArgs) : async ICRC2.Allowance {
      return icrc2().allowance(args.spender, args.account, false);
    };

  public shared ({ caller }) func icrc2_approve(args : ICRC2.ApproveArgs) : async ICRC2.ApproveResponse {
      switch(await*  icrc2().approve_transfers(caller, args, false, null)){
        case(#trappable(val)) val;
        case(#awaited(val)) val;
        case(#err(#trappable(err))) D.trap(err);
        case(#err(#awaited(err))) D.trap(err);
      };
  };

  /// ICRC2 TransferFrom function with custom bot blocking and tax logic.
  /// 
  /// This is the PRIMARY function used for swaps - pool canisters pull tokens from user accounts.
  /// 
  /// FLOW:
  /// 1. Bot Detection: Blocks all canister callers that are not registered DEXes
  /// 2. Source Validation: Ensures source account owner is also allowed (not a bot)
  /// 3. Tax Exemption Check: If transfer involves indexer account, skip tax
  /// 4. Tax Calculation: For registered DEX swaps, apply 5% tax
  /// 5. Dual Transfer: Pull net amount to recipient, tax amount to treasury
  /// 
  /// SECURITY:
  /// - Only registered DEXes can pull tokens (caller must be registered)
  /// - Source account owner must also be allowed (blocks bot accounts as source)
  /// - Bots/unregistered canisters are blocked immediately
  /// 
  /// TAX LOGIC:
  /// - Registered DEX + Treasury set → Apply tax (unless indexer account involved)
  /// - Indexer account transfers → Tax exempted (bidirectional)
  /// - Regular users → No tax (but they can't call this function directly)
  /// 
  /// @param args TransferFrom arguments (from, to, amount, spender_subaccount, memo, etc.)
  /// @param caller The principal making the transfer_from call (must be registered DEX)
  /// @return TransferFrom response with transaction index
  public shared ({ caller }) func icrc2_transfer_from(args : ICRC2.TransferFromArgs) : async ICRC2.TransferFromResponse {
      // STEP 1: Bot Blocking - Block canister callers that are not registered DEXes
      // This includes indexer and pool canisters if they're not in the DEX registry
      // This is the PRIMARY security check - only registered DEXes can pull tokens
      if (is_canister_principal(caller) and not is_registered_dex(caller)) {
        D.trap("Canister transfers and swaps are not permitted - ");
      };
      
      // STEP 1b: Source Account Validation
      // Ensure the source account owner is also an allowed canister/principal
      // This prevents bots from being the source of transfers
      assert_canister_allowed(args.from.owner);
      // STEP 2: Tax Logic for Registered DEX Swaps
      // Only applies if caller is a registered DEX AND treasury is configured
      if (is_registered_dex(caller) and treasury_account != null) {
        // STEP 2a: Check for tax exemption (indexer account transfers)
        if (should_skip_tax_for_dex_transfer_from(args)) {
          return await plain_transfer_from(caller, args);
        };

        // STEP 2b: Calculate tax and fees (same logic as icrc1_transfer)
        let transfer_fee = icrc1().fee();
        let tax_gross = calculate_tax(args.amount);
        
        // Calculate tax_net: tax amount after accounting for transfer fee
        let tax_net = if (tax_gross > transfer_fee) {
          tax_gross - transfer_fee;
        } else {
          0;
        };

        // STEP 2c: Calculate user amounts
        // Only deduct tax_gross if we're actually going to collect it (tax_net > 0)
        let user_gross = if (tax_net > 0) {
          args.amount - tax_gross;
        } else {
          args.amount; // Don't deduct tax if we're not collecting it
        };

        let user_net = if (user_gross > transfer_fee) {
          user_gross - transfer_fee;
        } else {
          0;
        };

        // STEP 2d: Validation
        if (user_net == 0 and tax_net == 0) {
          D.trap("Transfer amount too small - both user and tax transfers would be zero");
        };

        // Calculate fees only for transfers that will actually execute
        let user_fee = if (user_net > 0) transfer_fee else 0;
        let tax_fee = if (tax_net > 0) transfer_fee else 0;
        let total_required = user_net + tax_net + user_fee + tax_fee;

        // Verify we don't exceed available balance
        if (total_required > args.amount) {
          D.trap("Transfer amount insufficient for fees");
        };

        // Get treasury account (must be set at this point)
        let treasury = switch (treasury_account) {
          case (?acc) acc;
          case (null) D.trap("Treasury not set");
        };

        // STEP 2e: Execute dual transfers (pull-based)
        // Tax and fees are DEDUCTED from the swap amount
        // User wants to swap args.amount, but after tax and fees, pool receives user_net
        // Pool should calculate swap based on the NET amount it receives (after tax deduction)
        let user_transfer_args : ICRC2.TransferFromArgs = {
          from = args.from;
          to = args.to;
          amount = user_net;
          fee = null;
          spender_subaccount = args.spender_subaccount;
          memo = args.memo;
          created_at_time = args.created_at_time;
        };

        // Transfer 1: Pull from User → Recipient (net amount after tax and fees)
        let user_result = switch (await* icrc2().transfer_tokens_from(caller, user_transfer_args, null)) {
          case (#trappable(val)) val;
          case (#awaited(val)) val;
          case (#err(#trappable(err))) D.trap(err);
          case (#err(#awaited(err))) D.trap(err);
        };

        // Transfer 2: Pull from User → Treasury (tax amount, if tax_net > 0)
        if (tax_net > 0) {
          let tax_transfer_args : ICRC2.TransferFromArgs = {
            from = args.from;
            to = treasury;
            amount = tax_net;
            fee = null;
            spender_subaccount = args.spender_subaccount;
            memo = args.memo;
            created_at_time = args.created_at_time;
          };

          return switch (await* icrc2().transfer_tokens_from(caller, tax_transfer_args, null)) {
            case (#trappable(index)) index;
            case (#awaited(index)) index;
            case (#err(#trappable(err))) D.trap(err);
            case (#err(#awaited(err))) D.trap(err);
          };
        } else {
          return user_result;
        };
      } else {
        // STEP 3: Fallback - Normal transfer_from (no tax)
        // Applies when:
        // - Caller is not a registered DEX, OR
        // - Treasury is not set
        return await plain_transfer_from(caller, args);
      };
  };

  public query({caller}) func icrc103_get_allowances(args: ICRC2.GetAllowancesArgs) : async ICRC2Service.AllowanceResult {
    return icrc2().getAllowances(caller, args);
  };

  public query func icrc3_get_blocks(args: ICRC3.GetBlocksArgs) : async ICRC3.GetBlocksResult{
    return icrc3().get_blocks(args);
  };

  public query func get_transactions(args: { start : Nat; length : Nat }) : async ICRC3Legacy.GetTransactionsResponse {

    let results = icrc3().get_blocks_legacy(args);
    return {
      first_index = icrc3().get_state().firstIndex;
      log_length = icrc3().get_state().lastIndex + 1;
      transactions = results.transactions;
      archived_transactions = results.archived_transactions;
    };
  };

  public query func icrc3_get_archives(args: ICRC3.GetArchivesArgs) : async ICRC3.GetArchivesResult{
    return icrc3().get_archives(args);
  };

  public query func icrc3_get_tip_certificate() : async ?ICRC3.DataCertificate {
    return icrc3().get_tip_certificate();
  };

  public query func icrc3_supported_block_types() : async [ICRC3.BlockType] {
    return icrc3().supported_block_types();
  };

  public query func get_tip() : async ICRC3.Tip {
    return icrc3().get_tip();
  };

  public shared ({ caller }) func icrc4_transfer_batch(args: ICRC4.TransferBatchArgs) : async ICRC4.TransferBatchResults {
      switch(await* icrc4().transfer_batch_tokens(caller, args, null, null)){
        case(#trappable(val)) val;
        case(#awaited(val)) val;
        case(#err(#trappable(err))) err;
        case(#err(#awaited(err))) err;
      };
  };

  public shared query func icrc4_balance_of_batch(request : ICRC4.BalanceQueryArgs) : async ICRC4.BalanceQueryResult {
      icrc4().balance_of_batch(request);
  };

  public shared query func icrc4_maximum_update_batch_size() : async ?Nat {
      ?icrc4().get_state().ledger_info.max_transfers;
  };

  public shared query func icrc4_maximum_query_batch_size() : async ?Nat {
      ?icrc4().get_state().ledger_info.max_balances;
  };

  public shared ({ caller }) func admin_update_owner(new_owner : Principal) : async Bool {
    if(caller != owner){ D.trap("Unauthorized")};
    owner := new_owner;
    return true;
  };

  // ============================================================================
  // === DEX REGISTRY MANAGEMENT ===
  // ============================================================================
  
  /// Adds a canister to the DEX registry, allowing it to perform swaps and transfers.
  /// Only registered DEXes can call transfer functions as canisters.
  /// This is the PRIMARY security mechanism - unregistered canisters (bots) are blocked.
  /// 
  /// IMPORTANT: After adding a canister, it can immediately perform swaps.
  /// Removing a canister will block it from future swaps.
  /// 
  /// @param dex_principal The principal of the canister to register as a DEX
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_add_dex(dex_principal : Principal) : async Bool {
    if(caller != owner){ D.trap("Unauthorized")};
    Map.set(dex_registry_map, Map.phash, dex_principal, true);
    return true;
  };

  /// Removes a canister from the DEX registry, blocking it from performing swaps.
  /// After removal, the canister will be blocked when attempting transfers/swaps.
  /// 
  /// @param dex_principal The principal of the canister to remove from registry
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_remove_dex(dex_principal : Principal) : async Bool {
    if(caller != owner){ D.trap("Unauthorized")};
    Map.delete(dex_registry_map, Map.phash, dex_principal);
    return true;
  };

//check if a dex pool canister is registered in the registry
  public query func is_registered_dex_public(principal : Principal) : async Bool {
    switch(Map.get(dex_registry_map, Map.phash, principal)){
      case(?true) true;
      case(_) false;
    }
  };

  // Note: admin_set_indexer_canister and admin_set_pool_canister have been removed.
  // Use admin_register_dex() to register canisters in the DEX registry instead.

  // ============================================================================
  // === INDEXER ACCOUNT MANAGEMENT ===
  // ============================================================================
  
  /// Sets the indexer account for tax exemption.
  /// Transfers involving this account (as sender or recipient) are exempt from tax.
  /// This allows the indexer to swap without paying tax, facilitating pool operations.
  /// 
  /// The indexer account is distinct from the indexer canister principal.
  /// The canister must be registered as a DEX to perform swaps.
  /// 
  /// @param account The ICRC1 account (owner + subaccount) to set as indexer account
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_set_indexer_account(account : ICRC1.Account) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    indexer_account := ?account;
    return true;
  };

  /// Removes the indexer account, disabling tax exemption for indexer transfers.
  /// After removal, indexer transfers will be taxed like regular user swaps.
  /// 
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_remove_indexer_account() : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    indexer_account := null;
    return true;
  };


  // ============================================================================
  // === CONFIGURATION QUERY ===
  // ============================================================================
  
  /// Returns all configuration values in a single call.
  /// Includes: registered DEXes, indexer account, and treasury account.
  /// This is the primary way to check the current system configuration.
  /// 
  /// @return Record containing:
  ///   - dexes: Array of all registered DEX principal IDs
  ///   - indexer_account: The indexer account (if set) for tax exemption
  ///   - treasury_account: The treasury account (if set) that receives tax
  public query func get_config() : async {
    dexes : [Principal];
    indexer_account : ?ICRC1.Account;
    treasury_account : ?ICRC1.Account;
  } {
    {
      dexes = Iter.toArray(Map.keys(dex_registry_map));
      indexer_account = indexer_account;
      treasury_account = treasury_account;
    };
  };

  // Note: get_allowed_canisters(), get_indexer_account(), get_treasury(), and get_registered_dexes() have been removed.
  // Use get_config() to get all configuration values instead.

  // ============================================================================
  // === TREASURY ACCOUNT MANAGEMENT ===
  // ============================================================================
  
  /// Sets the treasury account that receives tax revenue from DEX swaps.
  /// When a registered DEX performs a swap (and tax is not exempted), 5% tax
  /// is collected and sent to this treasury account.
  /// 
  /// If treasury is not set, no tax is collected (swaps proceed without tax).
  /// 
  /// @param account The ICRC1 account (owner + subaccount) to receive tax payments
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_set_treasury(account : ICRC1.Account) : async Bool {
    if(caller != owner){ D.trap("Unauthorized")};
    treasury_account := ?account;
    return true;
  };

  /// Removes the treasury account, disabling tax collection.
  /// After removal, swaps will proceed without tax (plain transfers).
  /// 
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_remove_treasury() : async Bool {
    if(caller != owner){ D.trap("Unauthorized")};
    treasury_account := null;
    return true;
  };

  public shared ({ caller }) func admin_update_icrc1(requests : [ICRC1.UpdateLedgerInfoRequest]) : async [Bool] {
    if(caller != owner){ D.trap("Unauthorized")};
    return icrc1().update_ledger_info(requests);
  };

  public shared ({ caller }) func admin_update_icrc2(requests : [ICRC2.UpdateLedgerInfoRequest]) : async [Bool] {
    if(caller != owner){ D.trap("Unauthorized")};
    return icrc2().update_ledger_info(requests);
  };

  public shared ({ caller }) func admin_update_icrc4(requests : [ICRC4.UpdateLedgerInfoRequest]) : async [Bool] {
    if(caller != owner){ D.trap("Unauthorized")};
    return icrc4().update_ledger_info(requests);
  };
  

  /* /// Uncomment this code to establish have icrc1 notify you when a transaction has occured.
  private func transfer_listener(trx: ICRC1.Transaction, trxid: Nat) : () {

  };

  /// Uncomment this code to establish have icrc1 notify you when a transaction has occured.
  private func approval_listener(trx: ICRC2.TokenApprovalNotification, trxid: Nat) : () {

  };

  /// Uncomment this code to establish have icrc1 notify you when a transaction has occured.
  private func transfer_from_listener(trx: ICRC2.TransferFromNotification, trxid: Nat) : () {

  }; */

  private stable var _init = false;
  public shared(msg) func admin_init() : async () {
    //can only be called once


    if(_init == false){
      //ensure metadata has been registered
      let test1 = icrc1().metadata();
      let test2 = icrc2().metadata();
      let test4 = icrc4().metadata();
      let test3 = icrc3().stats();

      //uncomment the following line to register the transfer_listener
      //icrc1().register_token_transferred_listener<system>("my_namespace", transfer_listener);

      //uncomment the following line to register the transfer_listener
      //icrc2().register_token_approved_listener<system>("my_namespace", approval_listener);

      //uncomment the following line to register the transfer_listener
      //icrc2().register_transfer_from_listener<system>("my_namespace", transfer_from_listener);
    };
    _init := true;
  };


  // Deposit cycles into this canister.
  public shared func deposit_cycles() : async () {
      let amount = ExperimentalCycles.available();
      let accepted = ExperimentalCycles.accept<system>(amount);
      assert (accepted == amount);
  };

  system func postupgrade() {
    //re wire up the listener after upgrade
    //uncomment the following line to register the transfer_listener
      //icrc1().register_token_transferred_listener("my_namespace", transfer_listener);

      //uncomment the following line to register the transfer_listener
      //icrc2().register_token_approved_listener("my_namespace", approval_listener);

      //uncomment the following line to register the transfer_listener
      //icrc2().register_transfer_from_listener("my_namespace", transfer_from_listener);
  };

};
