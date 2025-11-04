import Types "../Types";
import Buffer "mo:base/Buffer";
import HashMap "mo:base/HashMap";
import Nat "mo:base/Nat";

module QueryHelpers {
  // Get paginated accounts page - receives all needed data as parameters
  public func get_accounts_page(
    balances : HashMap.HashMap<Types.Account, Nat>,
    offset : Nat,
    limit : Nat
  ) : [{ account : Types.Account; balance : Nat }] {
    if (limit == 0) return [];
    
    // Collect non-zero, then slice for paging
    let tmp = Buffer.Buffer<{ account : Types.Account; balance : Nat }>(32);
    for ((acc, bal) in balances.entries()) {
      if (bal > 0) {
        tmp.add({ account = acc; balance = bal });
      };
    };
    
    let total = tmp.size();
    if (offset >= total) return [];
    
    let endExclusive = Nat.min(total, offset + limit);
    let out = Buffer.Buffer<{ account : Types.Account; balance : Nat }>(endExclusive - offset);
    var i : Nat = offset;
    while (i < endExclusive) {
      out.add(tmp.get(i));
      i += 1;
    };
    
    Buffer.toArray(out);
  };
};

