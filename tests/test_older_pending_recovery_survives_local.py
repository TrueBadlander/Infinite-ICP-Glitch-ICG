#!/usr/bin/env python3
"""Scenario test: a successful fresh recovery must NOT erase an older pending recovery for the same token."""

import json
from local_policy_harness import Replica, call, mint, run


SELECTIVE_ROLLBACK_POOL_MO = """
import Buffer "mo:base/Buffer";

actor class SelectiveRollbackPool() = this {
  var swapCount : Nat = 0;
  var failFirstWithdraw : Bool = true;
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

  public func set_fail_withdraw(v : Bool) : async () {
    failFirstWithdraw := v;
  };

  public query func get_withdraw_log() : async [Nat] {
    Buffer.toArray(withdrawLog);
  };

  public query func quote(_args : SwapArgs) : async ResultNat {
    #ok(100_000_000);
  };

  public func deposit(args : DepositArgs) : async ResultNat {
    #ok(args.amount);
  };

  public func depositFrom(args : DepositArgs) : async ResultNat {
    #ok(args.amount);
  };

  public func swap(_args : SwapArgs) : async ResultNat {
    swapCount += 1;
    #err(#InternalError("Simulated swap failure"));
  };

  public func withdraw(args : WithdrawArgs) : async ResultNat {
    withdrawLog.add(args.amount);
    if (failFirstWithdraw) {
      #err(#InternalError("Simulated withdraw failure"));
    } else {
      #ok(args.amount);
    };
  };
};
"""


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger", "--argument", "(null)")
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        icg = run(work, "canister", "--network", "local", "id", "icg_ledger")
        indexer = run(work, "canister", "--network", "local", "id", "indexer")

        dfx_json_path = work / "dfx.json"
        dfx_cfg = json.loads(dfx_json_path.read_text())
        (work / "SelectiveRollbackPool.mo").write_text(SELECTIVE_ROLLBACK_POOL_MO)
        dfx_cfg["canisters"]["selective_pool"] = {"type": "motoko", "main": "SelectiveRollbackPool.mo"}
        dfx_json_path.write_text(json.dumps(dfx_cfg, indent=2))

        run(work, "deploy", "--network", "local", "--no-wallet", "selective_pool")
        pool = run(work, "canister", "--network", "local", "id", "selective_pool")

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{pool}")')
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{indexer}")')

        call(work, "indexer", "admin_set_token_canister", f'(principal "{icg}")')
        call(work, "indexer", "admin_configure_swap", f'(principal "{pool}", principal "{icg}", 1, 1)')
        call(work, "indexer", "admin_set_token_fees", "(10_000, 10_000)")

        # 1. First swap fails AND its rollback fails -> older debt is now pending
        mint(work, indexer, 10_000_000_000)
        res1 = call(work, "indexer", "swap", "(variant { ICGToICP }, 10_000_000_000)")
        assert "err" in res1, f"Expected first swap to fail, got {res1}"

        # 2. Allow withdraw to succeed for a NEW swap rollback (same token!)
        call(work, "selective_pool", "set_fail_withdraw", "(false)")
        mint(work, indexer, 10_000_000_000)
        res2 = call(work, "indexer", "swap", "(variant { ICGToICP }, 10_000_000_000)")
        assert "err" in res2, f"Expected second swap to fail, got {res2}"

        # 3. Now retry the older pending rollback -> MUST NOT say "No pending rollback"
        retry_res = call(work, "indexer", "admin_retry_rollback")
        assert "ok" in retry_res, f"Older pending rollback disappeared or failed! retry_res={retry_res}"
        wlog = [int(x) for x in call(work, "selective_pool", "get_withdraw_log", query=True)]
        assert len(wlog) == 3, f"Expected 3 withdrawals (failed #1, succeeded #2, retried #1), got {wlog}"
        print(f"PASS: older pending recovery survived new successful recovery (retry_res={retry_res}, wlog={wlog})")


if __name__ == "__main__":
    main()
