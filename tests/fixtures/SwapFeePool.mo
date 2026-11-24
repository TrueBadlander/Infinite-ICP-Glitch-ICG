import Nat "mo:base/Nat";
import Principal "mo:base/Principal";
import Pool "../../src/backend/src/ICPSwapPool";

// Stateful ICPSwap substitute: deposit credits amount - fee, swap rejects
// spending more than that credit, and withdrawals consume internal balances.
// Prices are deterministic test values, not a simulation of a live AMM.
persistent actor class SwapFeePool() = this {
  var icg : Principal = Principal.fromActor(this);
  var icp : Principal = Principal.fromActor(this);
  var expectedInput : Nat = 0;
  var sell : Bool = true;
  var failSwap : Bool = false;
  var icgCredit : Nat = 0;
  var icpCredit : Nat = 0;
  var deposits : Nat = 0;
  var swaps : Nat = 0;
  var combinedSwaps : Nat = 0;
  var depositAmount : Nat = 0;
  var creditedAmount : Nat = 0;
  var swapAmount : Nat = 0;
  var withdrawalAmount : Nat = 0;
  var withdrawalToken : Text = "";
  var withdrawals : Nat = 0;

  public shared func admin_reset(token : Principal, ledger : Principal, expected : Nat,
                                 zeroForOne : Bool, fail : Bool) : async () {
    icg := token;
    icp := ledger;
    expectedInput := expected;
    sell := zeroForOne;
    failSwap := fail;
    icgCredit := 0;
    icpCredit := 0;
    deposits := 0;
    swaps := 0;
    combinedSwaps := 0;
    depositAmount := 0;
    creditedAmount := 0;
    swapAmount := 0;
    withdrawalAmount := 0;
    withdrawalToken := "";
    withdrawals := 0;
  };

  // Query state cannot record calls. Rejecting any unexpected quote input
  // makes reaching the swap an assertion that the correct quote was used.
  public query func quote(args : Pool.SwapArgs) : async Pool.Result {
    if (args.amountIn != Nat.toText(expectedInput) or args.zeroForOne != sell or args.amountOutMinimum != "0") {
      return #err(#InternalError("Unexpected quote input"));
    };
    #ok(expectedInput * 2);
  };

  public shared func deposit(args : Pool.DepositArgs) : async Pool.Result {
    deposits += 1;
    if (args.token != Principal.toText(icg) or args.amount < args.fee) {
      return #err(#InsufficientFunds);
    };
    depositAmount := args.amount;
    creditedAmount := args.amount - args.fee;
    icgCredit += creditedAmount;
    #ok(creditedAmount);
  };

  public shared func swap(args : Pool.SwapArgs) : async Pool.Result {
    swaps += 1;
    let amount = switch (Nat.fromText(args.amountIn)) { case (?n) n; case (null) return #err(#CommonError) };
    swapAmount := amount;
    if (amount != expectedInput or amount > icgCredit or args.zeroForOne != sell or
        args.amountOutMinimum != Nat.toText(expectedInput * 2 * 90 / 100)) {
      return #err(#InternalError("Illegal deposit balance or quote"));
    };
    if (failSwap) { return #err(#InternalError("Injected swap failure")) };
    icgCredit -= amount;
    icpCredit += amount * 2;
    #ok(amount * 2);
  };

  public shared func depositFromAndSwap(args : Pool.DepositAndSwapArgs) : async Pool.Result {
    combinedSwaps += 1;
    let amount = switch (Nat.fromText(args.amountIn)) { case (?n) n; case (null) return #err(#CommonError) };
    swapAmount := amount;
    if (sell or args.zeroForOne or amount != expectedInput or args.tokenInFee != 10_000 or
        args.amountOutMinimum != Nat.toText(expectedInput * 2 * 90 / 100)) {
      return #err(#InternalError("Unexpected combined swap input"));
    };
    icgCredit += amount * 2;
    #ok(amount * 2);
  };

  public shared ({ caller }) func withdraw(args : Pool.WithdrawArgs) : async Pool.Result {
    withdrawals += 1;
    withdrawalAmount := args.amount;
    withdrawalToken := args.token;
    if (args.amount < args.fee) { return #err(#InsufficientFunds) };
    if (args.token == Principal.toText(icg)) {
      if (args.amount > icgCredit) { return #err(#InsufficientFunds) };
      icgCredit -= args.amount;
    } else if (args.token == Principal.toText(icp)) {
      if (args.amount > icpCredit) { return #err(#InsufficientFunds) };
      icpCredit -= args.amount;
    } else { return #err(#UnsupportedToken(args.token)) };
    let ledger : actor { admin_credit : shared (Pool.Account, Nat) -> async () } = actor(args.token);
    await ledger.admin_credit({ owner = caller; subaccount = null }, args.amount - args.fee);
    #ok(args.amount - args.fee);
  };

  public query func state() : async {
    deposits : Nat; swaps : Nat; combinedSwaps : Nat; depositAmount : Nat;
    creditedAmount : Nat; swapAmount : Nat; withdrawalAmount : Nat;
    withdrawalToken : Text; withdrawals : Nat; icgCredit : Nat; icpCredit : Nat;
  } {
    { deposits; swaps; combinedSwaps; depositAmount; creditedAmount; swapAmount;
      withdrawalAmount; withdrawalToken; withdrawals; icgCredit; icpCredit };
  };
};
