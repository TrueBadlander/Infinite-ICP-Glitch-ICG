import D "mo:base/Debug";
import Iter "mo:base/Iter";
import Array "mo:base/Array";
import Buffer "mo:base/Buffer";
import Principal "mo:base/Principal";

import ICRC1 "mo:icrc1-mo/ICRC1";
import ICRC4 "mo:icrc4-mo/ICRC4";

// Airdrop Distributor Canister
// - Upload recipients in chunks and distribute using ICRC-4 transfer_batch
// - Tracks progress and is resumable/idempotent per recipient

shared ({ caller = _owner }) actor class Airdrop () = this {

  // Admin
  stable var owner : Principal = _owner;
  stable var token_canister : ?Principal = null;

  // Recipients and progress
  public type Recipient = {
    account : ICRC1.Account;
    amount : Nat;
  };

  // Stored as parallel arrays to keep stable structure simple
  stable var recipients_accounts : [ICRC1.Account] = [];
  stable var recipients_amounts : [Nat] = [];
  stable var sent_flags : [Bool] = [];

  // Upload lifecycle
  stable var upload_open : Bool = false;

  // Access control
  private func assert_owner(caller : Principal) : () {
    if (caller != owner) { D.trap("Unauthorized"); };
  };

  // Admin controls
  public shared ({ caller }) func admin_set_owner(new_owner : Principal) : async () {
    assert_owner(caller);
    owner := new_owner;
  };

  public shared ({ caller }) func admin_set_token(principal : Principal) : async () {
    assert_owner(caller);
    token_canister := ?principal;
  };

  // Upload API (chunked)
  // Begin upload resets any existing list (only when upload is open)
  public shared ({ caller }) func admin_begin_upload() : async () {
    assert_owner(caller);
    upload_open := true;
    recipients_accounts := [];
    recipients_amounts := [];
    sent_flags := [];
  };

  // Append a chunk of recipients
  public shared ({ caller }) func admin_upload_chunk(chunk : [Recipient]) : async Nat {
    assert_owner(caller);
    if (not upload_open) { D.trap("Upload not open. Call admin_begin_upload first."); };

    let accBuf = Buffer.fromArray<ICRC1.Account>(recipients_accounts);
    let amtBuf = Buffer.fromArray<Nat>(recipients_amounts);
    let sentBuf = Buffer.fromArray<Bool>(sent_flags);

    for (r in chunk.vals()) {
      accBuf.add(r.account);
      amtBuf.add(r.amount);
      sentBuf.add(false);
    };

    recipients_accounts := Buffer.toArray(accBuf);
    recipients_amounts := Buffer.toArray(amtBuf);
    sent_flags := Buffer.toArray(sentBuf);

    return recipients_accounts.size();
  };

  // Finalize upload and lock the list
  public shared ({ caller }) func admin_finalize_upload() : async Nat {
    assert_owner(caller);
    upload_open := false;
    return recipients_accounts.size();
  };

  // Distribution
  // Processes up to maxTransfers unsent recipients in one ICRC-4 batch call
  public shared ({ caller }) func process_next_batch(maxTransfers : Nat) : async () {
    assert_owner(caller);
    switch (token_canister) {
      case (null) { D.trap("Token canister not set"); };
      case (?token) {
        if (maxTransfers == 0) { D.trap("maxTransfers must be > 0"); };

        // Collect next unsent recipients up to maxTransfers
        let toSend : Buffer.Buffer<ICRC4.TransferArgs> = Buffer.Buffer<ICRC4.TransferArgs>(0);
        let indices : Buffer.Buffer<Nat> = Buffer.Buffer<Nat>(0);

        var i : Nat = 0;
        label L loop {
          if (i >= recipients_accounts.size()) break L;
          if (indices.size() >= maxTransfers) break L;
          if (not sent_flags[i]) {
            toSend.add({
              to = recipients_accounts[i];
              amount = recipients_amounts[i];
              fee = null;
              memo = null;
              from_subaccount = null;
              created_at_time = null;
            });
            indices.add(i);
          };
          i += 1;
        };

        if (toSend.size() == 0) { return; };

        type ICRC4Service = actor {
          icrc4_transfer_batch : shared ICRC4.TransferBatchArgs -> async ICRC4.TransferBatchResults
        };
        let icrc4 : ICRC4Service = actor (Principal.toText(token));

        // Prepare args according to ICRC-4
        let args : ICRC4.TransferBatchArgs = {
          transfers = Buffer.toArray(toSend);
        };

        let results = await icrc4.icrc4_transfer_batch(args);

        // Mark successes as sent; retain failures to retry later
        var j : Nat = 0;
        for (res in results.vals()) {
          let idx = indices.get(j);
          switch (res) {
            case (#Ok(_)) { sent_flags[idx] := true; };
            case (#Err(_)) { /* leave sent=false for retry */ };
          };
          j += 1;
        };
      };
    };
  };

  // Status queries
  public shared query func status() : async {
    total : Nat;
    sent : Nat;
    pending : Nat;
    token : ?Principal;
    uploadOpen : Bool;
  } {
    let total = recipients_accounts.size();
    var sentCount : Nat = 0;
    for (b in sent_flags.vals()) { if (b) { sentCount += 1; } };
    {
      total = total;
      sent = sentCount;
      pending = total - sentCount;
      token = token_canister;
      uploadOpen = upload_open;
    };
  };

  // Optional: get a page of recipients with sent flags for inspection
  public shared query func get_recipients_page(offset : Nat, limit : Nat) : async [
    {
      account : ICRC1.Account;
      amount : Nat;
      sent : Bool;
    }
  ] {
    if (limit == 0) { return []; };
    let endExclusive = Nat.min(recipients_accounts.size(), offset + limit);
    if (offset >= endExclusive) { return []; };
    let size = endExclusive - offset;
    Array.tabulate<{ account : ICRC1.Account; amount : Nat; sent : Bool }>(size, func (k : Nat) {
      let i = offset + k;
      {
        account = recipients_accounts[i];
        amount = recipients_amounts[i];
        sent = sent_flags[i];
      }
    })
  };
}


