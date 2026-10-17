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
    let ownerHash : Nat32 = Principal.hash(a.owner);
    let subHash : Nat32 = switch (a.subaccount) {
      case (null) 0;
      case (?s) Blob.hash(s);
    };
    ownerHash ^ subHash;
  };
  
  public func accountEq(a : Types.Account, b : Types.Account) : Bool {
    a.owner == b.owner and a.subaccount == b.subaccount;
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
};

