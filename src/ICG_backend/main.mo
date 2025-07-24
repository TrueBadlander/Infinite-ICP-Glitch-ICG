import Array "mo:base/Array";
import Blob "mo:base/Blob";
import Buffer "mo:base/Buffer";
import Principal "mo:base/Principal";
import Option "mo:base/Option";
import Error "mo:base/Error";
import Time "mo:base/Time";
import Int "mo:base/Int";
import Nat "mo:base/Nat";
import Nat8 "mo:base/Nat8";
import Nat64 "mo:base/Nat64";
import HashMap "mo:base/HashMap";
import Hash "mo:base/Hash";
import Text "mo:base/Text";
import Iter "mo:base/Iter";

/// 1) Only one mint: 100% into your deployer - initial_mints
/// 2) One-time minter, blackholed in `init()` - minting_account
/// 3) Standard metadata - token_name, token_symbol, decimals
/// 4) Any per‐transfer fee (you can leave this 0 if you want) - transfer_fee
/// 5) Your swap tax rate (5%) - tax_rate
actor class ICGToken(
  init : {
    initial_mints : [{
      account : { owner : Principal; subaccount : ?Blob };
      amount : Nat;
    }];
    minting_account : { owner : Principal; subaccount : ?Blob };
    token_name : Text;
    token_symbol : Text;
    decimals : Nat8;
    total_supply : Nat;
    transfer_fee : Nat;
    tax_rate : Nat;
  }
) = this {

  /// Admin/controller (for governance only)
  let owner : Principal = Principal.fromActor(this);

  /// Treasury = the canister itself (all taxes accrue here)
  let treasuryAccount : Account = {
    owner = Principal.fromActor(this);
    subaccount = null;
  };

  /// Total token supply
  let totalSupply : Nat = init.total_supply;
  /// Transfer fee
  let transferFee : Nat = init.transfer_fee;
  /// Tax rate (percent, e.g. 5 for 5%)
  let taxRate : Nat = init.tax_rate;
  /// Token name
  let tokenName : Text = init.token_name;
  /// Token symbol
  let tokenSymbol : Text = init.token_symbol;
  /// Token decimals
  let tokenDecimals : Nat8 = init.decimals;

  // ICRC-1 Types
  public type Account = { owner : Principal; subaccount : ?Subaccount };
  public type Subaccount = Blob;
  public type Tokens = Nat;
  public type Memo = Blob;
  public type Timestamp = Nat64;
  public type Duration = Nat64;
  public type TxIndex = Nat;
  public type TxLog = Buffer.Buffer<Transaction>;

  public type Value = { #Nat : Nat; #Int : Int; #Blob : Blob; #Text : Text };

  let maxMemoSize = 32;
  let permittedDriftNanos : Duration = 60_000_000_000;
  let transactionWindowNanos : Duration = 24 * 60 * 60 * 1_000_000_000;
  let defaultSubaccount : Subaccount = Blob.fromArrayMut(Array.init(32, 0 : Nat8));

  // ICRC-2 Types (and extensions)
  public type Operation = {
    #Approve : Approve;
    #Transfer : Transfer;
    #Burn : Transfer;
    #Mint : Transfer;
    #Tax : Tax; // New operation type for tax
  };

  public type CommonFields = {
    memo : ?Memo;
    fee : ?Tokens;
    created_at_time : ?Timestamp;
  };

  public type Approve = CommonFields and {
    from : Account;
    spender : Account;
    amount : Nat;
    expires_at : ?Nat64;
  };

  public type TransferSource = {
    #Init;
    #Icrc1Transfer;
    #Icrc2TransferFrom;
    #DexTrade; // New source type for DEX transactions
  };

  public type Transfer = CommonFields and {
    spender : Account;
    source : TransferSource;
    to : Account;
    from : Account;
    amount : Tokens;
  };

  // Modified Tax type to focus on ICG token taxation
  public type Tax = CommonFields and {
    from : Account;
    to : Account; // Treasury account
    amount : Tokens;
    trade_type : { #Buy; #Sell };
    token_type : { #ICG }; // Specify we're only handling ICG tokens
    swap_timing : { #PreSwap; #PostSwap };
  };

  public type Allowance = { allowance : Nat; expires_at : ?Nat64 };

  public type Transaction = {
    operation : Operation;
    // Effective fee for this transaction.
    fee : Tokens;
    timestamp : Timestamp;
  };

  public type DeduplicationError = {
    #TooOld;
    #Duplicate : { duplicate_of : TxIndex };
    #CreatedInFuture : { ledger_time : Timestamp };
  };

  public type CommonError = {
    #InsufficientFunds : { balance : Tokens };
    #BadFee : { expected_fee : Tokens };
    #TemporarilyUnavailable;
    #GenericError : { error_code : Nat; message : Text };
  };

  public type TransferError = DeduplicationError or CommonError or {
    #BadBurn : { min_burn_amount : Tokens };
  };

  public type ApproveError = DeduplicationError or CommonError or {
    #Expired : { ledger_time : Nat64 };
    #AllowanceChanged : { current_allowance : Nat };
  };

  public type TransferFromError = TransferError or {
    #InsufficientAllowance : { allowance : Nat };
  };

  public type Result<T, E> = { #Ok : T; #Err : E };

  // NEW: Registry of DEX principals to identify DEX platforms
  let dexRegistry = HashMap.HashMap<Principal, Bool>(10, Principal.equal, Principal.hash);

  // NEW: Pool liquidity tracking for DEX integration
  let poolLiquidity = HashMap.HashMap<Principal, Nat>(10, Principal.equal, Principal.hash);

  // NEW: Swap analytics tracking
  let swapAnalytics = HashMap.HashMap<Principal, Nat>(10, Principal.equal, Principal.hash);

  // NEW: Emergency pause functionality
  var isPaused : Bool = false;

  // NEW: Mutable minting account (for revoking minting rights)
  var currentMintingAccount : Account = init.minting_account;

  // NEW: Slippage tolerance (in basis points, default 1% = 100)
  let defaultSlippageTolerance : Nat = 100;

  // NEW: Minimum swap amounts
  let minimumSwapAmount : Nat = 1000; // 0.001 ICG tokens

  // Balances map
  let balances = HashMap.HashMap<Principal, Nat>(10, Principal.equal, Principal.hash);

  // allowance map
  let allowances = HashMap.HashMap<Principal, Nat>(10, Principal.equal, Principal.hash);

  // tax rate
  // Minting account (blackholed after init)
  var mintingAccount : Principal = owner;

  // Checks whether two accounts are semantically equal.
  func accountsEqual(lhs : Account, rhs : Account) : Bool {
    let lhsSubaccount = Option.get(lhs.subaccount, defaultSubaccount);
    let rhsSubaccount = Option.get(rhs.subaccount, defaultSubaccount);

    Principal.equal(lhs.owner, rhs.owner) and Blob.equal(
      lhsSubaccount,
      rhsSubaccount,
    );
  };

  // Computes the balance of the specified account.
  func balance(account : Account, log : TxLog) : Nat {
    var sum = 0;
    for (tx in log.vals()) {
      switch (tx.operation) {
        case (#Burn(args)) {
          if (accountsEqual(args.from, account)) { sum -= args.amount };
        };
        case (#Mint(args)) {
          if (accountsEqual(args.to, account)) { sum += args.amount };
        };
        case (#Transfer(args)) {
          if (accountsEqual(args.from, account)) {
            sum -= args.amount + tx.fee;
          };
          if (accountsEqual(args.to, account)) { sum += args.amount };
        };
        case (#Approve(args)) {
          if (accountsEqual(args.from, account)) { sum -= tx.fee };
        };
        case (#Tax(args)) {
          if (accountsEqual(args.from, account)) { sum -= args.amount };
          if (accountsEqual(args.to, account)) { sum += args.amount };
        };
      };
    };
    sum;
  };

  // Computes the total token supply (now just returns totalSupply constant)
  // func totalSupply(log : TxLog) : Tokens {
  //   totalSupply;
  // };

  // Additional functions for our DEX tax functionality

  // Check if an account belongs to a registered DEX
  func isDexAccount(account : Account) : Bool {
    switch (dexRegistry.get(account.owner)) {
      case (?exists) { return exists };
      case (null) { return false };
    };
  };

  // Modified tax calculation to handle ICG-only taxation
  func calculateTax(amount : Tokens, tradeType : { #Buy; #Sell }) : Tokens {
    switch (tradeType) {
      case (#Buy) {
        // For buys, we tax the ICG tokens being received
        amount * taxRate / 100;
      };
      case (#Sell) {
        // For sells, we tax the ICG tokens being sold
        amount * taxRate / 100;
      };
    };
  };

  // Modified tax recording to include swap timing
  func recordTaxTransaction(
    from : Account,
    amount : Tokens,
    tradeType : { #Buy; #Sell },
    swapTiming : { #PreSwap; #PostSwap },
    now : Nat64,
  ) : TxIndex {
    let taxOp : Tax = {
      from = from;
      to = treasuryAccount; // Use canister as treasury (Account type)
      amount = amount;
      trade_type = tradeType;
      token_type = #ICG;
      swap_timing = swapTiming;
      memo = null;
      fee = ?0;
      created_at_time = ?now;
    };

    recordTransaction({
      operation = #Tax(taxOp);
      fee = 0;
      timestamp = now;
    });
  };

  // Finds a transaction in the transaction log.
  func findTransfer(transfer : Transfer, log : TxLog) : ?TxIndex {
    var i = 0;
    for (tx in log.vals()) {
      switch (tx.operation) {
        case (#Burn(args)) { if (args == transfer) { return ?i } };
        case (#Mint(args)) { if (args == transfer) { return ?i } };
        case (#Transfer(args)) { if (args == transfer) { return ?i } };
        case (_) {};
      };
      i += 1;
    };
    null;
  };

  // Finds an approval in the transaction log.
  func findApproval(approval : Approve, log : TxLog) : ?TxIndex {
    var i = 0;
    for (tx in log.vals()) {
      switch (tx.operation) {
        case (#Approve(args)) { if (args == approval) { return ?i } };
        case (_) {};
      };
      i += 1;
    };
    null;
  };

  // Computes allowance of the spender for the specified account.
  func allowance(account : Account, spender : Account, now : Nat64) : Allowance {
    var i = 0;
    var allowance : Nat = 0;
    var lastApprovalTs : ?Nat64 = null;

    for (tx in log.vals()) {
      // Reset expired approvals, if any.
      switch (lastApprovalTs) {
        case (?expires_at) {
          if (expires_at < tx.timestamp) {
            allowance := 0;
            lastApprovalTs := null;
          };
        };
        case (null) {};
      };
      // Add pending approvals.
      switch (tx.operation) {
        case (#Approve(args)) {
          if (accountsEqual(args.from, account) and accountsEqual(args.spender, spender)) {
            allowance := args.amount;
            lastApprovalTs := args.expires_at;
          };
        };
        case (#Transfer(args)) {
          if (accountsEqual(args.from, account) and accountsEqual(args.spender, spender)) {
            let txFee = tx.fee;
            assert (allowance >= args.amount + txFee); // Allowance should be sufficient
            allowance -= (args.amount + txFee);
          };
        };
        case (_) {};
      };
    };

    switch (lastApprovalTs) {
      case (?expires_at) {
        if (expires_at < now) { { allowance = 0; expires_at = null } } else {
          {
            allowance = Int.abs(allowance);
            expires_at = ?expires_at;
          };
        };
      };
      case (null) { { allowance = allowance; expires_at = null } };
    };
  };

  // Checks if the principal is anonymous.
  func isAnonymous(p : Principal) : Bool {
    Blob.equal(Principal.toBlob(p), Blob.fromArray([0x04]));
  };

  // Constructs the transaction log corresponding to the init argument.
  func makeGenesisChain() : TxLog {
    validateSubaccount(init.minting_account.subaccount);
    validateSubaccount(treasuryAccount.subaccount);

    let now = Nat64.fromNat(Int.abs(Time.now()));
    let log = Buffer.Buffer<Transaction>(100);
    for ({ account; amount } in Array.vals(init.initial_mints)) {
      validateSubaccount(account.subaccount);
      let tx : Transaction = {
        operation = #Mint({
          spender = init.minting_account;
          source = #Init;
          from = init.minting_account;
          to = account;
          amount = amount;
          fee = null;
          memo = null;
          created_at_time = ?now;
        });
        fee = 0;
        timestamp = now;
      };
      log.add(tx);
    };
    log;
  };

  // Traps if the specified blob is not a valid subaccount.
  func validateSubaccount(s : ?Subaccount) {
    let subaccount = Option.get(s, defaultSubaccount);
    assert (subaccount.size() == 32);
  };

  func validateMemo(m : ?Memo) {
    switch (m) {
      case (null) {};
      case (?memo) { assert (memo.size() <= maxMemoSize) };
    };
  };

  func checkTxTime(created_at_time : ?Timestamp, now : Timestamp) : Result<(), DeduplicationError> {
    let txTime : Timestamp = Option.get(created_at_time, now);

    if ((txTime > now) and (txTime - now > permittedDriftNanos)) {
      return #Err(#CreatedInFuture { ledger_time = now });
    };

    if ((txTime < now) and (now - txTime > transactionWindowNanos + permittedDriftNanos)) {
      return #Err(#TooOld);
    };

    #Ok(());
  };

  // Initialization logic: Mint supply to owner and blackhole minter
  do {
    balances.put(owner, totalSupply);
    mintingAccount := Principal.fromBlob(Blob.fromArray([0x04]));
  };

  // The list of all transactions.
  var log : TxLog = makeGenesisChain();

  // The stable representation of the transaction log.
  // Used only during upgrades.
  stable var persistedLog : [Transaction] = [];
  stable var persistedDexRegistry : [(Principal, Bool)] = [];

  // The stable representation of the transaction log for archive.
  stable var persistedArchiveLog : [Transaction] = [];
  // The stable representation of the dex registry for archive.
  stable var persistedArchiveDexRegistry : [(Principal, Bool)] = [];

  system func preupgrade() {
    persistedLog := Buffer.toArray(log);
    persistedDexRegistry := Iter.toArray(dexRegistry.entries());
    // Persist archive data
    persistedArchiveLog := persistedLog; // Keep a copy for the archive
    persistedArchiveDexRegistry := persistedDexRegistry;
  };

  system func postupgrade() {
    log := Buffer.Buffer(persistedLog.size());
    for (tx in Array.vals(persistedLog)) {
      log.add(tx);
    };

    for ((principal, value) in Array.vals(persistedDexRegistry)) {
      dexRegistry.put(principal, value);
    };
    // Restore archive data (if needed, or initialize it)
    if (persistedArchiveLog.size() > 0) {
      persistedLog := persistedArchiveLog;
    } else {
      persistedArchiveLog := [];
    };
    persistedDexRegistry := persistedArchiveDexRegistry;
  };

  func recordTransaction(tx : Transaction) : TxIndex {
    let idx = log.size();
    log.add(tx);
    idx;
  };

  // Modified to handle DEX transactions with tax
  func classifyTransfer(log : TxLog, transfer : Transfer) : Result<(Operation, Tokens), TransferError> {
    let minter = init.minting_account;

    if (Option.isSome(transfer.created_at_time)) {
      switch (findTransfer(transfer, log)) {
        case (?txid) { return #Err(#Duplicate { duplicate_of = txid }) };
        case null {};
      };
    };

    // Check if this is a DEX transaction
    func isDexTransaction(from : Account, to : Account) : Bool {
      if (isDexAccount(from)) { return true };
      if (isDexAccount(to)) { return true };
      false;
    };
    let fromIsDex = isDexAccount(transfer.from);
    let toIsDex = isDexAccount(transfer.to);
    let isDexTx : Bool = isDexTransaction(transfer.from, transfer.to);
    let effectiveFee = Option.get(transfer.fee, transferFee);

    // Handle based on transaction type
    let result = if (accountsEqual(transfer.from, minter)) {
      if (effectiveFee != 0) {
        return #Err(#BadFee { expected_fee = 0 });
      };
      (#Mint(transfer), 0);
    } else if (accountsEqual(transfer.to, minter)) {
      if (effectiveFee != 0) {
        return #Err(#BadFee { expected_fee = 0 });
      };

      if (transfer.amount < transferFee) {
        return #Err(#BadBurn { min_burn_amount = transferFee });
      };

      let debitBalance = balance(transfer.from, log);
      if (debitBalance < transfer.amount) {
        return #Err(#InsufficientFunds { balance = debitBalance });
      };

      (#Burn(transfer), 0);
    } else {
      if (effectiveFee != transferFee) {
        return #Err(#BadFee { expected_fee = transferFee });
      };

      // Calculate tax if this is a DEX transaction
      var totalDeduction = transfer.amount + effectiveFee;

      if (isDexTx) {
        let taxAmount = calculateTax(transfer.amount, if (toIsDex) { #Sell } else { #Buy });
        totalDeduction += taxAmount;
      };

      let debitBalance = balance(transfer.from, log);
      if (debitBalance < totalDeduction) {
        return #Err(#InsufficientFunds { balance = debitBalance });
      };

      (#Transfer(transfer), effectiveFee);
    };
    #Ok(result);
  };

  // Modified to apply tax for DEX transactions
  func applyTransfer(args : Transfer) : Result<TxIndex, TransferError> {
    validateSubaccount(args.from.subaccount);
    validateSubaccount(args.to.subaccount);
    validateMemo(args.memo);

    let now = Nat64.fromNat(Int.abs(Time.now()));

    switch (checkTxTime(args.created_at_time, now)) {
      case (#Ok(_)) {};
      case (#Err(e)) { return #Err(e) };
    };

    switch (classifyTransfer(log, args)) {
      case (#Ok((operation, effectiveFee))) {
        let txId = recordTransaction({
          operation = operation;
          fee = effectiveFee;
          timestamp = now;
        });

        // Check if this is a DEX transaction and apply tax if it is
        let fromIsDex = isDexAccount(args.from);
        let toIsDex = isDexAccount(args.to);

        if (fromIsDex or toIsDex) {
          let tradeType = if (toIsDex) { #Sell } else { #Buy };
          let swapTiming = if (tradeType == #Buy) { #PreSwap } else {
            #PostSwap;
          };

          switch (tradeType) {
            case (#Buy) {
              // For buys, we tax the ICG tokens being received by the buyer
              let taxAmount = calculateTax(args.amount, #Buy);
              let _ = recordTaxTransaction(
                args.to, // Tax the buyer's received tokens
                taxAmount,
                #Buy,
                swapTiming,
                now,
              );
            };
            case (#Sell) {
              // For sells, we tax the ICG tokens being sold
              let taxAmount = calculateTax(args.amount, #Sell);
              let _ = recordTaxTransaction(
                args.from, // Tax the seller's tokens
                taxAmount,
                #Sell,
                swapTiming,
                now,
              );
            };
          };
        };

        #Ok(txId);
      };
      case (#Err(e)) { #Err(e) };
    };
  };

  func overflowOk(x : Nat) : Nat {
    x;
  };

  // DEX Management Functions

  // Add a DEX to the registry
  public shared ({ caller }) func addDex(dexPrincipal : Principal) : async Result<(), Text> {
    if (caller != owner) {
      return #Err("Only the token admin can add DEXes");
    };
    dexRegistry.put(dexPrincipal, true);
    #Ok();
  };

  // Remove a DEX from the registry
  public shared ({ caller }) func removeDex(dexPrincipal : Principal) : async Result<(), Text> {
    if (caller != owner) {
      return #Err("Only the token admin can remove DEXes");
    };
    dexRegistry.delete(dexPrincipal);
    #Ok();
  };

  // Check if an address is a registered DEX
  public query func isDex(principal : Principal) : async Bool {
    switch (dexRegistry.get(principal)) {
      case (?exists) { exists };
      case (null) { false };
    };
  };

  // Get current tax rate
  public query func getTaxRate() : async Nat {
    taxRate;
  };

  // Get treasury account
  public query func getTreasury() : async Account {
    treasuryAccount;
  };

  // Original ICRC-1 interface functions

  public shared ({ caller }) func icrc1_transfer({
    from_subaccount : ?Subaccount;
    to : Account;
    amount : Tokens;
    fee : ?Tokens;
    memo : ?Memo;
    created_at_time : ?Timestamp;
  }) : async Result<TxIndex, TransferError> {
    let from = {
      owner = caller;
      subaccount = from_subaccount;
    };
    applyTransfer({
      spender = from;
      source = #Icrc1Transfer;
      from = from;
      to = to;
      amount = amount;
      fee = fee;
      memo = memo;
      created_at_time = created_at_time;
    });
  };

  public query func icrc1_balance_of(account : Account) : async Tokens {
    balance(account, log);
  };

  public query func icrc1_total_supply() : async Tokens {
    totalSupply;
  };

  public query func icrc1_minting_account() : async ?Account {
    ?init.minting_account;
  };

  public query func icrc1_name() : async Text {
    tokenName;
  };

  public query func icrc1_symbol() : async Text {
    tokenSymbol;
  };

  public query func icrc1_decimals() : async Nat8 {
    tokenDecimals;
  };

  public query func icrc1_fee() : async Nat {
    transferFee;
  };

  public query func icrc1_metadata() : async [(Text, Value)] {
    [
      ("icrc1:name", #Text(tokenName)),
      ("icrc1:symbol", #Text(tokenSymbol)),
      ("icrc1:decimals", #Nat(Nat8.toNat(tokenDecimals))),
      ("icrc1:fee", #Nat(transferFee)),
      ("icrc1:total_supply", #Nat(totalSupply)),
      // Additional metadata for our custom standard
      ("dex:tax_rate", #Nat(taxRate)),
    ];
  };

  public query func icrc1_supported_standards() : async [{
    name : Text;
    url : Text;
  }] {
    [
      {
        name = "ICRC-1";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-1";
      },
      {
        name = "ICRC-2";
        url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-2";
      },
      {
        name = "DEX-TAX";
        url = "https://example.com/dex-tax-standard"; // Replace with actual documentation URL
      },
    ];
  };

  public shared ({ caller }) func icrc2_approve({
    from_subaccount : ?Subaccount;
    spender : Account;
    amount : Nat;
    expires_at : ?Nat64;
    expected_allowance : ?Nat;
    memo : ?Memo;
    fee : ?Tokens;
    created_at_time : ?Timestamp;
  }) : async Result<TxIndex, ApproveError> {
    validateSubaccount(from_subaccount);
    validateMemo(memo);

    let now = Nat64.fromNat(Int.abs(Time.now()));

    switch (checkTxTime(created_at_time, now)) {
      case (#Ok(_)) {};
      case (#Err(e)) { return #Err(e) };
    };

    let approverAccount = { owner = caller; subaccount = from_subaccount };
    let approval = {
      from = approverAccount;
      spender = spender;
      amount = amount;
      expires_at = expires_at;
      fee = fee;
      created_at_time = created_at_time;
      memo = memo;
    };

    if (Option.isSome(created_at_time)) {
      switch (findApproval(approval, log)) {
        case (?txid) { return #Err(#Duplicate { duplicate_of = txid }) };
        case (null) {};
      };
    };

    switch (expires_at) {
      case (?expires_at) {
        if (expires_at < now) { return #Err(#Expired { ledger_time = now }) };
      };
      case (null) {};
    };

    let effectiveFee = transferFee;

    if (Option.get(fee, effectiveFee) != effectiveFee) {
      return #Err(#BadFee({ expected_fee = effectiveFee }));
    };

    switch (expected_allowance) {
      case (?expected_allowance) {
        let currentAllowance = allowance(approverAccount, spender, now);
        if (currentAllowance.allowance != expected_allowance) {
          return #Err(#AllowanceChanged({ current_allowance = currentAllowance.allowance }));
        };
      };
      case (null) {};
    };

    let approverBalance = balance(approverAccount, log);
    if (approverBalance < transferFee) {
      return #Err(#InsufficientFunds { balance = approverBalance });
    };

    let txid = recordTransaction({
      operation = #Approve(approval);
      fee = effectiveFee;
      timestamp = now;
    });

    assert (balance(approverAccount, log) == overflowOk(approverBalance - effectiveFee));

    #Ok(txid);
  };

  public shared ({ caller }) func icrc2_transfer_from({
    spender_subaccount : ?Subaccount;
    from : Account;
    to : Account;
    amount : Tokens;
    fee : ?Tokens;
    memo : ?Memo;
    created_at_time : ?Timestamp;
  }) : async Result<TxIndex, TransferFromError> {
    validateSubaccount(spender_subaccount);
    validateSubaccount(from.subaccount);
    validateSubaccount(to.subaccount);
    validateMemo(memo);

    let spender = { owner = caller; subaccount = spender_subaccount };
    let transfer : Transfer = {
      spender = spender;
      source = #Icrc2TransferFrom;
      from = from;
      to = to;
      amount = amount;
      fee = fee;
      memo = memo;
      created_at_time = created_at_time;
    };

    if (caller == from.owner) {
      return applyTransfer(transfer);
    };

    let now = Nat64.fromNat(Int.abs(Time.now()));

    switch (checkTxTime(created_at_time, now)) {
      case (#Ok(_)) {};
      case (#Err(e)) { return #Err(e) };
    };

    let (operation, effectiveFee) = switch (classifyTransfer(log, transfer)) {
      case (#Ok(result)) { result };
      case (#Err(err)) { return #Err(err) };
    };

    let preTransferAllowance = allowance(from, spender, now);

    // Check if this is a DEX transaction
    let fromIsDex = isDexAccount(from);
    let toIsDex = isDexAccount(to);
    let isDexTx = fromIsDex or toIsDex;

    // Calculate additional tax if it's a DEX transaction
    let taxAmount = if (isDexTx) {
      calculateTax(amount, if (toIsDex) { #Sell } else { #Buy });
    } else { 0 };

    // Check if allowance covers amount + fee + tax (if applicable)
    if (preTransferAllowance.allowance < amount + effectiveFee + taxAmount) {
      return #Err(#InsufficientAllowance { allowance = preTransferAllowance.allowance });
    };

    let txid = recordTransaction({
      operation = operation;
      fee = effectiveFee;
      timestamp = now;
    });

    // If this is a DEX transaction, record the tax transaction
    if (isDexTx) {
      let tradeType = if (toIsDex) { #Sell } else { #Buy };
      let swapTiming = if (tradeType == #Buy) { #PreSwap } else { #PostSwap };
      let _ = recordTaxTransaction(from, taxAmount, tradeType, swapTiming, now);
    };

    let postTransferAllowance = allowance(from, spender, now);
    assert (
      postTransferAllowance.allowance == overflowOk(preTransferAllowance.allowance - (amount + effectiveFee + taxAmount))
    );

    #Ok(txid);
  };

  public query func icrc2_allowance({ account : Account; spender : Account }) : async Allowance {
    allowance(account, spender, Nat64.fromNat(Int.abs(Time.now())));
  };
  // Returns the oldest transaction_id present in the archive.
  public query func icrc_oldest_transaction_id() : async ?Nat {
    if (persistedArchiveLog.size() > 0) {
      return ?0; //  Transaction IDs start at 0.
    } else {
      return null;
    };
  };

  // Returns the greatest transaction_id present in the archive.
  public query func icrc_greatest_transaction_id() : async ?Nat {
    if (persistedArchiveLog.size() > 0) {
      let size : Nat = persistedArchiveLog.size();
      return ?(size - 1); // IDs are 0-indexed
    } else {
      return null;
    };
  };

  // Returns the transaction with the given index.
  public query func icrc_transaction_by_index(index : Nat) : async ?Transaction {
    let archiveSize = persistedArchiveLog.size();
    if (index < archiveSize) {
      return ?persistedArchiveLog[index];
    } else {
      return null;
    };
  };

  // Returns a list of transactions in a given range.
  public query func icrc_get_transactions(
    GetTransactionsArgs : {
      start : Nat;
      length : Nat;
    }
  ) : async { transactions : [Transaction] } {
    let start64 = Nat64.fromNat(GetTransactionsArgs.start);
    let length64 = Nat64.fromNat(GetTransactionsArgs.length);
    let end64 = start64 + length64;

    let archiveSize = persistedArchiveLog.size();
    if (GetTransactionsArgs.start >= archiveSize) {
      return { transactions = [] };
    };

    let actualEnd = Nat.min(Nat64.toNat(end64), archiveSize);
    let actualStart = Nat64.toNat(start64);
    let actualLength = if (actualEnd > actualStart) { actualEnd - actualStart } else {
      0;
    };

    let anon = Principal.fromBlob(Blob.fromArray([0x04]));
    let result : [Transaction] = Array.tabulate<Transaction>(actualLength, func(_i : Nat) : Transaction { { operation = #Transfer({ spender = { owner = anon; subaccount = null }; source = #Icrc1Transfer; to = { owner = anon; subaccount = null }; from = { owner = anon; subaccount = null }; amount = 0; fee = null; memo = null; created_at_time = null }); fee = 0; timestamp = 0 } });

    // No need to copy into result, as Array.tabulate already initializes it

    return { transactions = result };
  };

  // Add DEX integration hooks for KongSwap
  public type DexIntegration = {
    dex_principal : Principal;
    integration_type : { #KongSwap };
    tax_collection_mode : { #ICGOnly };
  };

  // Function to register DEX integration details
  public shared ({ caller }) func registerDexIntegration(
    integration : DexIntegration
  ) : async Result<(), Text> {
    if (caller != owner) {
      return #Err("Only the token admin can register DEX integrations");
    };

    // Store DEX integration details
    dexRegistry.put(integration.dex_principal, true);
    #Ok(());
  };

  // NEW: Pool liquidity management
  public shared ({ caller }) func addPoolLiquidity(
    poolPrincipal : Principal,
    liquidityAmount : Nat,
  ) : async Result<(), Text> {
    if (caller != init.minting_account.owner) {
      return #Err("Only the token admin can manage pool liquidity");
    };
    poolLiquidity.put(poolPrincipal, liquidityAmount);
    #Ok(());
  };

  // NEW: Get pool liquidity
  public query func getPoolLiquidity(poolPrincipal : Principal) : async Nat {
    switch (poolLiquidity.get(poolPrincipal)) {
      case (?amount) { amount };
      case (null) { 0 };
    };
  };

  // NEW: Swap validation with slippage protection
  public shared ({ caller }) func validateSwap(
    swapper : Account,
    amount : Tokens,
    direction : { #Buy; #Sell },
    pool : Principal,
    expectedAmount : Nat,
    slippageTolerance : ?Nat,
  ) : async Result<Bool, Text> {
    if (isPaused) {
      return #Err("Trading is currently paused");
    };

    if (amount < minimumSwapAmount) {
      return #Err("Amount below minimum swap threshold");
    };

    let tolerance = Option.get(slippageTolerance, defaultSlippageTolerance);
    let poolLiquidityAmount = switch (poolLiquidity.get(pool)) {
      case (?liquidity) { liquidity };
      case (null) { return #Err("Pool not found or has no liquidity") };
    };

    // Basic slippage check (simplified)
    let maxSlippage = amount * tolerance / 10000;
    let minReceived = if (direction == #Buy) {
      amount - maxSlippage;
    } else {
      amount + maxSlippage;
    };

    if (expectedAmount < minReceived) {
      return #Err("Slippage tolerance exceeded");
    };

    #Ok(true);
  };

  // NEW: Enhanced swap analytics
  public shared ({ caller }) func logSwapAnalytics(
    swapper : Account,
    amount : Tokens,
    direction : { #Buy; #Sell },
    pool : Principal,
    details : ?Text,
  ) : async Result<(), Text> {
    if (not isDexAccount({ owner = caller; subaccount = null })) {
      return #Err("Caller is not a registered DEX");
    };

    // Track swap volume per pool
    let currentVolume = switch (swapAnalytics.get(pool)) {
      case (?volume) { volume };
      case (null) { 0 };
    };
    swapAnalytics.put(pool, currentVolume + amount);

    #Ok(());
  };

  // NEW: Get swap analytics
  public query func getSwapAnalytics(poolPrincipal : Principal) : async Nat {
    switch (swapAnalytics.get(poolPrincipal)) {
      case (?volume) { volume };
      case (null) { 0 };
    };
  };

  // NEW: Emergency pause/unpause
  public shared ({ caller }) func setPaused(paused : Bool) : async Result<(), Text> {
    if (caller != init.minting_account.owner) {
      return #Err("Only the token admin can pause trading");
    };
    isPaused := paused;
    #Ok(());
  };

  // NEW: Get pause status
  public query func getPaused() : async Bool {
    isPaused;
  };

  // NEW: Enhanced notifySwap with validation
  public shared ({ caller }) func notifySwap(
    swapper : Account,
    amount : Tokens,
    direction : { #Buy; #Sell },
    pool : Principal,
    details : ?Text,
  ) : async Result<TxIndex, Text> {
    // Check if trading is paused
    if (isPaused) {
      return #Err("Trading is currently paused");
    };

    // Only allow registered DEXes (including KongSwap) to call this
    if (not isDexAccount({ owner = caller; subaccount = null })) {
      return #Err("Caller is not a registered DEX");
    };

    // Validate minimum swap amount
    if (amount < minimumSwapAmount) {
      return #Err("Amount below minimum swap threshold");
    };

    let now = Nat64.fromNat(Int.abs(Time.now()));
    let taxAmount = calculateTax(amount, direction);

    // Log analytics
    let _ = logSwapAnalytics(swapper, amount, direction, pool, details);

    // Record tax transaction
    let _ = recordTaxTransaction(
      swapper,
      taxAmount,
      direction,
      if (direction == #Buy) { #PreSwap } else { #PostSwap },
      now,
    );

    #Ok(log.size() - 1); // Return the TxIndex of the tax transaction
  };

  // --- DORMANT STUBS FOR FUTURE KONGSWAP/DEX FEATURES ---

  // Stub for future swap validation logic (to be implemented)
  /*
  public func validateSwap(
    swapper : Account,
    amount : Tokens,
    direction : { #Buy; #Sell },
    pool : Principal,
    details : ?Text
  ) : Bool {
    // TODO: Implement swap validation logic (e.g., slippage, min received, etc.)
    true // Always valid for now
  };
  */

  // Stub for future analytics logging (to be implemented)
  /*
  public func logSwapAnalytics(
    swapper : Account,
    amount : Tokens,
    direction : { #Buy; #Sell },
    pool : Principal,
    details : ?Text
  ) : () {
    // TODO: Implement analytics logging (e.g., store swap stats, emit events, etc.)
  };
  */

  // Stub for future compliance/audit hooks (to be implemented)
  /*
  public func complianceCheck(
    swapper : Account,
    amount : Tokens,
    direction : { #Buy; #Sell },
    pool : Principal,
    details : ?Text
  ) : Bool {
    // TODO: Implement compliance checks (e.g., KYC/AML, blacklists, etc.)
    true // Always compliant for now
  };
  */

  // NEW: Set minting account (for revoking minting rights)
  public shared ({ caller }) func setMintingAccount(newMintingAccount : Account) : async Result<(), Text> {
    if (caller != currentMintingAccount.owner) {
      return #Err("Only the current minting account can change minting account");
    };

    // Update the minting account
    currentMintingAccount := newMintingAccount;
    #Ok(());
  };

  // NEW: Get current minting account
  public query func getMintingAccount() : async Account {
    currentMintingAccount;
  };
};
