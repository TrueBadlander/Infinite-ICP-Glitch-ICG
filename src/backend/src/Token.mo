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
import ICRC3Legacy "mo:icrc3-mo/legacy";
import ICRC3 "mo:icrc3-mo/";
import ICRC4 "mo:icrc4-mo/ICRC4";

import Error "mo:base/Error";
import Iter "mo:base/Iter";
import Nat "mo:base/Nat";
import Nat8 "mo:base/Nat8";
import Nat64 "mo:base/Nat64";
import Text "mo:base/Text";
import HashMap "mo:base/HashMap";
import Heap "mo:base/Heap";

import UpgradeArchive = "mo:icrc3-mo/upgradeArchive";

import ClassPlus "mo:class-plus";
import Memos "utils/Memos";

shared ({ caller = _owner }) actor class Token(
  args : ?{
    icrc1 : ?ICRC1.InitArgs;
    icrc3 : ICRC3.InitArgs; //already typed nullable
    icrc4 : ?ICRC4.InitArgs;
  }
) = this {

  D.print("loading the state");
  let manager = ClassPlus.ClassPlusInitializationManager(_owner, Principal.fromActor(this), true);

  let default_icrc1_args : ICRC1.InitArgs = {
    name = ?"Infinite ICP Glitch";
    symbol = ?"ICG";
    logo = ?"";
    decimals = 8;
    fee = ?#Fixed(10000);
    minting_account = ?{
      owner = _owner;
      subaccount = null;
    };
    max_supply = ?100_000_000_000_000_000;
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
    // Given to each new archive canister. icrc3-mo only creates one while the token holds more
    // than 2x this (lib.mo:551), so 2T needs > 4T on the token; 20T would have needed > 40T.
    archiveCycles = 2_000_000_000_000;
    archiveControllers = ??[Principal.fromActor(this), _owner]; //??[put cycle ops prinicpal here];
    supportedBlocks = [
      {
        block_type = "1xfer";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      },
      {
        block_type = "1mint";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      },
      {
        block_type = "1burn";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      },
    ];
  };

  let default_icrc4_args : ICRC4.InitArgs = {
    max_balances = ?1000;
    max_transfers = ?1000;
    fee = ?#ICRC1;
  };

  let icrc1_args : ICRC1.InitArgs = switch (args) {
    case (null) default_icrc1_args;
    case (?args) {
      switch (args.icrc1) {
        case (null) default_icrc1_args;
        case (?val) {
          {
            val with minting_account = switch (
              val.minting_account
            ) {
              case (?val) ?val;
              case (null) {
                ?{
                  owner = _owner;
                  subaccount = null;
                };
              };
            };
          };
        };
      };
    };
  };

  let icrc3_args : ICRC3.InitArgs = switch (args) {
    case (null) default_icrc3_args;
    case (?args) {
      switch (?args.icrc3) {
        case (null) default_icrc3_args;
        case (?val) val;
      };
    };
  };

  let icrc4_args : ICRC4.InitArgs = switch (args) {
    case (null) default_icrc4_args;
    case (?args) {
      switch (args.icrc4) {
        case (null) default_icrc4_args;
        case (?val) val;
      };
    };
  };

  stable let icrc1_migration_state = ICRC1.init(ICRC1.initialState(), #v0_1_0(#id), ?icrc1_args, _owner);
  stable let icrc4_migration_state = ICRC4.init(ICRC4.initialState(), #v0_1_0(#id), ?icrc4_args, _owner);
  stable let icrc3_migration_state = ICRC3.initialState();
  stable let cert_store : CertTree.Store = CertTree.newStore();
  let ct = CertTree.Ops(cert_store);

  stable var owner = _owner;

  // === Ingress Pre-Check (inspect_message) ===
  //
  // Runs on the receiving replica BEFORE consensus for every ingress update
  // call. Returning false drops the message at zero cycle cost to this
  // canister, so strangers cannot burn cycles by hammering admin methods.
  //
  // DOS PROTECTION: Query methods MUST NEVER be submitted as update ingress calls.
  // If a client tries to use --update flag on a query method, we reject it here
  // to prevent expensive replication and DOS attacks. Query methods are read-only
  // and should always use the query ingress path (free, not replicated).
  //
  // Rules:
  // - Query methods: REJECTED if submitted as update ingress calls (DOS protection)
  // - icrc1_transfer, burn, deposit_cycles: anyone (icrc1_transfer enforces launch rules and tax itself)
  // - All other updates: owner only
  //
  // This only filters ingress. Canister-to-canister calls bypass inspect, so the
  // in-body owner checks stay. The `msg` variant must name every public method;
  // adding or renaming one without updating it is a compile error by design.

  private func is_query_method(
    method : {
      #icrc1_name : () -> ();
      #icrc1_symbol : () -> ();
      #icrc1_decimals : () -> ();
      #icrc1_fee : () -> ();
      #icrc1_metadata : () -> ();
      #icrc1_total_supply : () -> ();
      #icrc1_minting_account : () -> ();
      #icrc1_balance_of : () -> ICRC1.Account;
      #icrc1_supported_standards : () -> ();
      #icrc10_supported_standards : () -> ();
      #icrc1_transfer : () -> ICRC1.TransferArgs;
      #icrc3_get_blocks : () -> ICRC3.GetBlocksArgs;
      #icrc3_get_archives : () -> ICRC3.GetArchivesArgs;
      #icrc3_get_tip_certificate : () -> ();
      #icrc3_supported_block_types : () -> ();
      #get_transactions : () -> { start : Nat; length : Nat };
      #get_tip : () -> ();
      #icrc4_transfer_batch : () -> ICRC4.TransferBatchArgs;
      #icrc4_balance_of_batch : () -> ICRC4.BalanceQueryArgs;
      #icrc4_maximum_update_batch_size : () -> ();
      #icrc4_maximum_query_batch_size : () -> ();
      #icrc106_get_index_principal : () -> ();
      #mint : () -> ICRC1.Mint;
      #burn : () -> ICRC1.BurnArgs;
      #deposit_cycles : () -> ();
      #get_cycles_balance : () -> ();
      #calculate_net_amount_after_tax : () -> Nat;
      #get_bot_blocking_status : () -> ();
      #get_launch_timestamp : () -> ();
      #get_treasury_account : () -> ();
      #get_indexer_account : () -> ();
      #is_registered_dex_public : () -> Principal;
      #admin_add_dex : () -> Principal;
      #admin_set_bot_blocking : () -> Bool;
      #admin_set_launch_timer : () -> Int;
      #admin_init : () -> ();
      #admin_remove_dex : () -> Principal;
      #admin_set_indexer_account : () -> ICRC1.Account;
      #admin_remove_indexer_account : () -> ();
      #admin_set_treasury : () -> ICRC1.Account;
      #admin_remove_treasury : () -> ();
      #admin_update_icrc1 : () -> [ICRC1.UpdateLedgerInfoRequest];
      #admin_update_icrc4 : () -> [ICRC4.UpdateLedgerInfoRequest];
      #admin_update_owner : () -> Principal;
      #admin_set_fee_exempt_accounts : () -> [Principal];
      #admin_add_fee_exempt_account : () -> Principal;
      #admin_remove_fee_exempt_account : () -> Principal;
      #get_fee_exempt_accounts : () -> ();
      #get_registered_dexes : () -> ();
      #get_tax_config : () -> ();
      #getUpgradeError : () -> ();
      #set_icrc106_index_principal : () -> ?Principal;
      #update_archive_controllers : () -> ();
      #upgradeArchive : () -> Bool;
    }
  ) : Bool {
    switch (method) {
      // Query methods (read-only)
      case (#icrc1_name _) true;
      case (#icrc1_symbol _) true;
      case (#icrc1_decimals _) true;
      case (#icrc1_fee _) true;
      case (#icrc1_metadata _) true;
      case (#icrc1_total_supply _) true;
      case (#icrc1_minting_account _) true;
      case (#icrc1_balance_of _) true;
      case (#icrc1_supported_standards _) true;
      case (#icrc10_supported_standards _) true;
      case (#icrc3_get_blocks _) true;
      case (#icrc3_get_archives _) true;
      case (#icrc3_get_tip_certificate _) true;
      case (#icrc3_supported_block_types _) true;
      case (#get_transactions _) true;
      case (#get_tip _) true;
      case (#icrc4_balance_of_batch _) true;
      case (#icrc4_maximum_update_batch_size _) true;
      case (#icrc4_maximum_query_batch_size _) true;
      case (#icrc106_get_index_principal _) true;
      case (#get_cycles_balance _) true;
      case (#calculate_net_amount_after_tax _) true;
      case (#get_bot_blocking_status _) true;
      case (#get_launch_timestamp _) true;
      case (#get_treasury_account _) true;
      case (#get_indexer_account _) true;
      case (#get_fee_exempt_accounts _) true;
      case (#is_registered_dex_public _) true;
      case (#get_registered_dexes _) true;
      case (#get_tax_config _) true;
      case (#getUpgradeError _) true;
      // Update/write methods (not queries)
      case _ false;
    };
  };

  system func inspect({
    caller : Principal;
    msg : {
      // ---- open to everyone ----
      #icrc1_name : () -> ();
      #icrc1_symbol : () -> ();
      #icrc1_decimals : () -> ();
      #icrc1_fee : () -> ();
      #icrc1_metadata : () -> ();
      #icrc1_total_supply : () -> ();
      #icrc1_minting_account : () -> ();
      #icrc1_balance_of : () -> ICRC1.Account;
      #icrc1_supported_standards : () -> ();
      #icrc10_supported_standards : () -> ();
      #icrc1_transfer : () -> ICRC1.TransferArgs;
      #icrc3_get_blocks : () -> ICRC3.GetBlocksArgs;
      #icrc3_get_archives : () -> ICRC3.GetArchivesArgs;
      #icrc3_get_tip_certificate : () -> ();
      #icrc3_supported_block_types : () -> ();
      #get_transactions : () -> { start : Nat; length : Nat };
      #get_tip : () -> ();
      #icrc4_transfer_batch : () -> ICRC4.TransferBatchArgs;
      #icrc4_balance_of_batch : () -> ICRC4.BalanceQueryArgs;
      #icrc4_maximum_update_batch_size : () -> ();
      #icrc4_maximum_query_batch_size : () -> ();
      #icrc106_get_index_principal : () -> ();
      #mint : () -> ICRC1.Mint;
      #burn : () -> ICRC1.BurnArgs;
      #deposit_cycles : () -> ();
      #get_cycles_balance : () -> ();
      #calculate_net_amount_after_tax : () -> Nat;
      #get_bot_blocking_status : () -> ();
      #get_launch_timestamp : () -> ();
      #get_treasury_account : () -> ();
      #get_indexer_account : () -> ();
      #is_registered_dex_public : () -> Principal;

      // ---- owner ----
      #admin_add_dex : () -> Principal;
      #admin_set_bot_blocking : () -> Bool;
      #admin_set_launch_timer : () -> Int;

      // ---- owner only ----
      #admin_init : () -> ();
      #admin_remove_dex : () -> Principal;
      #admin_set_indexer_account : () -> ICRC1.Account;
      #admin_remove_indexer_account : () -> ();
      #admin_set_treasury : () -> ICRC1.Account;
      #admin_remove_treasury : () -> ();
      #admin_update_icrc1 : () -> [ICRC1.UpdateLedgerInfoRequest];
      #admin_update_icrc4 : () -> [ICRC4.UpdateLedgerInfoRequest];
      #admin_update_owner : () -> Principal;
      #admin_set_fee_exempt_accounts : () -> [Principal];
      #admin_add_fee_exempt_account : () -> Principal;
      #admin_remove_fee_exempt_account : () -> Principal;
      #get_fee_exempt_accounts : () -> ();
      #get_registered_dexes : () -> ();
      #get_tax_config : () -> ();
      #getUpgradeError : () -> ();
      #set_icrc106_index_principal : () -> ?Principal;
      #update_archive_controllers : () -> ();
      #upgradeArchive : () -> Bool;
    };
  }) : Bool {
    // ICRC standard reads must also work as update calls: wallets (Oisy, NNS dapp)
    // and DEXes validate a ledger with certified update calls, like any ICRC ledger.
    switch (msg) {
      case (
        #icrc1_name _ or #icrc1_symbol _ or #icrc1_decimals _ or #icrc1_fee _ or #icrc1_metadata _ or #icrc1_total_supply _ or #icrc1_minting_account _ or #icrc1_balance_of _ or #icrc1_supported_standards _ or #icrc10_supported_standards _ or #icrc3_get_blocks _ or #icrc3_get_archives _ or #icrc3_get_tip_certificate _ or #icrc3_supported_block_types _ or #icrc4_balance_of_batch _ or #icrc4_maximum_update_batch_size _ or #icrc4_maximum_query_batch_size _ or #icrc106_get_index_principal _
      ) { return true };
      case _ {};
    };

    if (is_query_method(msg)) {
      // REJECT: custom query method submitted as update ingress call (DOS protection)
      // These should ONLY use the free query ingress path, never replication
      false;
    } else {
      // Update method: apply auth rules
      switch (msg) {
        // Public ledger methods: anyone (icrc1_transfer still enforces launch rules and tax)
        case (#icrc1_transfer _) { true };
        case (#burn _) { true };
        case (#deposit_cycles _) { true };
        // Everything else: owner only
        case _ { caller == owner };
      };
    };
  };

  stable var icrc3_migration_state_new = icrc3_migration_state;

  // === DEX Registry and Treasury/Pool-related State Variables ===

  // Map of registered DEXs (Decentralized Exchanges). Principal keys map to Bool (true = registered).
  // Use Map.set and Map.get to manage/lookup allowed pool/dex canisters for e.g. tax routing.
  let Map = ICRC4.Map; // Import Map from ICRC4 instead of ICRC2
  stable var dex_registry_map = Map.new<Principal, Bool>();

  // The "treasury" account - account where taxes are routed and can be distributed from (if taxation enabled).
  // Set via admin_set_treasury and must not be null if using the tax system.
  stable var treasury_account : ?ICRC1.Account = null;

  // Optional indexer account (distinct from indexer canister principal).
  // This is the account under which the indexer receives funds or is referenced for ledger purposes.
  stable var indexer_account : ?ICRC1.Account = null;

  // Bot blocking toggle - when false, all canisters can transfer (for pool creation)
  stable var bot_blocking_enabled : Bool = true;
  stable var is_launch_phase : Bool = true;

  // Launch countdown timer config (in milliseconds)
  stable var launch_timestamp : Int = 0;


  // === Fee Exemption Registry ===
  // Accounts exempt from transfer fees/tax (e.g., liquidity routers, arbitrage, protocol ops)
  stable var fee_exempt_accounts : [Principal] = [];

  /// Binary search over the explicit fee_exempt_accounts list only.
  private func is_in_fee_exempt_list(p : Principal) : Bool {
    var lo = 0;
    var hi = fee_exempt_accounts.size();
    while (lo < hi) {
      let mid = (lo + hi) / 2;
      switch (Principal.compare(p, fee_exempt_accounts[mid])) {
        case (#equal) return true;
        case (#less) hi := mid;
        case (#greater) lo := mid + 1;
      };
    };
    false;
  };

  private func is_fee_exempt(p : Principal) : Bool {
    if (is_registered_dex(p)) return true;
    is_in_fee_exempt_list(p);
  };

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
    switch (_icrc1) {
      case (null) {
        let initclass : ICRC1.ICRC1 = ICRC1.ICRC1(?icrc1_migration_state, Principal.fromActor(this), get_icrc1_environment());
        ignore initclass.register_supported_standards({
          name = "ICRC-3";
          url = "https://github.com/dfinity/ICRC/ICRCs/icrc-3/";
        });
        ignore initclass.register_supported_standards({
          name = "ICRC-10";
          url = "https://github.com/dfinity/ICRC/ICRCs/icrc-10/";
        });
        ignore initclass.register_supported_standards({
          name = "ICRC-106";
          url = "https://github.com/dfinity/ICRC/blob/main/ICRCs/ICRC-106";
        });

        _icrc1 := ?initclass;
        initclass;
      };
      case (?val) val;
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
    switch (_icrc4) {
      case (null) {
        let initclass : ICRC4.ICRC4 = ICRC4.ICRC4(?icrc4_migration_state, Principal.fromActor(this), get_icrc4_environment());
        _icrc4 := ?initclass;
        ignore icrc1().register_supported_standards({
          name = "ICRC-4";
          url = "https://github.com/dfinity/ICRC/blob/main/ICRCs/ICRC-4";
        });
        initclass;
      };
      case (?val) val;
    };
  };

  private func updated_certification(cert : Blob, lastIndex : Nat) : Bool {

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
    (amount * 5) / 100;
  };

  // Deduplication state for taxed transfers (keyed by caller + transfer args + created_at_time)
  private stable var taxed_tx_dedup_entries : [(Text, Nat)] = [];
  private stable var taxed_tx_partial_entries : [(Text, Nat)] = [];
  // Never accept an expired request again if the ledger's window is later widened.
  private stable var taxed_tx_expired_before : Nat64 = 0;
  private let taxed_tx_dedup = HashMap.HashMap<Text, Nat>(16, Text.equal, Text.hash);
  private let taxed_tx_partial = HashMap.HashMap<Text, Nat>(16, Text.equal, Text.hash);
  private let taxed_tx_expiry = Heap.Heap<(Nat64, Text)>(func(a, b) { Nat64.compare(a.0, b.0) });

  private func prune_completed_transfers() {
    let ledger = icrc1();
    let state = ledger.get_state();
    let now = Nat64.toNat(ledger.get_time64());
    let window = Nat64.toNat(state.transaction_window) + Nat64.toNat(state.permitted_drift);
    let cutoff = Nat64.fromNat(if (now > window) { now - window } else { 0 });
    if (cutoff > taxed_tx_expired_before) taxed_tx_expired_before := cutoff;
    label prune loop {
      switch (taxed_tx_expiry.peekMin()) {
        case (?(timestamp, key)) {
          if (timestamp >= taxed_tx_expired_before) break prune;
          taxed_tx_expiry.deleteMin();
          ignore taxed_tx_dedup.remove(key);
        };
        case (null) break prune;
      };
    };
  };

  private func record_completed_transfer(key : Text, timestamp : Nat64, index : Nat) {
    // A partial payment may finish after expiry; future retries then return TooOld.
    if (timestamp < taxed_tx_expired_before) return;
    if (taxed_tx_dedup.get(key) == null) taxed_tx_expiry.put((timestamp, key));
    taxed_tx_dedup.put(key, index);
  };

  private func completed_transfer_timestamp(key : Text) : ?Nat64 {
    // Keep the existing stable snapshot type; generated keys end in the timestamp.
    var last = "";
    for (part in Text.split(key, #char '|')) last := part;
    switch (Nat.fromText(last)) {
      case (?n) {
        if (n <= 18_446_744_073_709_551_615) ?Nat64.fromNat(n) else null;
      };
      case (null) null;
    };
  };

  private func blob_to_key(b : Blob) : Text {
    var s = "";
    for (byte in b.vals()) {
      s #= Nat.toText(Nat8.toNat(byte)) # ",";
    };
    s;
  };

  private func taxed_op_key(caller : Principal, args : ICRC1.TransferArgs) : ?Text {
    let ts = switch (args.created_at_time) {
      case (?t) t;
      case (null) return null;
    };
    let fromSub = switch (args.from_subaccount) {
      case (?b) blob_to_key(b);
      case (null) "null";
    };
    let toSub = switch (args.to.subaccount) {
      case (?b) blob_to_key(b);
      case (null) "null";
    };
    let feeText = switch (args.fee) {
      case (?f) Nat.toText(f);
      case (null) "null";
    };
    let memoText = switch (args.memo) {
      case (?m) blob_to_key(m);
      case (null) "null";
    };
    ?(Principal.toText(caller) # "|" # fromSub # "|" # Principal.toText(args.to.owner) # "|" # toSub # "|" # Nat.toText(args.amount) # "|" # feeText # "|" # memoText # "|" # Nat64.toText(ts));
  };

  /// Checks whether a principal is registered in the DEX registry.
  private func is_registered_dex(principal : Principal) : Bool {
    switch (Map.get(dex_registry_map, Map.phash, principal)) {
      case (?true) true;
      case (_) false;
    };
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

  /// Detects if a principal is a canister (not a user identity).
  /// Canister principals always end with a 0x01 byte suffix according to ICP specs.
  /// Used to distinguish between user transfers and canister transfers.
  /// @param principal The principal to check
  /// @return true if the principal is a canister, false if it's a user identity
  private func is_canister_principal(principal : Principal) : Bool {
    let bytes = Blob.toArray(Principal.toBlob(principal));
    bytes.size() > 0 and bytes[bytes.size() - 1] == 0x01;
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

  /// Executes a plain transfer without tax logic.
  /// Used when tax is exempted (indexer account) or when caller is not a registered DEX.
  /// @param caller The principal making the transfer
  /// @param args Transfer arguments
  /// @return Transfer result with transaction index
  private func plain_transfer(caller : Principal, args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    let res = switch (await* icrc1().transfer_tokens(caller, args, false, null)) {
      case (#trappable(val)) val;
      case (#awaited(val)) val;
      case (#err(#trappable(err))) return #Err(#GenericError { message = "Transfer failed: " # err; error_code = 11 });
      case (#err(#awaited(err))) return #Err(#GenericError { message = "Transfer failed: " # err; error_code = 11 });
    };
    switch (taxed_op_key(caller, args), args.created_at_time, res) {
      case (?k, ?timestamp, #Ok(txIdx)) { record_completed_transfer(k, timestamp, txIdx) };
      case (_, _, _) {};
    };
    res;
  };

  private func get_icrc3_environment() : ICRC3.Environment {
    {
      updated_certification = ?updated_certification;
      get_certificate_store = ?get_certificate_store;
    };
  };

  func ensure_block_types(icrc3Class : ICRC3.ICRC3) : () {
    let supportedBlocks = Buffer.fromIter<ICRC3.BlockType>(icrc3Class.supported_block_types().vals());

    let blockequal = func(a : { block_type : Text }, b : { block_type : Text }) : Bool {
      a.block_type == b.block_type;
    };

    if (Buffer.indexOf<ICRC3.BlockType>({ block_type = "1xfer"; url = "" }, supportedBlocks, blockequal) == null) {
      supportedBlocks.add({
        block_type = "1xfer";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      });
    };

    if (Buffer.indexOf<ICRC3.BlockType>({ block_type = "1mint"; url = "" }, supportedBlocks, blockequal) == null) {
      supportedBlocks.add({
        block_type = "1mint";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      });
    };

    if (Buffer.indexOf<ICRC3.BlockType>({ block_type = "1burn"; url = "" }, supportedBlocks, blockequal) == null) {
      supportedBlocks.add({
        block_type = "1burn";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3";
      });
    };

    icrc3Class.update_supported_blocks(Buffer.toArray(supportedBlocks));
  };

  let icrc3 = ICRC3.Init<system>({
    manager = manager;
    initialState = icrc3_migration_state_new;
    args = ?icrc3_args;
    pullEnvironment = ?get_icrc3_environment;
    onInitialize = ?(
      func(newClass : ICRC3.ICRC3) : async* () {
        ensure_block_types(newClass);
      }
    );
    onStorageChange = func(state : ICRC3.State) {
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
    icrc1().metadata();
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
  /// 2. BUY Tax: DEXes send 95% to user, 5% to treasury (deducted from transfer)
  /// 3. SELL Tax: Users pay 105% (100% to pool + 5% additional to treasury)
  /// 4. Tax Exemption: Indexer account transfers skip tax (internal operations)
  ///
  /// SECURITY:
  /// - Only registered DEXes can perform canister-to-canister transfers
  /// - Regular users (non-canisters) can always transfer normally
  /// - Bots/unregistered canisters are blocked immediately
  ///
  /// TAX LOGIC:
  /// - BUY (DEX → User): User receives 95%, treasury gets 5% (deducted)
  /// - SELL (User → DEX): User pays 105% (100% + 5% additional)
  /// - Indexer account: Tax exempt for internal operations
  /// - Treasury not set → NO tax for anyone
  ///
  /// @param args Transfer arguments (to, amount, memo, etc.)
  /// @param caller The principal making the transfer call
  /// @return Transfer result with transaction index
  public shared ({ caller }) func icrc1_transfer(args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    // Validate recipient memo using the ledger's configured limit before any tax transfer
    switch (icrc1().testMemo(args.memo)) {
      case (null) return #Err(#GenericError { message = "Memo exceeds maximum length"; error_code = 10 });
      case (?_) {};
    };

    prune_completed_transfers();

    // Check completed and partial taxed-transfer deduplication before policy/balance checks.
    // Partial payments remain recoverable even after the request's timestamp expires.
    let topOpKey = taxed_op_key(caller, args);
    switch (topOpKey) {
      case (?k) {
        switch (taxed_tx_dedup.get(k)) {
          case (?dupIdx) return #Err(#Duplicate { duplicate_of = dupIdx });
          case (null) {};
        };
        switch (taxed_tx_partial.get(k)) {
          case (?remainingAmount) {
            let remArgs : ICRC1.TransferArgs = {
              to = args.to;
              amount = remainingAmount;
              fee = null;
              memo = args.memo;
              from_subaccount = args.from_subaccount;
              created_at_time = null;
            };
            let remResult = switch (await* icrc1().transfer_tokens(caller, remArgs, false, null)) {
              case (#trappable(val)) val;
              case (#awaited(val)) val;
              case (#err(#trappable(err))) return #Err(#GenericError { message = "User transfer failed: " # err; error_code = 8 });
              case (#err(#awaited(err))) return #Err(#GenericError { message = "User transfer failed: " # err; error_code = 8 });
            };
            switch (remResult) {
              case (#Ok(txIdx)) {
                ignore taxed_tx_partial.remove(k);
                switch (args.created_at_time) {
                  case (?timestamp) record_completed_transfer(k, timestamp, txIdx);
                  case (null) {};
                };
              };
              case (#Err(_)) {};
            };
            return remResult;
          };
          case (null) {};
        };
      };
      case (null) {};
    };

    switch (args.created_at_time) {
      case (?timestamp) {
        if (timestamp < taxed_tx_expired_before) return #Err(#TooOld);
      };
      case (null) {};
    };
    switch (icrc1().testCreatedAt(args.created_at_time)) {
      case (#Err(#TooOld)) return #Err(#TooOld);
      case (#Err(#InTheFuture(ledgerTime))) return #Err(#CreatedInFuture { ledger_time = ledgerTime });
      case (#ok(_)) {};
    };

    // STEP 1: Bot Blocking - Block canister callers that are not registered DEXes
    if (is_launch_phase) {
      // If caller is canister must be registered DEX
      if (is_canister_principal(caller) and not is_registered_dex(caller)) {
        // D.trap("Transfer not permitted");
        return #Err(#GenericError { message = "Public trading is not live yet. Initial liquidity is currently being seeded. Please wait for the official launch."; error_code = 1 });
      };

      if (not is_canister_principal(caller)) {
        // D.trap("Transfer not permitted")
        return #Err(#GenericError { message = "Public trading is not live yet. Initial liquidity is currently being seeded. Please wait for the official launch."; error_code = 2 });
      };
    } else {
      if (bot_blocking_enabled and is_canister_principal(caller) and not is_registered_dex(caller)) {
        // D.trap("Transfer not permitted")
        return #Err(#GenericError { message = "Direct canister transfers are restricted"; error_code = 3 });
      };
    };

    // STEP 2: BUY-SIDE TAX - When registered DEX transfers (pool → user) and not fee_exempt during launch (DEX → user)
    if (is_registered_dex(caller) and treasury_account != null and not is_fee_exempt(args.to.owner)) {
      // Check if this transfer should skip tax (indexer account involved)
      if (should_skip_tax_for_dex_transfer(args, caller)) {
        return await plain_transfer(caller, args);
      };

      // Check if recipient is also a DEX or the caller itself (internal operations)
      // Only tax when transferring to actual user accounts, not DEX-to-DEX transfers
      if (is_registered_dex(args.to.owner) or args.to.owner == caller) {
        return await plain_transfer(caller, args);
      };

      // Get transfer fee
      let transfer_fee = icrc1().fee();

      // Calculate tax (5% of gross) - deducted from transfer amount
      let tax_gross = calculate_tax(args.amount);

      // Calculate tax_net to determine if we'll actually collect tax
      let tax_net = if (tax_gross > transfer_fee) {
        tax_gross - transfer_fee;
      } else {
        0;
      };

      // User gets 95% of the amount (if tax is collected)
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

      // Check minimum amount requirement
      if (user_net == 0 and tax_net == 0) {
        return #Err(#GenericError { message = "Transfer amount too small - both user and tax transfers would be zero"; error_code = 4 });
      };

      // Get treasury account
      let treasury = switch (treasury_account) {
        case (?acc) acc;
        case (null) return #Err(#GenericError { message = "Treasury not set"; error_code = 5 });
      };

      // Execute tax transfer if tax_net > 0
      if (tax_net > 0) {
        let tax_transfer_args : ICRC1.TransferArgs = {
          to = treasury;
          amount = tax_net;
          fee = null;
          memo = Memos.taxBuy();
          from_subaccount = args.from_subaccount;
          // Set to null to let the network assign a unique timestamp, avoiding duplicate transaction errors.
          created_at_time = null;
        };

        let _tax_result = switch (await* icrc1().transfer_tokens(caller, tax_transfer_args, false, null)) {
          case (#trappable(index)) index;
          case (#awaited(index)) index;
          case (#err(#trappable(err))) return #Err(#GenericError { message = "Tax transfer failed: " # err; error_code = 7 });
          case (#err(#awaited(err))) return #Err(#GenericError { message = "Tax transfer failed: " # err; error_code = 7 });
        };
        switch (_tax_result) {
          case (#Ok(_)) {
            switch (topOpKey) {
              case (?k) taxed_tx_partial.put(k, user_net);
              case (null) {};
            };
          };
          case (#Err(err)) return #Err(err);
        };
      };

      // Transfer to user (95% after deduction)
      let user_transfer_args : ICRC1.TransferArgs = {
        to = args.to;
        amount = user_net;
        fee = null;
        memo = args.memo;
        from_subaccount = args.from_subaccount;
        created_at_time = null;
      };

      // Execute user transfer
      let user_result = switch (await* icrc1().transfer_tokens(caller, user_transfer_args, false, null)) {
        case (#trappable(val)) val;
        case (#awaited(val)) val;
        case (#err(#trappable(err))) return #Err(#GenericError { message = "User transfer failed: " # err; error_code = 8 });
        case (#err(#awaited(err))) return #Err(#GenericError { message = "User transfer failed: " # err; error_code = 8 });
      };

      switch (topOpKey, args.created_at_time, user_result) {
        case (?k, ?timestamp, #Ok(txIdx)) {
          ignore taxed_tx_partial.remove(k);
          record_completed_transfer(k, timestamp, txIdx);
        };
        case (_, _, _) {};
      };

      return user_result;
    }
    // STEP 3: SELL-SIDE TAX - When user transfers TO a DEX (user → pool)
    else if (not is_registered_dex(caller) and is_registered_dex(args.to.owner) and treasury_account != null and not is_fee_exempt(caller)) {
      // User pays ADDITIONAL 5% tax on top of transfer amount when selling to DEX
      let transfer_fee = icrc1().fee();
      let tax_amount = calculate_tax(args.amount);
      let total_fees = 2 * transfer_fee;
      let total_balance_needed = args.amount + tax_amount + total_fees;
      // Verify caller has sufficient balance
      let caller_account = {
        owner = caller;
        subaccount = args.from_subaccount;
      };
      let caller_balance = icrc1().balance_of(caller_account);
      // max amount user can sell = (balance - fees) * 100 / 105
      // because: amount + 5% * amount + fees <= balance  =>  amount * 105/100 <= balance - fees
      let max_sell_amount = if (caller_balance > total_fees) {
        (caller_balance - total_fees) * 100 / 105;
      } else { 0 };

      if (caller_balance < total_balance_needed) {
        D.print(
          "[SELL] Rejected: caller=" # Principal.toText(caller)
          # " | balance=" # Nat.toText(caller_balance)
          # " | needed=" # Nat.toText(total_balance_needed)
          # " | max_sell=" # Nat.toText(max_sell_amount)
        );
        let max_sell_whole = max_sell_amount / 100_000_000;
        let max_sell_frac = max_sell_amount % 100_000_000;
        // Pad the fraction to 8 digits so 0.05 prints as 0.05000000, not 0.5000000
        let fracText = Nat.toText(max_sell_frac);
        var pad = "";
        var digits = fracText.size();
        while (digits < 8) { pad #= "0"; digits += 1 };
        let max_sell_text = Nat.toText(max_sell_whole) # "." # pad # fracText;
        return #Err(
          #GenericError {
            message = "Sell amount too high: a 5% tax is added on top. " #
            "Max you can sell: " # max_sell_text # " ICG";
            error_code = 6;
          }
        );
      };

      let treasury = switch (treasury_account) {
        case (?acc) acc;
        case (null) return #Err(#GenericError { message = "Treasury not set"; error_code = 5 });
      };

      // FIX: Transfer tax to treasury FIRST to ensure fees are fully collected before distributing funds.
      let tax_transfer_args : ICRC1.TransferArgs = {
        to = treasury;
        amount = tax_amount;
        fee = null;
        memo = Memos.taxSell();
        from_subaccount = args.from_subaccount;
        // Set to null to let the network assign a unique timestamp, avoiding duplicate transaction errors.
        created_at_time = null;
      };

      let _tax_result = switch (await* icrc1().transfer_tokens(caller, tax_transfer_args, false, null)) {
        case (#trappable(val)) val;
        case (#awaited(val)) val;
        case (#err(#trappable(err))) return #Err(#GenericError { message = "Failed to transfer tax: " # err; error_code = 7 });
        case (#err(#awaited(err))) return #Err(#GenericError { message = "Failed to transfer tax: " # err; error_code = 7 });
      };
      switch (_tax_result) {
        case (#Ok(_)) {
          switch (topOpKey) {
            case (?k) taxed_tx_partial.put(k, args.amount);
            case (null) {};
          };
        };
        case (#Err(err)) return #Err(err);
      };

      // Transfer full amount to recipient
      let recipient_transfer_args : ICRC1.TransferArgs = {
        to = args.to;
        amount = args.amount;
        fee = null;
        memo = args.memo;
        from_subaccount = args.from_subaccount;
        // Set to null to let the network assign a unique timestamp, avoiding duplicate transaction errors.
        created_at_time = null;
      };

      let recipient_result = switch (await* icrc1().transfer_tokens(caller, recipient_transfer_args, false, null)) {
        case (#trappable(val)) val;
        case (#awaited(val)) val;
        case (#err(#trappable(err))) return #Err(#GenericError { message = "User transfer failed: " # err; error_code = 8 });
        case (#err(#awaited(err))) return #Err(#GenericError { message = "User transfer failed: " # err; error_code = 8 });
      };

      switch (topOpKey, args.created_at_time, recipient_result) {
        case (?k, ?timestamp, #Ok(txIdx)) {
          ignore taxed_tx_partial.remove(k);
          record_completed_transfer(k, timestamp, txIdx);
        };
        case (_, _, _) {};
      };

      return recipient_result;
    } else {
      // STEP 4: No tax - Treasury not set or other conditions
      // Return recipient transfer result instead of tax result
      return await plain_transfer(caller, args);
    };
  };

  stable var upgradeError = "";
  stable var upgradeComplete = false;

  public query ({caller}) func getUpgradeError() : async Text {
    if(caller != owner){ D.trap("Unauthorized")};
    return upgradeError;
  };

  public shared ({ caller }) func upgradeArchive(bOverride : Bool) : async () {
    if(caller != owner){ D.trap("Unauthorized")};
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
    if(caller != owner){ D.trap("Unauthorized")};
    
      for (archive in Map.keys(icrc3().get_state().archives)){
        switch(icrc3().get_state().constants.archiveProperties.archiveControllers){
          case(?val){
            let final_list = switch(val){
              case(?list){
                // Use Buffer to collect unique controllers
                let buffer = Buffer.Buffer<Principal>(list.size() + 2);
                // Add existing controllers
                for (ctrl in list.vals()) {
                  buffer.add(ctrl);
                };
                // Add this canister and owner if not already present
                var hasThis = false;
                var hasOwner = false;
                for (ctrl in list.vals()) {
                  if (ctrl == Principal.fromActor(this)) { hasThis := true };
                  if (ctrl == owner) { hasOwner := true };
                };
                if (not hasThis) { buffer.add(Principal.fromActor(this)) };
                if (not hasOwner) { buffer.add(owner) };
                ?Buffer.toArray(buffer);
              };
              case(null){
                ?[Principal.fromActor(this), owner];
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
    switch (await* icrc1().burn_tokens(caller, args, false)) {
      case (#trappable(val)) val;
      case (#awaited(val)) val;
      case (#err(#trappable(err))) return #Err(#GenericError { message = "Failed to burn tokens: " # err; error_code = 10 });
      case (#err(#awaited(err))) return #Err(#GenericError { message = "Failed to burn tokens: " # err; error_code = 10 });
    };
  };

  public query func icrc3_get_blocks(args: ICRC3.GetBlocksArgs) : async ICRC3.GetBlocksResult{
    return icrc3().get_blocks(args);
  };

  public query func get_transactions(args: { start : Nat; length : Nat }) : async ICRC3Legacy.GetTransactionsResponse {

    let results = icrc3().get_blocks_legacy(args);
    return {
      first_index = results.first_index;
      log_length = results.log_length;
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
    if (caller != owner) { D.trap("Batch transfers are restricted to the contract owner only.") };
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
    // Note: minting_account address remains as originally set (by design).
    // Ownership transfer only affects administrative access control.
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
    if (caller != owner) {
      D.trap("Unauthorized");
    };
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
    if (caller != owner) { D.trap("Unauthorized") };
    Map.delete(dex_registry_map, Map.phash, dex_principal);
    return true;
  };

  /// Enables or disables bot blocking for canister transfers.
  /// When disabled, any canister can transfer tokens (useful for pool creation).
  /// When enabled, only registered DEXes can transfer.
  ///
  /// @param enabled true to enable bot blocking, false to disable
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_set_bot_blocking(enabled : Bool) : async Bool {
    if (caller != owner) {
      D.trap("Unauthorized");
    };
    bot_blocking_enabled := enabled;
    if (is_launch_phase) {
      is_launch_phase := false; // End launch phase after first call to set bot blocking
    };
    return true;
  };

  /// Returns the current bot blocking status.
  /// @return true if bot blocking is enabled, false otherwise
  public query func get_bot_blocking_status() : async (Bool, Bool) {
    return (bot_blocking_enabled, is_launch_phase);
  };

  /// Set the launch countdown target timestamp
  /// @param target_ts The target launch timestamp in milliseconds
  public shared ({ caller }) func admin_set_launch_timer(target_ts : Int) : async Bool {
    if (caller != owner) {
      D.trap("Unauthorized");
    };
    launch_timestamp := target_ts;
    return true;
  };

  /// Returns the launch timestamp. While the launch phase is still active after the
  /// target time, the countdown is extended in 1-minute increments.
  public query func get_launch_timestamp() : async Int {
    let now_ms : Int = Time.now() / 1_000_000;

    if (now_ms >= launch_timestamp and is_launch_phase and launch_timestamp != 0) {
      let elapsed = now_ms - launch_timestamp;
      let minutes_to_add = (elapsed / 60_000) + 1;

      return launch_timestamp + (minutes_to_add * 60_000);
    } else {
      return launch_timestamp;
    };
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
    // [SECURITY FIX]: Prevent Spoofing - Ensure the assigned indexer is strictly a Canister, not a normal user.
    if (not is_canister_principal(account.owner)) {
      D.trap("Security Error: Indexer account owner must be a Canister, not a normal user identity.");
    };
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
  public query func is_registered_dex_public(principal : Principal) : async Bool {
    is_registered_dex(principal);
  };

  /// Returns all registered DEX pool principals.
  public query ({ caller }) func get_registered_dexes() : async [Principal] {
    if (caller != owner) { D.trap("Unauthorized") };
    Iter.toArray(Map.keys(dex_registry_map));
  };

  // ============================================================================
  // === CONFIGURATION QUERY ===
  // ============================================================================

  /// Returns all taxation and system configuration in a single call.
  /// This is the primary way to check the current system configuration.
  ///
  /// @return Record containing:
  ///   - dexes: Array of all registered DEX principal IDs
  ///   - indexer_account: The indexer account (if set) for tax exemption
  ///   - treasury_account: The treasury account (if set) that receives tax
  ///   - tax_rate: The current tax rate (e.g., 5 for 5%)
  public query ({ caller }) func get_tax_config() : async {
    dexes : [Principal];
    indexer_account : ?ICRC1.Account;
    treasury_account : ?ICRC1.Account;
    tax_rate : Nat; // 5 (represents 5%)
  } {
    if (caller != owner) { D.trap("Unauthorized") };
    {
      dexes = Iter.toArray(Map.keys(dex_registry_map));
      indexer_account = indexer_account;
      treasury_account = treasury_account;
      tax_rate = 5;
    };
  };

  /// Calculates how much balance is needed to transfer a specific amount with 5% tax.
  /// Tax is ADDITIONAL (not deducted from transfer amount).
  /// Example: To transfer 100 ICG to pool, you need 100 + 5 (tax) + 2*fee total
  /// The pool will receive EXACTLY 100 ICG (matching the transfer amount parameter).
  public query func calculate_net_amount_after_tax(transfer_amount : Nat) : async {
    tax_amount : Nat;
    fee_amount : Nat;
    recipient_receives : Nat; // What the recipient (pool) gets
    total_balance_needed : Nat; // What you need in your balance
  } {
    let transfer_fee = icrc1().fee();
    let tax_amount = calculate_tax(transfer_amount); // 5% of transfer amount
    let total_fees = 2 * transfer_fee; // Two transfers: to recipient + to treasury
    let total_balance_needed = transfer_amount + tax_amount + total_fees;

    {
      tax_amount = tax_amount;
      fee_amount = total_fees;
      recipient_receives = transfer_amount; // Recipient gets FULL amount (no deduction)
      total_balance_needed = total_balance_needed; // What you need in balance
    };
  };

  /// Admin: Set or replace the full list of fee-exempt accounts (sorted for binary search)
  public shared ({ caller }) func admin_set_fee_exempt_accounts(accounts : [Principal]) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    fee_exempt_accounts := Array.sort<Principal>(accounts, Principal.compare);
    return true;
  };

  /// Admin: Add a single account to the fee-exempt list
  public shared ({ caller }) func admin_add_fee_exempt_account(account : Principal) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    if (not is_in_fee_exempt_list(account)) {
      fee_exempt_accounts := Array.sort<Principal>(
        Array.append<Principal>(fee_exempt_accounts, [account]),
        Principal.compare
      );
    };
    return true;
  };

  /// Admin: Remove an account from fee-exempt list
  public shared ({ caller }) func admin_remove_fee_exempt_account(account : Principal) : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    fee_exempt_accounts := Array.filter<Principal>(fee_exempt_accounts, func(p) { p != account });
    return true;
  };

  /// Admin: Get the list of fee-exempt accounts
  public query ({ caller }) func get_fee_exempt_accounts() : async [Principal] {
    if (caller != owner) { D.trap("Unauthorized") };
    return fee_exempt_accounts;
  };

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
    if (caller != owner) { D.trap("Unauthorized") };
    treasury_account := ?account;
    return true;
  };

  /// Removes the treasury account, disabling tax collection.
  /// After removal, swaps will proceed without tax (plain transfers).
  /// @param caller Must be the owner
  /// @return true if successful
  public shared ({ caller }) func admin_remove_treasury() : async Bool {
    if (caller != owner) { D.trap("Unauthorized") };
    treasury_account := null;
    return true;
  };

  public shared ({ caller }) func admin_update_icrc1(requests : [ICRC1.UpdateLedgerInfoRequest]) : async [Bool] {
    if (caller != owner) { D.trap("Unauthorized") };
    return icrc1().update_ledger_info(requests);
  };

  public shared ({ caller }) func admin_update_icrc4(requests : [ICRC4.UpdateLedgerInfoRequest]) : async [Bool] {
    if (caller != owner) { D.trap("Unauthorized") };
    return icrc4().update_ledger_info(requests);
  };

  /* /// Uncomment this code to establish have icrc1 notify you when a transaction has occured.
  private func transfer_listener(trx: ICRC1.Transaction, trxid: Nat) : () {

  }; */

  public shared (msg) func admin_init() : async () {
    //can only be called once
    if (msg.caller != owner) { D.trap("Unauthorized") };

    //ensure metadata has been registered
    ignore icrc1().metadata();
    ignore icrc4().metadata();
    ignore icrc3().stats();

    //uncomment the following line to register the transfer_listener
    //icrc1().register_token_transferred_listener<system>("my_namespace", transfer_listener);
  };

  // Deposit cycles into this canister.
  public shared func deposit_cycles() : async () {
    let amount = ExperimentalCycles.available();
    let accepted = ExperimentalCycles.accept<system>(amount);
    assert (accepted == amount);
  };

  // Get current cycle balance of this canister
  public query func get_cycles_balance() : async Nat {
    ExperimentalCycles.balance();
  };

  system func preupgrade() {
    prune_completed_transfers();
    taxed_tx_dedup_entries := Iter.toArray(taxed_tx_dedup.entries());
    taxed_tx_partial_entries := Iter.toArray(taxed_tx_partial.entries());
  };

  system func postupgrade() {
    prune_completed_transfers();
    for ((k, v) in taxed_tx_dedup_entries.vals()) {
      switch (completed_transfer_timestamp(k)) {
        case (?timestamp) record_completed_transfer(k, timestamp, v);
        case (null) {}; // Malformed historical keys cannot match a generated request key.
      };
    };
    for ((k, v) in taxed_tx_partial_entries.vals()) {
      taxed_tx_partial.put(k, v);
    };
    taxed_tx_dedup_entries := [];
    taxed_tx_partial_entries := [];
    //re wire up the listener after upgrade
    //uncomment the following line to register the transfer_listener
    //icrc1().register_token_transferred_listener("my_namespace", transfer_listener);

    //uncomment the following line to register the transfer_listener
    //icrc2().register_transfer_from_listener("my_namespace", transfer_from_listener);
  };

};
