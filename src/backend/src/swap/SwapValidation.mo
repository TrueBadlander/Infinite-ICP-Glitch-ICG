import Types "../Types";
import Nat "mo:base/Nat";
import Result "mo:base/Result";
import Text "mo:base/Text";

module SwapValidation {
  public func validate_swap_preconditions(
    direction : Types.SwapDirection,
    requestedAmount : Nat,
    balance : Nat,
    tokenFee : Nat,
    threshold : ?Nat
  ) : Result.Result<Nat, Text> {
    let swapAmount = if (requestedAmount == 0) {
      // Swap all available
      switch (direction) {
        case (#ICGToICP) {
          // For ICG, check threshold
          switch (threshold) {
            case (?th) {
              if (balance < th) {
                return #err(Types.Errors.ICG_BALANCE_BELOW_THRESHOLD # ". Balance: " # Nat.toText(balance) # ", Threshold: " # Nat.toText(th));
              };
            };
            case (null) {};
          };
          balance;
        };

        case (#ICPToICG) {
          // For ICP, leave room for fees
          if (balance < tokenFee) {
            return #err(Types.Errors.ICP_BALANCE_TOO_LOW # ". Balance: " # Nat.toText(balance) # ", Required: " # Nat.toText(tokenFee));
          };
          balance - tokenFee;
        };
      };
    } else {
      // Swap specified amount
      switch (direction) {
        case (#ICGToICP) {
          if (requestedAmount > balance) {
            return #err(Types.Errors.INSUFFICIENT_ICG_BALANCE # ". Available: " # Nat.toText(balance));
          };
          requestedAmount;
        };
        case (#ICPToICG) {
          let requiredWithFee = requestedAmount + tokenFee;
          if (requiredWithFee > balance) {
            return #err(Types.Errors.INSUFFICIENT_ICP_BALANCE # ". Available: " # Nat.toText(balance) # ", Required: " # Nat.toText(requiredWithFee));
          };
          requestedAmount;
        };
      };
    };
    
    #ok(swapAmount);
  };
  
  public func format_swap_error(e : Types.SwapPoolError) : Text {
    switch (e) {
      case (#CommonError) "Common error";
      case (#InternalError(msg)) "Internal error: " # msg;
      case (#UnsupportedToken(msg)) "Unsupported token: " # msg;
      case (#InsufficientFunds) "Insufficient funds";
    };
  };
};

