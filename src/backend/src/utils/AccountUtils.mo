import Types "../Types";
import Principal "mo:base/Principal";
import Blob "mo:base/Blob";
import Hash "mo:base/Hash";
import HashMap "mo:base/HashMap";
import Buffer "mo:base/Buffer";
import Nat32 "mo:base/Nat32";
import Nat "mo:base/Nat";

module AccountUtils {
  public func accountHash(a : Types.Account) : Hash.Hash {
    let canonical = canonicalize(a);
    let ownerHash : Nat32 = Principal.hash(canonical.owner);
    let subHash : Nat32 = switch (canonical.subaccount) {
      case (null) 0;
      case (?s) Blob.hash(s);
    };
    ownerHash ^ subHash;
  };
  
  public func accountEq(a : Types.Account, b : Types.Account) : Bool {
    let canonicalA = canonicalize(a);
    let canonicalB = canonicalize(b);
    canonicalA.owner == canonicalB.owner and canonicalA.subaccount == canonicalB.subaccount;
  };
  
  public func addUnique(
    buf : Buffer.Buffer<Types.Account>,
    seen : HashMap.HashMap<Types.Account, ()>,
    acc : Types.Account,
  ) : () {
    switch (seen.get(acc)) {
      case (?_) {};
      case null {
        seen.put(acc, ());
        buf.add(acc);
      };
    };
  };

  public func isZeroSubaccount(s : Blob) : Bool {
    if (s.size() != 32) return false;
    for (b in s.vals()) {
      if (b != 0) return false;
    };
    true;
  };

  public func canonicalize(a : Types.Account) : Types.Account {
    switch (a.subaccount) {
      case (?s) {
        if (isZeroSubaccount(s)) {
          { owner = a.owner; subaccount = null };
        } else {
          a;
        };
      };
      case (null) a;
    };
  };
};

