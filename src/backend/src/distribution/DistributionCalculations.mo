import Types "../Types";
import HashMap "mo:base/HashMap";
import Nat "mo:base/Nat";

module DistributionCalculations {
  // Calculate total balances of all users in the HashMap
  public func calculate_total_user_balances(
    balances : HashMap.HashMap<Types.Account, Nat>
  ) : Nat {
    var total : Nat = 0;
    for ((_, bal) in balances.entries()) {
      total += bal;
    };
    total;
  };
  
  // Calculate reward for a single account based on proportional distribution
  public func calculate_reward(
    balance : Nat,
    totalUserBalances : Nat,
    availableICP : Nat
  ) : Nat {
    if (totalUserBalances == 0) {
      0
    } else {
      (balance * availableICP) / totalUserBalances;
    };
  };
};

