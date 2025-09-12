import Array "mo:base/Array";
import Blob "mo:base/Blob";
import Buffer "mo:base/Buffer";
import Principal "mo:base/Principal";
import Option "mo:base/Option";
import Time "mo:base/Time";
import Int "mo:base/Int";
import Nat "mo:base/Nat";
import Nat8 "mo:base/Nat8";
import Nat64 "mo:base/Nat64";
import HashMap "mo:base/HashMap";
import Text "mo:base/Text";
import Iter "mo:base/Iter";
import Timer "mo:base/Timer";
import Debug "mo:base/Debug";

/// 1) Only one mint: 100% into your deployer - initial_mints
/// 2) One-time minter, blackholed in `init()` - minting_account
/// 3) Standard metadata - token_name, token_symbol, decimals, total_supply
/// 4) Any per‐transfer fee (you can leave this 0 if you want) - transfer_fee
/// 5) Your swap tax rate (5%) - tax_rate
/// 6) Sell ICG for ICP frequency (in minutes) - sell_icg_for_icp_frequency
/// 7) Distribution frequency (in minutes) - distribution_frequency
/// 8) DEX canister ID - dex_canister_id
/// 9) ICP ledger canister ID - icp_canister_id
persistent actor class ICGToken(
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
    sell_icg_for_icp_frequency : Nat; // in minutes
    distribution_frequency : Nat; // in minutes
    dex_canister_id : Principal; // DEX canister for swaps
    icp_canister_id : Principal; // ICP ledger canister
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

  // DEX Interface for swaps
  public type Dex = actor {
    getQuote : query (
      path : [Principal],
      amountIn : Nat,
    ) -> async Result<[Nat], Text>;

    swapExactTokensForTokens : shared (
      path : [Principal],
      amountIn : Nat,
      minAmountOut : Nat,
      recipient : Account,
      deadline : ?Timestamp,
    ) -> async Result<[Nat], Text>;
  };

  // ICP Ledger Interface
  public type ICPLedger = actor {
    icrc1_balance_of : query (account : Account) -> async Nat;
    icrc1_transfer : (
      args : {
        from_subaccount : ?Subaccount;
        to : Account;
        amount : Nat;
        fee : ?Nat;
        memo : ?Memo;
        created_at_time : ?Timestamp;
      }
    ) -> async Result<Nat, Text>;
  };

  // STABLE DEX REGISTRY: Persist DEX registrations across upgrades
  var dexRegistryEntries : [(Principal, Bool)] = [];
  
  // TRANSIENT DEX REGISTRY: Fast lookup during runtime
  transient let dexRegistry = HashMap.HashMap<Principal, Bool>(10, Principal.equal, Principal.hash);

  // NEW: Emergency pause functionality
  var isPaused : Bool = false;

  // NEW: Mutable minting account (for revoking minting rights)
  var currentMintingAccount : Account = init.minting_account;

  // Scheduler configuration
  let sellInterval : Nat64 = Nat64.fromNat(init.sell_icg_for_icp_frequency) * 60_000_000_000;
  var lastSellTs : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
  let buybackInterval : Nat64 = Nat64.fromNat(init.distribution_frequency) * 60_000_000_000;
  var lastBuybackTs : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
  let swapThreshold : Nat = 10_00000000; // 10 ICG per run

  // DEX interface
  let dexCanister : Principal = init.dex_canister_id;
  let icpCanister : Principal = init.icp_canister_id;

  // STABLE STORAGE: Core financial data that must persist across upgrades
  var balanceEntries : [(Principal, Nat)] = [];
  var allowanceEntries : [(Text, Nat)] = []; // "owner:spender" format for efficiency
  var claimableICPEntries : [(Principal, Nat)] = [];

  // TRANSIENT MAPS: Rebuilt from stable data for performance
  private transient var balances = HashMap.HashMap<Principal, Nat>(100, Principal.equal, Principal.hash);
  private transient var allowances = HashMap.HashMap<Text, Nat>(100, Text.equal, Text.hash);
  private transient var claimableICP = HashMap.HashMap<Principal, Nat>(100, Principal.equal, Principal.hash);

  // tax rate
  // Minting account (blackholed after init)
  var mintingAccount : Principal = owner;

  // HELPER FUNCTIONS: Efficient data management
  private func initializeTransientMaps() {
    // Rebuild balances map
    for ((principal, balance) in balanceEntries.vals()) {
      balances.put(principal, balance);
    };
    
    // Rebuild allowances map (using Text keys for efficiency)
    for ((key, amount) in allowanceEntries.vals()) {
      allowances.put(key, amount);
    };
    
    // Rebuild DEX registry
    for ((principal, value) in dexRegistryEntries.vals()) {
      dexRegistry.put(principal, value);
    };
    
    // Rebuild claimable ICP map
    for ((principal, amount) in claimableICPEntries.vals()) {
      claimableICP.put(principal, amount);
    };
    
    // Rebuild transaction log
    log := Buffer.Buffer<Transaction>(transactionLog.size());
    for (tx in transactionLog.vals()) {
      log.add(tx);
    };
  };

  private func getAllowanceKey(owner : Principal, spender : Principal) : Text {
    Principal.toText(owner) # ":" # Principal.toText(spender);
  };

  // Checks whether two accounts are semantically equal.
  func accountsEqual(lhs : Account, rhs : Account) : Bool {
    let lhsSubaccount = Option.get(lhs.subaccount, defaultSubaccount);
    let rhsSubaccount = Option.get(rhs.subaccount, defaultSubaccount);

    Principal.equal(lhs.owner, rhs.owner) and Blob.equal(
      lhsSubaccount,
      rhsSubaccount,
    );
  };

  // Get balance from the balances map
  func getBalance(account : Account) : Nat {
    switch (balances.get(account.owner)) {
      case (?balance) { balance };
      case (null) { 0 };
    };
  };

  // Set balance in the balances map
  func setBalance(account : Account, amount : Nat) {
    balances.put(account.owner, amount);
  };

  // Add to balance
  func addBalance(account : Account, amount : Nat) {
    let current = getBalance(account);
    setBalance(account, current + amount);
  };

  // Subtract from balance (with underflow check)
  func subBalance(account : Account, amount : Nat) : Bool {
    let current = getBalance(account);
    if (current >= amount) {
      setBalance(account, current - amount);
      true;
    } else {
      false;
    };
  };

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

  // Get allowance from the allowances map
  func getAllowance(account : Account, spender : Account) : Nat {
    let key = getAllowanceKey(account.owner, spender.owner);
    switch (allowances.get(key)) {
      case (?amount) { amount };
      case (null) { 0 };
    };
  };

  // Set allowance in the allowances map
  func setAllowance(account : Account, spender : Account, amount : Nat) {
    let key = getAllowanceKey(account.owner, spender.owner);
    if (amount == 0) {
      allowances.delete(key);
    } else {
      allowances.put(key, amount);
    };
  };

  // Reduce allowance by amount
  func reduceAllowance(account : Account, spender : Account, amount : Nat) : Bool {
    let current = getAllowance(account, spender);
    if (current >= amount) {
      setAllowance(account, spender, current - amount);
      true;
    } else {
      false;
    };
  };

  // Checks if the principal is anonymous.
  func isAnonymous(p : Principal) : Bool {
    Blob.equal(Principal.toBlob(p), Blob.fromArray([0x04]));
  };

  // Initialize genesis transactions for initial mints
  private func initializeGenesisTransactions() {
    validateSubaccount(init.minting_account.subaccount);
    validateSubaccount(treasuryAccount.subaccount);

    let now = Nat64.fromNat(Int.abs(Time.now()));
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

  // TRANSACTION LOG: Stable storage for audit trail
  var transactionLog : [Transaction] = [];
  
  // TRANSIENT LOG: Fast access during runtime
  transient var log : TxLog = Buffer.Buffer<Transaction>(100);

  // Initialization logic: Mint supply to owner and blackhole minter
  do {
    // Initialize balances for initial mints
    for ({ account; amount } in Array.vals(init.initial_mints)) {
      balances.put(account.owner, amount);
    };
    mintingAccount := Principal.fromBlob(Blob.fromArray([0x04]));
    
    // Initialize transient maps from stable storage (for upgrades)
    initializeTransientMaps();
    
    // Create genesis transactions if this is a fresh deployment
    if (transactionLog.size() == 0) {
      initializeGenesisTransactions();
    };
  };

  // OPTIMIZED UPGRADE HOOKS: Minimal and safe
  system func preupgrade() {
    // Serialize transient maps to stable storage
    balanceEntries := Iter.toArray(balances.entries());
    allowanceEntries := Iter.toArray(allowances.entries());
    dexRegistryEntries := Iter.toArray(dexRegistry.entries());
    claimableICPEntries := Iter.toArray(claimableICP.entries());
    transactionLog := Buffer.toArray(log);
  };

  system func postupgrade() {
    // Rebuild transient maps from stable storage
    initializeTransientMaps();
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

      let debitBalance = getBalance(transfer.from);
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

      let debitBalance = getBalance(transfer.from);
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

  // ICP Distribution Functions

  // Distribute all ICP held by this canister pro-rata to ICG holders
  public shared ({ caller }) func distributeICP() : async Result<Text, Text> {
    // Only allow admin or automated system (canister itself) to trigger distribution
    if (caller != owner and caller != Principal.fromActor(this)) {
      return #Err("Only admin or automated system can trigger ICP distribution");
    };

    // 1) Fetch total ICP in treasury (canister's main subaccount)
    try {
      let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
      let totalIcpBal = await icpLedger.icrc1_balance_of(treasuryAccount);

      if (totalIcpBal == 0) {
        return #Ok("No ICP to distribute");
      };

       // Only distribute 80% of ICP, leave 20% for buyback
       let icpBal = if (totalIcpBal >= 5) { totalIcpBal * 4 / 5 } else { 0 };

      // 2) Compute total circulating supply (exclude treasury, minting account, anonymous)
      var circulatingSupply : Nat = 0;
      for ((holder, bal) in balances.entries()) {
        // Skip treasury, minting account, and anonymous
        if (
          holder != treasuryAccount.owner and holder != mintingAccount and holder != Principal.fromBlob(Blob.fromArray([0x04]))
        ) {
          circulatingSupply += bal;
        };
      };

      if (circulatingSupply == 0) {
        return #Ok("No circulating supply to distribute to");
      };

      // 3) Iterate through all balances and calculate pro-rata shares
      var distributedSoFar : Nat = 0;

      for ((holder, bal) in balances.entries()) {
        // Skip zero-balance, treasury, minting account, and anonymous
        if (
          bal == 0 or holder == treasuryAccount.owner or holder == mintingAccount or holder == Principal.fromBlob(Blob.fromArray([0x04]))
        ) {
          // continue to next iteration
        } else {
           // Calculate share = floor(bal * icpBal / circulatingSupply)
           let share = if (circulatingSupply > 0) { bal * icpBal / circulatingSupply } else { 0 };
          if (share > 0) {
            // Credit into claimableICP
            let prev = switch (claimableICP.get(holder)) {
              case (?p) { p };
              case null { 0 };
            };
            claimableICP.put(holder, prev + share);
            distributedSoFar += share;
          };
        };
      };

      // 4) Any rounding remainder stays in the canister for the next round
      let _remainder = if (icpBal >= distributedSoFar) { icpBal - distributedSoFar } else { 0 };

      // 5) Return success
      let totalRemainder = if (totalIcpBal >= distributedSoFar) { totalIcpBal - distributedSoFar } else { totalIcpBal };
      #Ok("Distributed " # Nat.toText(distributedSoFar) # " ICP (80%) to holders; remaining: " # Nat.toText(totalRemainder) # " ICP (20% for buyback + rounding)");

    } catch (e) {
      #Err("Failed to distribute ICP");
    };
  };

  // Let any holder claim their pending ICP rewards
  public shared ({ caller }) func claimICP() : async Result<Nat, Text> {
    let who = caller;
    let owed = switch (claimableICP.get(who)) {
      case (?amt) { amt };
      case null { 0 };
    };

    if (owed == 0) {
      return #Err("Nothing to claim");
    };

    // Reset before sending to prevent reentrancy issues
    claimableICP.put(who, 0);

    // Perform the actual ICP transfer
    try {
      let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
      let transferRes = await icpLedger.icrc1_transfer({
        from_subaccount = treasuryAccount.subaccount;
        to = { owner = who; subaccount = null };
        amount = owed;
        fee = null; // Use default ICP fee
        memo = null;
        created_at_time = null;
      });

      switch (transferRes) {
        case (#Ok(_txId)) {
          #Ok(owed);
        };
        case (#Err(err)) {
          // Restore on failure
          let prev = switch (claimableICP.get(who)) {
            case (?p) { p };
            case null { 0 };
          };
          claimableICP.put(who, prev + owed);
          #Err("ICP transfer failed: " # debug_show (err));
        };
      };
    } catch (e) {
      // Restore on failure
      let prev = switch (claimableICP.get(who)) {
        case (?p) { p };
        case null { 0 };
      };
      claimableICP.put(who, prev + owed);
      #Err("Failed to claim ICP");
    };
  };

  // Query function to check claimable ICP for a user
  public query func getClaimableICP(user : Principal) : async Nat {
    switch (claimableICP.get(user)) {
      case (?amt) { amt };
      case null { 0 };
    };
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

    // Validate inputs
    validateSubaccount(from_subaccount);
    validateSubaccount(to.subaccount);
    validateMemo(memo);

    let now = Nat64.fromNat(Int.abs(Time.now()));
    switch (checkTxTime(created_at_time, now)) {
      case (#Ok(_)) {};
      case (#Err(e)) { return #Err(e) };
    };

    let effectiveFee = Option.get(fee, transferFee);
    if (effectiveFee != transferFee) {
      return #Err(#BadFee { expected_fee = transferFee });
    };

    // Check balance
    let fromBalance = getBalance(from);
    let totalDeduction = amount + effectiveFee;
    if (fromBalance < totalDeduction) {
      return #Err(#InsufficientFunds { balance = fromBalance });
    };

    // Apply the transfer
    if (not subBalance(from, totalDeduction)) {
      return #Err(#InsufficientFunds { balance = fromBalance });
    };
    addBalance(to, amount);
    addBalance(treasuryAccount, effectiveFee);

    // Record transaction
    let txid = recordTransaction({
      operation = #Transfer({
        spender = from;
        source = #Icrc1Transfer;
        from = from;
        to = to;
        amount = amount;
        fee = fee;
        memo = memo;
        created_at_time = created_at_time;
      });
      fee = effectiveFee;
      timestamp = now;
    });

    #Ok(txid);
  };

  public query func icrc1_balance_of(account : Account) : async Tokens {
    getBalance(account);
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
        let currentAllowance = getAllowance(approverAccount, spender);
        if (currentAllowance != expected_allowance) {
          return #Err(#AllowanceChanged({ current_allowance = currentAllowance }));
        };
      };
      case (null) {};
    };

    let approverBalance = getBalance(approverAccount);
    if (approverBalance < transferFee) {
      return #Err(#InsufficientFunds { balance = approverBalance });
    };

    // Deduct approval fee from approver
    if (not subBalance(approverAccount, effectiveFee)) {
      return #Err(#InsufficientFunds { balance = approverBalance });
    };

    // Set the allowance
    setAllowance(approverAccount, spender, amount);

    let txid = recordTransaction({
      operation = #Approve(approval);
      fee = effectiveFee;
      timestamp = now;
    });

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

    // If caller is the same as the from account owner, treat as regular transfer
    if (caller == from.owner) {
      // Convert to icrc1_transfer call
      return await icrc1_transfer({
        from_subaccount = from.subaccount;
        to = to;
        amount = amount;
        fee = fee;
        memo = memo;
        created_at_time = created_at_time;
      });
    };

    let now = Nat64.fromNat(Int.abs(Time.now()));

    switch (checkTxTime(created_at_time, now)) {
      case (#Ok(_)) {};
      case (#Err(e)) { return #Err(e) };
    };

    let effectiveFee = Option.get(fee, transferFee);
    if (effectiveFee != transferFee) {
      return #Err(#BadFee { expected_fee = transferFee });
    };

    // Check if this is a DEX transaction
    let isDexTx = isDexAccount(spender);

    if (not isDexTx) {
      // Regular delegated transfer
      let preTransferAllowance = getAllowance(from, spender);
      let totalDeduction = amount + effectiveFee;

      if (preTransferAllowance < totalDeduction) {
        return #Err(#InsufficientAllowance { allowance = preTransferAllowance });
      };

      let fromBalance = getBalance(from);
      if (fromBalance < totalDeduction) {
        return #Err(#InsufficientFunds { balance = fromBalance });
      };

      // Apply regular transfer
      if (not subBalance(from, totalDeduction)) {
        return #Err(#InsufficientFunds { balance = fromBalance });
      };
      if (not reduceAllowance(from, spender, totalDeduction)) {
        return #Err(#InsufficientAllowance { allowance = preTransferAllowance });
      };

      addBalance(to, amount);
      addBalance(treasuryAccount, effectiveFee);

    } else {
      // DEX swap with tax
       let taxAmt = if (taxRate > 0) { amount * taxRate / 100 } else { 0 };
      let net = if (amount >= taxAmt) { amount - taxAmt } else { amount };
      let totalDeduction = amount + effectiveFee;

      let preTransferAllowance = getAllowance(from, spender);
      if (preTransferAllowance < totalDeduction) {
        return #Err(#InsufficientAllowance { allowance = preTransferAllowance });
      };

      let fromBalance = getBalance(from);
      if (fromBalance < totalDeduction) {
        return #Err(#InsufficientFunds { balance = fromBalance });
      };

      // Apply DEX swap with tax
      if (not subBalance(from, totalDeduction)) {
        return #Err(#InsufficientFunds { balance = fromBalance });
      };
      if (not reduceAllowance(from, spender, totalDeduction)) {
        return #Err(#InsufficientAllowance { allowance = preTransferAllowance });
      };

      // Two-way split: net to recipient, all tax (100%) to treasury
      addBalance(to, net);
      addBalance(treasuryAccount, taxAmt + effectiveFee);

      // Record tax transaction
      let _ = recordTaxTransaction(
        from,
        taxAmt,
        if (isDexAccount(to)) { #Sell } else { #Buy },
        #PostSwap,
        now,
      );
    };

    // Record main transaction
    let txid = recordTransaction({
      operation = #Transfer({
        spender = spender;
        source = #Icrc2TransferFrom;
        from = from;
        to = to;
        amount = amount;
        fee = fee;
        memo = memo;
        created_at_time = created_at_time;
      });
      fee = effectiveFee;
      timestamp = now;
    });

    #Ok(txid);
  };

  public query func icrc2_allowance({ account : Account; spender : Account }) : async Allowance {
    { allowance = getAllowance(account, spender); expires_at = null };
  };
  // Returns the oldest transaction_id present in the archive.
  public query func icrc_oldest_transaction_id() : async ?Nat {
    if (transactionLog.size() > 0) {
      return ?0; //  Transaction IDs start at 0.
    } else {
      return null;
    };
  };

  // Returns the greatest transaction_id present in the archive.
  public query func icrc_greatest_transaction_id() : async ?Nat {
    if (transactionLog.size() > 0) {
      let size : Nat = transactionLog.size();
      return ?(size - 1); // IDs are 0-indexed
    } else {
      return null;
    };
  };

  // Returns the transaction with the given index.
  public query func icrc_transaction_by_index(index : Nat) : async ?Transaction {
    let archiveSize = transactionLog.size();
    if (index < archiveSize) {
      return ?transactionLog[index];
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

    let archiveSize = transactionLog.size();
    if (GetTransactionsArgs.start >= archiveSize) {
      return { transactions = [] };
    };

    let actualEnd = Nat.min(Nat64.toNat(end64), archiveSize);
    let actualStart = Nat64.toNat(start64);
     let actualLength = if (actualEnd > actualStart) { 
       actualEnd - actualStart
     } else {
       0;
     };

    // Return actual transactions from stable storage
    let result = Array.tabulate<Transaction>(actualLength, func(i : Nat) : Transaction {
      transactionLog[actualStart + i];
    });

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

    let now = Nat64.fromNat(Int.abs(Time.now()));
    let taxAmount = calculateTax(amount, direction);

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

  // Automated tick function for scheduled operations
  public func tick() : async () {
    let now = Nat64.fromNat(Int.abs(Time.now()));

    // 1. ICG → ICP swap (sell accumulated tax ICG for ICP)
    if (now - lastSellTs >= sellInterval) {
      let treasuryBalance = getBalance(treasuryAccount);
      if (treasuryBalance >= swapThreshold) {
        try {
          let dex : Dex = actor (Principal.toText(dexCanister));
          let res = await dex.swapExactTokensForTokens(
            [Principal.fromActor(this), icpCanister],
            swapThreshold,
            0, // Accept any amount of ICP (could add slippage protection later)
            treasuryAccount,
            null,
          );
          switch (res) {
            case (#Ok(_)) {
              // Deduct the swapped ICG from treasury
              let _ = subBalance(treasuryAccount, swapThreshold);
              lastSellTs := now;
            };
            case (#Err(_)) {
              // Retry next tick
            };
          };
        } catch (e) {
          // Retry next tick
        };
      };
    };

    // 2. ICP Distribution to holders & buyback & burn
    if (now - lastBuybackTs >= buybackInterval) {
      try {
        let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
        let icpBalance = await icpLedger.icrc1_balance_of(treasuryAccount);

        if (icpBalance > 0) {
          // Split ICP: 80% for distribution, 20% for buyback
          let distributionAmount = icpBalance * 4 / 5;
          let buybackAmount = icpBalance * 1 / 5;

          // First: Distribute 80% of ICP to holders
          if (distributionAmount > 0) {
            let _ = await distributeICP();
          };

          // Second: Use 20% of ICP for buyback & burn
          if (buybackAmount > 0) {
            let dex : Dex = actor (Principal.toText(dexCanister));
            let res = await dex.swapExactTokensForTokens(
              [icpCanister, Principal.fromActor(this)],
              buybackAmount,
              0, // Accept any amount of ICG
              {
                owner = Principal.fromBlob(Blob.fromArray([0x04]));
                subaccount = null;
              }, // Send to anonymous (burn)
              null,
            );

            switch (res) {
              case (#Ok(amounts)) {
                // The ICG was sent to anonymous address, effectively burned
                // We don't need to track this in our balances since anonymous isn't tracked
              };
              case (#Err(_)) {
                // Retry next tick
              };
            };
          };

          lastBuybackTs := now;
        };
      } catch (e) {
        // Retry next tick
      };
    };
  };

  // Timer setup for automated operations
  private transient var timerId : ?Timer.TimerId = null;

  // Manual function to start the timer (can be called after deployment)
  public func startTimer() : async () {
    timerId := ?Timer.setTimer<system>(#seconds(60), func() : async () { await tick() });
  };

  // System heartbeat method that runs periodically
  system func heartbeat() : async () {
    await tick();
  };
};
