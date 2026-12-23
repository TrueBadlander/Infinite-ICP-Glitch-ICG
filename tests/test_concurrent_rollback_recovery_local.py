#!/usr/bin/env python3
"""Concurrent recovery is serialized and cannot resurrect debt after upgrade.

The pool moves real local ICG ledger funds and distinguishes deposited funds
from its internal unused balance. A release gate holds one withdrawal while
another admin call attempts to retry the same pending entry.
"""

import concurrent.futures
import json
import time

from local_policy_harness import Replica, balance, call, mint, run


RECOVERY_POOL_MO = r'''
import Array "mo:base/Array";
import Blob "mo:base/Blob";
import Buffer "mo:base/Buffer";
import Error "mo:base/Error";
import Nat8 "mo:base/Nat8";
import Principal "mo:base/Principal";
import Types "src/backend/src/Types";

actor class RecoveryPool() = this {
  type PoolError = {
    #CommonError; #InternalError : Text; #UnsupportedToken : Text; #InsufficientFunds;
  };
  type Result = { #ok : Nat; #err : PoolError };
  type TransferArgs = { token : Text; amount : Nat; fee : Nat };
  type SwapArgs = { amountIn : Text; zeroForOne : Bool; amountOutMinimum : Text };

  var failWithdraw = true;
  var rejectWithdraw = false;
  var holdNext = false;
  var gateEntered = false;
  var released = false;
  var internalBalance : Nat = 0;
  let withdrawals = Buffer.Buffer<Nat>(8);

  func subaccount(p : Principal) : Blob {
    let bytes = Blob.toArray(Principal.toBlob(p));
    Blob.fromArray(Array.tabulate<Nat8>(32, func(i) {
      if (i == 0) Nat8.fromNat(bytes.size())
      else if (i <= bytes.size()) bytes[i - 1]
      else 0
    }));
  };

  public func configure(fail : Bool, reject : Bool) : async () {
    failWithdraw := fail;
    rejectWithdraw := reject;
  };
  public func hold_next_withdraw() : async () {
    holdNext := true;
    gateEntered := false;
    released := false;
  };
  public func release_withdraw() : async () { released := true };
  public func yield_tick() : async () {};

  public query func state() : async {
    internalBalance : Nat; withdrawals : [Nat]; gateEntered : Bool;
  } {
    { internalBalance; withdrawals = Buffer.toArray(withdrawals); gateEntered }
  };

  public query func quote(_args : SwapArgs) : async Result { #ok(100_000_000) };
  public func swap(_args : SwapArgs) : async Result {
    #err(#InternalError("forced swap failure before consuming input"))
  };

  public shared ({ caller }) func deposit(args : TransferArgs) : async Result {
    if (args.amount <= args.fee) return #err(#InsufficientFunds);
    let ledger : Types.Token = actor(args.token);
    let result = await ledger.icrc1_transfer({
      from_subaccount = ?subaccount(caller);
      to = { owner = Principal.fromActor(this); subaccount = null };
      amount = args.amount - args.fee;
      fee = ?args.fee;
      memo = null;
      created_at_time = null;
    });
    switch (result) {
      case (#Ok(_)) {
        internalBalance += args.amount - args.fee;
        #ok(args.amount - args.fee)
      };
      case (#Err(e)) #err(#InternalError("deposit rejected: " # debug_show(e)));
    }
  };

  public shared ({ caller }) func withdraw(args : TransferArgs) : async Result {
    withdrawals.add(args.amount);
    if (holdNext) {
      holdNext := false;
      gateEntered := true;
      var spins : Nat = 0;
      while (not released and spins < 100_000) {
        spins += 1;
        await this.yield_tick();
      };
      if (not released) return #err(#InternalError("withdraw gate timed out"));
    };
    if (rejectWithdraw) throw Error.reject("forced withdraw rejection");
    if (failWithdraw) return #err(#InternalError("forced withdrawal failure"));
    if (args.amount > internalBalance or args.amount <= args.fee) {
      return #err(#InsufficientFunds);
    };
    let ledger : Types.Token = actor(args.token);
    let result = await ledger.icrc1_transfer({
      from_subaccount = null;
      to = { owner = caller; subaccount = null };
      amount = args.amount - args.fee;
      fee = ?args.fee;
      memo = null;
      created_at_time = null;
    });
    switch (result) {
      case (#Ok(_)) {
        internalBalance -= args.amount;
        #ok(args.amount - args.fee)
      };
      case (#Err(e)) #err(#InternalError("withdraw rejected: " # debug_show(e)));
    }
  };
};
'''


def setup(work):
    run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger", "--argument", "(null)")
    run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
    token = run(work, "canister", "--network", "local", "id", "icg_ledger")
    indexer = run(work, "canister", "--network", "local", "id", "indexer")

    config_file = work / "dfx.json"
    config = json.loads(config_file.read_text())
    (work / "RecoveryPool.mo").write_text(RECOVERY_POOL_MO)
    config["canisters"]["recovery_pool"] = {"type": "motoko", "main": "RecoveryPool.mo"}
    config_file.write_text(json.dumps(config, indent=2))
    run(work, "deploy", "--network", "local", "--no-wallet", "recovery_pool")
    pool = run(work, "canister", "--network", "local", "id", "recovery_pool")

    call(work, "icg_ledger", "admin_init")
    call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
    for owner in (indexer, pool):
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{owner}")')
        call(work, "icg_ledger", "admin_add_fee_exempt_account", f'(principal "{owner}")')
    call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
    call(work, "indexer", "admin_configure_swap", f'(principal "{pool}", principal "{token}", 1, 1)')
    call(work, "indexer", "admin_set_token_fees", "(10_000, 10_000)")
    return indexer


def state(work):
    return call(work, "recovery_pool", "state", query=True)


def failed_swap(work, indexer, amount):
    mint(work, indexer, amount)
    result = call(work, "indexer", "swap", f'(variant {{ ICGToICP }}, {amount})')
    assert "forced swap failure" in str(result), result
    assert int(state(work)["internalBalance"]) > 0, "No funds were left for recovery"


def await_gate(work):
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if state(work)["gateEntered"]:
            return
        time.sleep(0.05)
    raise AssertionError("Recovery did not reach the pool withdrawal gate")


def assert_no_pending(work):
    result = call(work, "indexer", "admin_retry_rollback")
    assert "No pending rollback" in str(result), result


def main():
    with Replica() as work:
        indexer = setup(work)
        failed_swap(work, indexer, 10_000_000_000)
        initial_debt = int(state(work)["internalBalance"])
        wallet_before = balance(work, indexer)
        call(work, "recovery_pool", "configure", "(false, false)")
        call(work, "recovery_pool", "hold_next_withdraw")

        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as executor:
            first = executor.submit(call, work, "indexer", "admin_retry_rollback")
            try:
                await_gate(work)
                requests_before = len(state(work)["withdrawals"])
                second = call(work, "indexer", "admin_retry_rollback")
                assert second == {"err": "Recovery already in progress"}, second
                assert len(state(work)["withdrawals"]) == requests_before, (
                    "Concurrent retry reached the pool instead of returning busy"
                )
            finally:
                call(work, "recovery_pool", "release_withdraw")
            first_result = first.result(timeout=30)

        assert "ok" in first_result, first_result
        assert int(state(work)["internalBalance"]) == 0, state(work)
        assert balance(work, indexer) - wallet_before == initial_debt - 10_000
        assert_no_pending(work)
        print("PASS: concurrent retry is rejected before sending a second withdrawal")

        run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
            "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
        assert_no_pending(work)
        print("PASS: recovered debt stays absent after an Indexer upgrade")

        # A later, smaller debt must not be inflated by the earlier recovery.
        call(work, "recovery_pool", "configure", "(true, false)")
        failed_swap(work, indexer, 5_000_000_000)
        next_debt = int(state(work)["internalBalance"])
        assert 0 < next_debt < initial_debt
        wallet_before = balance(work, indexer)

        for settings in ("(true, false)", "(false, true)"):
            call(work, "recovery_pool", "configure", settings)
            requests_before = len(state(work)["withdrawals"])
            result = call(work, "indexer", "admin_retry_rollback")
            assert "err" in result and "already in progress" not in str(result), result
            assert len(state(work)["withdrawals"]) == requests_before + 1, state(work)
            assert int(state(work)["internalBalance"]) == next_debt, state(work)

        call(work, "recovery_pool", "configure", "(false, false)")
        recovered = call(work, "indexer", "admin_retry_rollback")
        assert "ok" in recovered, recovered
        assert int(state(work)["internalBalance"]) == 0, state(work)
        assert balance(work, indexer) - wallet_before == next_debt - 10_000
        assert_no_pending(work)
        print("PASS: returned errors and rejected calls release recovery guard; later debt recovers exactly")


if __name__ == "__main__":
    main()
