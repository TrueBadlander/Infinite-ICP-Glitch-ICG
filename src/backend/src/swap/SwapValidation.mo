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
          // For ICP, leave room for 2 approval fees + 1 transfer_from fee,
          // and ensure remaining input > tokenFee (pool minimum).
          let totalFees = tokenFee * 3;
          if (balance <= totalFees + tokenFee) {
            return #err(Types.Errors.ICP_BALANCE_TOO_LOW # ". Balance: " # Nat.toText(balance) # ", Required: > " # Nat.toText(totalFees + tokenFee));
          };
          balance - totalFees;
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
          if (requestedAmount <= tokenFee) {
            return #err("Swap amount must exceed pool fee (" # Nat.toText(tokenFee) # ")");
          };
          let requiredWithFee = requestedAmount + (tokenFee * 3);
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

