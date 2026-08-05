import Text "mo:base/Text";
import Nat "mo:base/Nat";

// Ledger memos for every outgoing transfer, burn and approval.
// Keep each memo under 32 bytes: the ICP ledger rejects anything longer.
module Memos {
  func make(text : Text) : ?Blob { ?Text.encodeUtf8(text) };
  func r(round : Nat) : Text { ":R" # Nat.toText(round) };

  public func reward(round : Nat) : ?Blob { make("ICG:RWD" # r(round)) };
  public func teamFee(round : Nat) : ?Blob { make("ICG:TEAM" # r(round)) };
  public func teamFlush(round : Nat) : ?Blob { make("ICG:TEAM:FLUSH" # r(round)) };
  public func swap(round : Nat) : ?Blob { make("ICG:SWAP" # r(round)) };
  public func swapManual(round : Nat) : ?Blob { make("ICG:SWAP:MAN" # r(round)) };
  public func burn(round : Nat) : ?Blob { make("ICG:BURN" # r(round)) };
  public func burnManual(round : Nat) : ?Blob { make("ICG:BURN:MAN" # r(round)) };
  public func taxBuy() : ?Blob { make("ICG:TAX:BUY") };
  public func taxSell() : ?Blob { make("ICG:TAX:SELL") };
  public func approveSet() : ?Blob { make("ICG:APPROVE:SET") };
  public func approveClear() : ?Blob { make("ICG:APPROVE:CLEAR") };
};
