#!/usr/bin/env python3
"""Scenario test: deposit failure, stage separation, transition to deposit-done, and full recovery."""

import json
from local_policy_harness import Replica, balance, call, mint, run


STAGE_POOL_MO = """
import Array "mo:base/Array";
import Blob "mo:base/Blob";
import Buffer "mo:base/Buffer";
import Nat8 "mo:base/Nat8";
import Principal "mo:base/Principal";
import Types "src/backend/src/Types";

actor class StagePool(icgCanister : Principal, indexerCanister : Principal) = this {
  var depositFail : Bool = true;
  var withdrawFail : Bool = true;
  var swapFail : Bool = false;
  var depositCalls : Nat = 0;
  var internalBalance : Nat = 0;
  let withdrawLog = Buffer.Buffer<Nat>(8);

  type ResultNat = { #ok : Nat; #err : Error };
  type Error = {
    #CommonError;
    #InternalError : Text;
    #UnsupportedToken : Text;
    #InsufficientFunds;
  };
  type DepositArgs = { token : Text; amount : Nat; fee : Nat };
  type WithdrawArgs = { token : Text; amount : Nat; fee : Nat };
  type SwapArgs = { amountIn : Text; zeroForOne : Bool; amountOutMinimum : Text };
  func depositSubaccount() : Blob {
    let bytes = Blob.toArray(Principal.toBlob(indexerCanister));
    Blob.fromArray(Array.tabulate<Nat8>(32, func(i) {
      if (i == 0) Nat8.fromNat(bytes.size())
      else if (i <= bytes.size()) bytes[i - 1]
      else 0
    }));
  };

  public func set_flags(depFail : Bool, wFail : Bool, swFail : Bool) : async () {
    depositFail := depFail;
    withdrawFail := wFail;
    swapFail := swFail;
  };

  public query func get_deposit_calls() : async Nat { depositCalls };
  public query func get_withdraw_log() : async [Nat] { Buffer.toArray(withdrawLog) };
  public query func get_internal_balance() : async Nat { internalBalance };

  public query func quote(_args : SwapArgs) : async ResultNat { #ok(1_000_000_000) };

  public func deposit(args : DepositArgs) : async ResultNat {
    depositCalls += 1;
    if (depositFail) {
      #err(#InternalError("Simulated deposit failure"));
    } else {
      if (args.amount <= args.fee) return #err(#InsufficientFunds);
      let icg : Types.Token = actor(Principal.toText(icgCanister));
      let result = await icg.icrc1_transfer({
        to = { owner = Principal.fromActor(this); subaccount = null };
        amount = args.amount - args.fee;
        fee = ?args.fee;
        memo = null;
        from_subaccount = ?depositSubaccount();
        created_at_time = null;
      });
      switch (result) {
        case (#Ok(_)) {
          internalBalance += args.amount - args.fee;
          #ok(args.amount - args.fee);
        };
        case (#Err(err)) #err(#InternalError("Deposit ledger rejected: " # debug_show(err)));
      };
    };
  };

  public func depositFrom(args : DepositArgs) : async ResultNat {
    await deposit(args);
  };

  public func swap(_args : SwapArgs) : async ResultNat {
    if (swapFail) {
      #err(#InternalError("Simulated swap failure"));
    } else {
      #ok(1_000_000_000);
    };
  };

  public func withdraw(args : WithdrawArgs) : async ResultNat {
    withdrawLog.add(args.amount);
    if (withdrawFail) {
      #err(#InternalError("Simulated withdraw failure"));
    } else {
      if (args.amount > internalBalance or args.amount <= args.fee) return #err(#InsufficientFunds);
      let icg : Types.Token = actor(Principal.toText(icgCanister));
      let result = await icg.icrc1_transfer({
        to = { owner = indexerCanister; subaccount = null };
        amount = args.amount - args.fee;
        fee = ?args.fee;
        memo = null;
        from_subaccount = null;
        created_at_time = null;
      });
      switch (result) {
        case (#Ok(_)) {
          internalBalance -= args.amount;
          #ok(args.amount - args.fee);
        };
        case (#Err(err)) #err(#InternalError("Withdrawal ledger rejected: " # debug_show(err)));
      };
    };
  };
};
"""


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger", "--argument", "(null)")
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        token = run(work, "canister", "--network", "local", "id", "icg_ledger")
        indexer = run(work, "canister", "--network", "local", "id", "indexer")

        pool_mo_path = work / "StagePool.mo"
        pool_mo_path.write_text(STAGE_POOL_MO)
        dfx_json_path = work / "dfx.json"
        dfx_cfg = json.loads(dfx_json_path.read_text())
        dfx_cfg["canisters"]["stage_pool"] = {"type": "motoko", "main": "StagePool.mo"}
        dfx_json_path.write_text(json.dumps(dfx_cfg, indent=2))

        run(work, "deploy", "--network", "local", "--no-wallet", "stage_pool", "--argument", f'(principal "{token}", principal "{indexer}")')
        pool = run(work, "canister", "--network", "local", "id", "stage_pool")

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{indexer}")')
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{pool}")')

        call(work, "indexer", "admin_configure_swap", f'(principal "{pool}", principal "{token}", 1, 0)')
        call(work, "indexer", "admin_set_token_fees", "(10_000, 10_000)")
        call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')

        # 1. Deposit fails -> recorded in pending_deposit_entries
        mint(work, indexer, 10_000_000_000)
        swap1 = call(work, "indexer", "swap", "(variant { ICGToICP }, 10_000_000_000)")
        assert "err" in swap1 and "Deposit failed" in swap1["err"], f"Expected Deposit failed, got {swap1}"

        # 2. A fresh swap succeeds at deposit, fails at swap, and its fresh rollback SUCCEEDS
        # Must NOT clear the older pending deposit entry!
        call(work, "stage_pool", "set_flags", "(false, false, true)")
        mint(work, indexer, 10_000_000_000)
        swap2 = call(work, "indexer", "swap", "(variant { ICGToICP }, 10_000_000_000)")
        assert "err" in swap2, f"Expected swap2 to fail at swap step, got {swap2}"
        assert int(call(work, "stage_pool", "get_internal_balance", query=True)) == 0, "Fresh rollback should exhaust only its own deposited credit"
        assert balance(work, pool) == 0, "Fresh rollback should consume its real pool ledger balance"

        # 3. Now let deposit succeed for #1 while withdraw FAILS -> transitions #1 to withdraw stage (amount - fee)
        call(work, "stage_pool", "set_flags", "(false, true, false)")
        dep_calls_before = int(call(work, "stage_pool", "get_deposit_calls", query=True))
        retry1 = call(work, "indexer", "admin_retry_rollback")
        assert "err" in retry1, f"Expected retry1 withdraw to fail, got {retry1}"
        dep_calls_mid = int(call(work, "stage_pool", "get_deposit_calls", query=True))
        assert dep_calls_mid == dep_calls_before + 1, "Older deposit entry should have run deposit once"

        # 4. Withdraw succeeds without another deposit; the receipt is the
        # deposited credit minus the withdrawal's ledger fee.
        call(work, "stage_pool", "set_flags", "(false, false, false)")
        indexer_before = balance(work, indexer)
        retry2 = call(work, "indexer", "admin_retry_rollback")
        assert "ok" in retry2, f"Expected retry2 to recover funds, got {retry2}"
        dep_calls_after = int(call(work, "stage_pool", "get_deposit_calls", query=True))
        assert dep_calls_after == dep_calls_mid, f"Deposit should NOT be re-called after stage transition! {dep_calls_mid} -> {dep_calls_after}"

        recovered = balance(work, indexer) - indexer_before
        assert recovered == 8_999_960_000, f"Expected 8999960000 e8s recovered after deposit and withdrawal fees, got {recovered}"
        assert int(call(work, "stage_pool", "get_internal_balance", query=True)) == 0, "Recovery should clear the remaining pool credit"
        assert balance(work, pool) == 0, "Recovery should transfer the remaining real pool ledger balance"
        print(f"PASS: deposit failure recorded, transitioned stage cleanly, and recovered exact balance ({recovered})")


if __name__ == "__main__":
    main()
