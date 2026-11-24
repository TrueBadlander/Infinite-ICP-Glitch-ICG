import Array "mo:base/Array";
import Types "../../src/backend/src/Types";

// Minimal local ledger for the deposit-fee integration test. It models
// transfer fees and balances, but deliberately does not model DEX tax.
persistent actor class SwapFeeLedger() {
  type Account = Types.Account;
  var balances : [(Account, Nat)] = [];
  var approvals : [Nat] = [];
  var transfers : [Nat] = [];
  var burns : [Nat] = [];
  var block : Nat = 0;

  func balance(account : Account) : Nat {
    switch (Array.find<(Account, Nat)>(balances, func(row) { row.0 == account })) {
      case (?row) row.1;
      case (null) 0;
    };
  };

  func put(account : Account, amount : Nat) {
    balances := Array.append<(Account, Nat)>(
      Array.filter<(Account, Nat)>(balances, func(row) { row.0 != account }),
      [(account, amount)],
    );
  };

  public shared func admin_set_balance(account : Account, amount : Nat) : async () {
    put(account, amount);
    approvals := [];
    transfers := [];
    burns := [];
  };
  public shared func admin_credit(account : Account, amount : Nat) : async () {
    put(account, balance(account) + amount);
  };
  public query func icrc1_balance_of(account : Account) : async Nat { balance(account) };
  public query func icrc1_fee() : async Nat { 10_000 };
  public query func history() : async { approvals : [Nat]; transfers : [Nat]; burns : [Nat] } {
    { approvals; transfers; burns };
  };

  public shared ({ caller }) func icrc1_transfer(args : {
    from_subaccount : ?Blob; to : Account; amount : Nat; fee : ?Nat;
    memo : ?Blob; created_at_time : ?Nat64;
  }) : async Types.TransferResult {
    let from : Account = { owner = caller; subaccount = args.from_subaccount };
    let available = balance(from);
    if (available < args.amount + 10_000) {
      return #Err(#InsufficientFunds({ balance = available }));
    };
    put(from, available - args.amount - 10_000);
    put(args.to, balance(args.to) + args.amount);
    transfers := Array.append<Nat>(transfers, [args.amount]);
    block += 1;
    #Ok(block);
  };

  public shared ({ caller }) func burn(args : Types.BurnArgs) : async Types.TransferResult {
    let from : Account = { owner = caller; subaccount = args.from_subaccount };
    let available = balance(from);
    if (available < args.amount) {
      return #Err(#InsufficientFunds({ balance = available }));
    };
    put(from, available - args.amount);
    burns := Array.append<Nat>(burns, [args.amount]);
    block += 1;
    #Ok(block);
  };

  public shared ({ caller }) func icrc2_approve(args : {
    from_subaccount : ?Blob; spender : Account; amount : Nat;
    expected_allowance : ?Nat; expires_at : ?Nat64; fee : ?Nat;
    memo : ?Blob; created_at_time : ?Nat64;
  }) : async { #Ok : Nat; #Err : { #InsufficientFunds : { balance : Nat } } } {
    let from : Account = { owner = caller; subaccount = args.from_subaccount };
    let available = balance(from);
    if (available < 10_000) { return #Err(#InsufficientFunds({ balance = available })) };
    put(from, available - 10_000);
    approvals := Array.append<Nat>(approvals, [args.amount]);
    block += 1;
    #Ok(block);
  };
};
