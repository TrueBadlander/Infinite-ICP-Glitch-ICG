import Array "mo:base/Array";
import Error "mo:base/Error";
import Principal "mo:base/Principal";

// Disposable ledger used only by the local payout recovery test. A scripted
// reply can be lost after the debit commits, matching the dangerous IC case.
persistent actor class FaultyIcpLedger() = this {
  type Account = { owner : Principal; subaccount : ?Blob };
  type TransferError = {
    #BadFee : { expected_fee : Nat };
    #BadBurn : { min_burn_amount : Nat };
    #InsufficientFunds : { balance : Nat };
    #Duplicate : { duplicate_of : Nat };
    #TemporarilyUnavailable;
    #GenericError : { error_code : Nat; message : Text };
    #TooOld;
    #CreatedInFuture : { ledger_time : Nat64 };
  };
  type TransferResult = { #Ok : Nat; #Err : TransferError };
  type TransferArgs = {
    from_subaccount : ?Blob;
    to : Account;
    amount : Nat;
    fee : ?Nat;
    memo : ?Blob;
    created_at_time : ?Nat64;
  };
  type Action = { #Normal; #CommitThenReject; #Unavailable; #TooOld; #RejectBefore; #Insufficient; #Hold };
  type Committed = { args : TransferArgs; block : Nat };

  var balances : [(Account, Nat)] = [];
  var committed : [Committed] = [];
  var actions : [Action] = [];
  var actionIndex : Nat = 0;
  var holding : Bool = false;
  var released : Bool = false;

  private func sameAccount(a : Account, b : Account) : Bool {
    a.owner == b.owner and a.subaccount == b.subaccount;
  };

  private func balance(account : Account) : Nat {
    switch (Array.find<(Account, Nat)>(balances, func(row) { sameAccount(row.0, account) })) {
      case (?row) row.1;
      case (null) 0;
    };
  };

  private func putBalance(account : Account, amount : Nat) {
    let retained = Array.filter<(Account, Nat)>(balances, func(row) { not sameAccount(row.0, account) });
    balances := Array.append<(Account, Nat)>(retained, [(account, amount)]);
  };

  private func sameTransfer(a : TransferArgs, b : TransferArgs) : Bool {
    sameAccount(a.to, b.to) and a.amount == b.amount and a.fee == b.fee and
    a.memo == b.memo and a.created_at_time == b.created_at_time;
  };

  private func nextAction() : Action {
    if (actionIndex >= actions.size()) { return #Normal };
    let action = actions[actionIndex];
    actionIndex += 1;
    action;
  };

  private func commit(from : Account, args : TransferArgs) : TransferResult {
    switch (Array.find<Committed>(committed, func(row) { sameTransfer(row.args, args) })) {
      case (?row) return #Err(#Duplicate({ duplicate_of = row.block }));
      case (null) {};
    };
    let fee = switch (args.fee) { case (?value) value; case (null) 10_000 };
    let total = args.amount + fee;
    let available = balance(from);
    if (available < total) { return #Err(#InsufficientFunds({ balance = available })) };
    putBalance(from, available - total);
    putBalance(args.to, balance(args.to) + args.amount);
    let block = committed.size() + 1;
    committed := Array.append<Committed>(committed, [{ args = args; block = block }]);
    #Ok(block);
  };

  public query func icrc1_balance_of(account : Account) : async Nat { balance(account) };
  public query func icrc1_fee() : async Nat { 10_000 };
  public query func committed_count() : async Nat { committed.size() };
  public query func is_holding() : async Bool { holding };

  public shared func admin_credit(account : Account, amount : Nat) : async () {
    putBalance(account, balance(account) + amount);
  };

  public shared func admin_debit(account : Account, amount : Nat) : async () {
    let current = balance(account);
    assert current >= amount;
    putBalance(account, current - amount);
  };

  public shared func admin_set_actions(script : [Action]) : async () {
    actions := script;
    actionIndex := 0;
    holding := false;
    released := false;
  };

  public shared func admin_release() : async () { released := true };

  public shared func ping() : async () {};

  public shared ({ caller }) func icrc1_transfer(args : TransferArgs) : async TransferResult {
    let from : Account = { owner = caller; subaccount = args.from_subaccount };
    switch (nextAction()) {
      case (#Normal) commit(from, args);
      case (#Unavailable) #Err(#TemporarilyUnavailable);
      case (#TooOld) #Err(#TooOld);
      case (#Insufficient) #Err(#InsufficientFunds({ balance = balance(from) }));
      case (#RejectBefore) throw Error.reject("scripted response loss before debit");
      case (#CommitThenReject) {
        ignore commit(from, args);
        // The await commits the debit before the reply rejects.
        await this.ping();
        throw Error.reject("scripted response loss after debit");
      };
      case (#Hold) {
        holding := true;
        while (not released) { await this.ping() };
        holding := false;
        commit(from, args);
      };
    };
  };
};
