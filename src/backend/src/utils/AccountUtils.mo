import Types "../Types";
import Principal "mo:base/Principal";
import Blob "mo:base/Blob";
import Hash "mo:base/Hash";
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
  
  public func addUnique(buf : Buffer.Buffer<Types.Account>, acc : Types.Account) : () {
    var i : Nat = 0;
    label L loop {
      if (i >= buf.size()) break L;
      let a = buf.get(i);
      if (a.owner == acc.owner and a.subaccount == acc.subaccount) return;
      i += 1;
    };
    buf.add(acc);
  };
};

