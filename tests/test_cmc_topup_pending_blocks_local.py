#!/usr/bin/env python3
"""CMC retries preserve pending blocks and account for each confirmation once."""

import json
import re
import time
from local_policy_harness import Replica, call, run


TOPUP_CMC_MO = """
import Buffer "mo:base/Buffer";
import Nat64 "mo:base/Nat64";

actor class TopupCmc() = this {
  let notifications = Buffer.Buffer<Nat>(8);
  var succeedMode : Bool = false;
  var permanentError : Nat = 0;
  var holdNext : Bool = false;
  var holding : Bool = false;
  var released : Bool = false;

  public func hold_next() : async () {
    holdNext := true;
    released := false;
  };

  public func release_first() : async () { released := true };
  public query func is_holding() : async Bool { holding };
  public func tick() : async () {};

  public func set_succeed(v : Bool) : async () {
    succeedMode := v;
  };

  public func set_permanent_error(value : Nat) : async () {
    permanentError := value;
    succeedMode := false;
  };

  public query func get_icp_xdr_conversion_rate() : async {
    data : {
      timestamp_seconds : Nat64;
      xdr_permyriad_per_icp : Nat64;
    };
  } {
    {
      data = {
        timestamp_seconds = 0;
        xdr_permyriad_per_icp = 30_000;
      };
    };
  };

  public func notify_top_up(args : { block_index : Nat64; canister_id : Principal }) : async {
    #Ok : Nat;
    #Err : { #Processing; #Refunded : { reason : Text; block_index : ?Nat64 }; #TransactionTooOld : Nat64; #InvalidTransaction : Text; #Other : { error_code : Nat64; error_message : Text } };
  } {
    notifications.add(Nat64.toNat(args.block_index));
    if (holdNext) {
      holdNext := false;
      holding := true;
      while (not released) { await this.tick() };
      holding := false;
    };
    if (permanentError == 1) return #Err(#Refunded({ reason = "refund confirmed"; block_index = ?args.block_index }));
    if (permanentError == 2) return #Err(#TransactionTooOld(args.block_index));
    if (permanentError == 3) return #Err(#InvalidTransaction("invalid target"));
    if (succeedMode) {
      #Ok(1_000_000_000);
    } else {
      #Err(#Processing);
    };
  };

  public query func get_notifications() : async [Nat] {
    Buffer.toArray(notifications);
  };
};
"""

TOPUP_LEDGER_MO = """
import Nat64 "mo:base/Nat64";

actor class TopupLedger() = this {
  var nextBlock : Nat = 0;
  var bal : Nat64 = 5_000_000_000;

  public query func account_balance(_args : { account : Blob }) : async { e8s : Nat64 } {
    { e8s = bal };
  };

  public query func icrc1_balance_of(_acc : { owner : Principal; subaccount : ?Blob }) : async Nat {
    Nat64.toNat(bal);
  };

  public query func account_identifier(_acc : { owner : Principal; subaccount : ?Blob }) : async Blob {
    "";
  };

  public func transfer(args : {
    memo : Nat64;
    amount : { e8s : Nat64 };
    fee : { e8s : Nat64 };
    from_subaccount : ?Blob;
    to : Blob;
    created_at_time : ?{ timestamp_nanos : Nat64 };
  }) : async { #Ok : Nat64; #Err : Any } {
    let total = args.amount.e8s + args.fee.e8s;
    bal -= total;
    let b = nextBlock;
    nextBlock += 1;
    #Ok(Nat64.fromNat(b));
  };
};
"""


def main():
    with Replica() as work:
        dfx_json_path = work / "dfx.json"
        dfx_cfg = json.loads(dfx_json_path.read_text())
        (work / "TopupCmc.mo").write_text(TOPUP_CMC_MO)
        (work / "TopupLedger.mo").write_text(TOPUP_LEDGER_MO)
        dfx_cfg["canisters"]["topup_cmc"] = {"type": "motoko", "main": "TopupCmc.mo"}
        dfx_cfg["canisters"]["topup_ledger"] = {"type": "motoko", "main": "TopupLedger.mo"}
        dfx_json_path.write_text(json.dumps(dfx_cfg, indent=2))

        run(work, "deploy", "--network", "local", "--no-wallet", "topup_cmc")
        run(work, "deploy", "--network", "local", "--no-wallet", "topup_ledger")
        cmc_id = run(work, "canister", "--network", "local", "id", "topup_cmc")
        ledger_id = run(work, "canister", "--network", "local", "id", "topup_ledger")

        # Redirect Types.CMC_CANISTER_ID in the disposable workspace only
        types_path = work / "src/backend/src/Types.mo"
        types_src = types_path.read_text()
        assert "rkp4c-7iaaa-aaaaa-aaaca-cai" in types_src, "Expected CMC_CANISTER_ID in Types.mo"
        types_path.write_text(types_src.replace("rkp4c-7iaaa-aaaaa-aaaca-cai", cmc_id))

        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        indexer_id = run(work, "canister", "--network", "local", "id", "indexer")

        call(work, "indexer", "admin_set_icp_canister", f'(principal "{ledger_id}")')
        call(work, "indexer", "admin_set_target_canister_for_topup", f'(principal "{indexer_id}")')
        call(work, "indexer", "admin_set_min_cycles_threshold", "(1000000000000000000000000000000)")
        call(work, "indexer", "admin_set_auto_topup_enabled", "(true)")

        call(work, "indexer", "check_and_topup_cycles")
        call(work, "indexer", "check_and_topup_cycles")
        call(work, "indexer", "admin_retry_pending_topup")

        notifs = [int(x) for x in call(work, "topup_cmc", "get_notifications", query=True)]
        assert 0 in notifs and 1 in notifs, f"Missing block in notifications: {notifs}"
        assert notifs.count(0) >= 2 and notifs.count(1) >= 2, (
            f"Block 0 was not retried! notifications={notifs}"
        )

        # Now let CMC succeed on retry and verify completion metrics update
        call(work, "topup_cmc", "set_succeed", "(true)")
        retry_ok = call(work, "indexer", "admin_retry_pending_topup")
        assert "ok" in retry_ok, f"Expected retry to succeed, got {retry_ok}"
        cstatus = call(work, "indexer", "cycle_status", query=True)
        assert int(cstatus["totalCyclesDeposited"]) == 2_000_000_000, f"Unexpected cycles: {cstatus}"
        assert int(cstatus["cycleTopupCount"]) == 2, f"Expected cycleTopupCount=2, got {cstatus}"
        assert int(cstatus["lastTopupTimestamp"]) > 0, f"Expected lastTopupTimestamp > 0, got {cstatus}"

        print(f"PASS: all pending top-up blocks preserved and retried (notifications={notifs}, cycleTopupCount={cstatus['cycleTopupCount']})")

        # A terminal CMC failure may empty the retry queue, but must not be
        # reported as a successful zero-cycle top-up or affect success totals.
        for mode, error_name in ((1, "Refunded"), (2, "TransactionTooOld"), (3, "InvalidTransaction")):
            call(work, "topup_cmc", "set_permanent_error", f"({mode})")
            initial = call(work, "indexer", "check_and_topup_cycles")
            assert error_name in str(initial), initial
            failed = call(work, "indexer", "admin_retry_pending_topup")
            assert "err" in failed and error_name in str(failed), failed
            notifications_before = call(work, "topup_cmc", "get_notifications", query=True)
            empty = call(work, "indexer", "admin_retry_pending_topup")
            assert "No pending top-up" in str(empty), empty
            assert call(work, "topup_cmc", "get_notifications", query=True) == notifications_before
            after = call(work, "indexer", "cycle_status", query=True)
            assert int(after["totalCyclesDeposited"]) == 2_000_000_000, after
            assert int(after["cycleTopupCount"]) == 2, after

        print("PASS: terminal CMC failures stay errors after their retry entries are removed")

        # Let a retry confirm the next block while its original notification is
        # still waiting. The later original reply must not change any metrics.
        call(work, "topup_cmc", "set_permanent_error", "(0)")
        call(work, "topup_cmc", "set_succeed", "(true)")
        call(work, "topup_cmc", "hold_next")
        request = run(work, "canister", "--network", "local", "call", "indexer",
                      "check_and_topup_cycles", "--async")
        request_id = re.search(r"0x[0-9a-fA-F]{64}", request)
        assert request_id, request
        try:
            deadline = time.monotonic() + 30
            while not call(work, "topup_cmc", "is_holding", query=True):
                assert time.monotonic() < deadline, "Original notification did not reach hold"
                time.sleep(0.05)
            retried = call(work, "indexer", "admin_retry_pending_topup")
            assert "ok" in retried, retried
            confirmed = call(work, "indexer", "cycle_status", query=True)
            assert int(confirmed["cycleTopupCount"]) == 3, confirmed
            assert int(confirmed["totalCyclesDeposited"]) == 3_000_000_000, confirmed
            assert int(confirmed["lastTopupTimestamp"]) > int(cstatus["lastTopupTimestamp"]), confirmed
        finally:
            call(work, "topup_cmc", "release_first")

        run(work, "canister", "--network", "local", "request-status",
            request_id.group(0), "indexer", timeout=60)
        after = call(work, "indexer", "cycle_status", query=True)
        for field in ("cycleTopupCount", "totalCyclesDeposited", "lastTopupTimestamp"):
            assert after[field] == confirmed[field], (
                f"Late original confirmation changed {field}: {confirmed[field]} -> {after[field]}"
            )
        empty = call(work, "indexer", "admin_retry_pending_topup")
        assert "No pending top-up" in str(empty), empty
        print("PASS: delayed original confirmation preserves retry count, cycles, and timestamp")


if __name__ == "__main__":
    main()
