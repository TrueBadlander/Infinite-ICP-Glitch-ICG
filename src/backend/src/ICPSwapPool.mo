// ICPSwap Pool Interface - Full Motoko Interface
// This matches the official ICPSwap pool canister interface

module {

  public type Account = { owner : Principal; subaccount : ?Blob };

  public type Error = {
    #CommonError;
    #InternalError : Text;
    #UnsupportedToken : Text;
    #InsufficientFunds;
  };

  public type Result = { #ok : Nat; #err : Error };

  // DepositAndSwapArgs - matches the full interface exactly
  public type DepositAndSwapArgs = {
    tokenInFee : Nat;
    amountIn : Text;
    zeroForOne : Bool;
    amountOutMinimum : Text;
    tokenOutFee : Nat;
  };

  // SwapArgs - matches the full interface exactly
  public type SwapArgs = {
    amountIn : Text;
    zeroForOne : Bool;
    amountOutMinimum : Text;
  };

  // DepositArgs for depositing tokens to pool
  public type DepositArgs = {
    fee : Nat;
    token : Text;
    amount : Nat;
  };

  // WithdrawArgs for withdrawing tokens from pool
  public type WithdrawArgs = {
    fee : Nat;
    token : Text;
    amount : Nat;
  };

  // SwapPool Actor Interface - matches the Self type from the full interface
  public type SwapPool = actor {
    depositFromAndSwap : shared DepositAndSwapArgs -> async Result;
    depositAndSwap : shared DepositAndSwapArgs -> async Result;
    deposit : shared DepositArgs -> async Result;
    swap : shared SwapArgs -> async Result;
    quote : shared query SwapArgs -> async Result;
    withdraw : shared WithdrawArgs -> async Result;
  };

}
