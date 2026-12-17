#!/usr/bin/env python3
"""Scenario test: failed rollbacks for different tokens must both be preserved and retried."""

import json
from local_policy_harness import Replica, call, mint, run


TWO_STAGE_POOL_MO = """
import Buffer "mo:base/Buffer";

actor class TwoStagePool() = this {
  var swapCount : Nat = 0;
  let withdrawLog = Buffer.Buffer<Text>(8);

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

  public query func get_withdraw_log() : async [Text] {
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
    if (swapCount == 1) {
      #err(#InternalError("Simulated first swap failure"));
    } else {
      #ok(100_000_000);
    };
  };

  public func withdraw(args : WithdrawArgs) : async ResultNat {
    withdrawLog.add(args.token);
    #err(#InternalError("Simulated withdraw failure"));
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
        dfx_cfg["canisters"]["icp_ledger"] = dict(dfx_cfg["canisters"]["icg_ledger"])
        (work / "TwoStagePool.mo").write_text(TWO_STAGE_POOL_MO)
        dfx_cfg["canisters"]["two_stage_pool"] = {"type": "motoko", "main": "TwoStagePool.mo"}
        dfx_json_path.write_text(json.dumps(dfx_cfg, indent=2))

        run(work, "deploy", "--network", "local", "--no-wallet", "icp_ledger", "--argument", "(null)")
        icp = run(work, "canister", "--network", "local", "id", "icp_ledger")

        run(work, "deploy", "--network", "local", "--no-wallet", "two_stage_pool")
        pool = run(work, "canister", "--network", "local", "id", "two_stage_pool")

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{pool}")')
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{indexer}")')

        call(work, "indexer", "admin_set_token_canister", f'(principal "{icg}")')
        call(work, "indexer", "admin_configure_swap", f'(principal "{pool}", principal "{icp}", 1, 1)')
        call(work, "indexer", "admin_set_token_fees", "(10_000, 10_000)")

        # First swap fails -> ICG rollback fails
        mint(work, indexer, 10_000_000_000)
        res1 = call(work, "indexer", "swap", "(variant { ICGToICP }, 10_000_000_000)")
        assert "err" in res1, f"Expected first swap to fail, got {res1}"

        # Second swap succeeds -> ICP withdraw fails
        mint(work, indexer, 10_000_000_000)
        res2 = call(work, "indexer", "swap", "(variant { ICGToICP }, 10_000_000_000)")
        assert "err" in res2, f"Expected second swap withdraw to fail, got {res2}"

        log_before = call(work, "two_stage_pool", "get_withdraw_log", query=True)
        assert icg in log_before and icp in log_before, f"Expected both ICG and ICP before retry, got {log_before}"

        call(work, "indexer", "admin_retry_rollback")
        log_after = call(work, "two_stage_pool", "get_withdraw_log", query=True)
        assert log_after.count(icg) > log_before.count(icg) and log_after.count(icp) > log_before.count(icp), (
            f"Expected both ICG and ICP to be retried! log_before={log_before}, log_after={log_after}"
        )
        print(f"PASS: multi-token rollback preserved both targets (log_after={log_after})")


if __name__ == "__main__":
    main()
