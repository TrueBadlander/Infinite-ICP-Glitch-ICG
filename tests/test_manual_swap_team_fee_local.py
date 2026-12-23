#!/usr/bin/env python3
"""Scenario test: manual swap(#ICGToICP, amount) must reserve team fee before holder distribution."""

import json
from local_policy_harness import Replica, call, mint, principal, run


MANUAL_SUCCESS_POOL_MO = """
import Principal "mo:base/Principal";

actor class ManualSuccessPool(icpCanister : Principal, indexerCanister : Principal) = this {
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
  type Account = { owner : Principal; subaccount : ?Blob };
  type TransferArgs = {
    to : Account;
    amount : Nat;
    fee : ?Nat;
    memo : ?Blob;
    from_subaccount : ?Blob;
    created_at_time : ?Nat64;
  };
  type TokenActor = actor {
    icrc1_transfer : (TransferArgs) -> async { #Ok : Nat; #Err : Any };
  };

  public query func quote(_args : SwapArgs) : async ResultNat { #ok(100_000_000) };
  public func deposit(args : DepositArgs) : async ResultNat { #ok(args.amount) };
  public func depositFrom(args : DepositArgs) : async ResultNat { #ok(args.amount) };
  public func swap(_args : SwapArgs) : async ResultNat { #ok(100_000_000) };

  public func withdraw(_args : WithdrawArgs) : async ResultNat {
    let icp : TokenActor = actor(Principal.toText(icpCanister));
    let _ = await icp.icrc1_transfer({
      to = { owner = indexerCanister; subaccount = null };
      amount = 100_000_000;
      fee = null;
      memo = null;
      from_subaccount = null;
      created_at_time = null;
    });
    #ok(100_000_000);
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
        (work / "ManualSuccessPool.mo").write_text(MANUAL_SUCCESS_POOL_MO)
        dfx_cfg["canisters"]["manual_pool"] = {"type": "motoko", "main": "ManualSuccessPool.mo"}
        dfx_json_path.write_text(json.dumps(dfx_cfg, indent=2))

        run(work, "deploy", "--network", "local", "--no-wallet", "icp_ledger", "--argument", "(null)")
        icp = run(work, "canister", "--network", "local", "id", "icp_ledger")

        run(work, "deploy", "--network", "local", "--no-wallet", "manual_pool", "--argument", f'(principal "{icp}", principal "{indexer}")')
        pool = run(work, "canister", "--network", "local", "id", "manual_pool")

        alice = principal(201)
        bob = principal(202)
        team = principal(203)

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{pool}")')
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{indexer}")')

        call(work, "icp_ledger", "admin_init")
        call(work, "icp_ledger", "admin_set_bot_blocking", "(false)")

        call(work, "indexer", "admin_set_token_canister", f'(principal "{icg}")')
        call(work, "indexer", "admin_configure_swap", f'(principal "{pool}", principal "{icp}", 1, 1)')
        call(work, "indexer", "admin_set_team_fee_account", f'(record {{ owner = principal "{team}"; subaccount = null }})')
        call(work, "indexer", "admin_set_swap_zero_for_one", "(false)")

        mint(work, alice, 10_000_000_000)
        mint(work, bob, 10_000_000_000)
        mint(work, indexer, 10_000_000_000)
        call(
            work,
            "icp_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{pool}"; subaccount = null }}; amount = 100_010_000; fee = null; memo = null; from_subaccount = null; created_at_time = null }})',
        )

        call(work, "indexer", "admin_tick")
        swap_res = call(work, "indexer", "swap", "(variant { ICGToICP }, 10_000_000_000)")
        assert "ok" in swap_res, f"Manual swap failed: {swap_res}"

        stats = call(work, "indexer", "get_team_fee_stats", query=True)
        pending_team = int(stats["pendingAmount"])
        assert pending_team == 11_111_111, f"Expected pendingAmount=11111111, got {pending_team}"

        alice_before = int(call(work, "icp_ledger", "icrc1_balance_of", f'(record {{ owner = principal "{alice}"; subaccount = null }})', query=True))
        bob_before = int(call(work, "icp_ledger", "icrc1_balance_of", f'(record {{ owner = principal "{bob}"; subaccount = null }})', query=True))
        call(work, "indexer", "distribute_rewards")

        alice_gain = int(call(work, "icp_ledger", "icrc1_balance_of", f'(record {{ owner = principal "{alice}"; subaccount = null }})', query=True)) - alice_before
        bob_gain = int(call(work, "icp_ledger", "icrc1_balance_of", f'(record {{ owner = principal "{bob}"; subaccount = null }})', query=True)) - bob_before
        assert alice_gain + bob_gain <= 88_888_889, (
            f"Holders received team share! alice_gain={alice_gain}, bob_gain={bob_gain}"
        )
        print(f"PASS: manual swap reserved team fee (pending_team={pending_team}, alice_gain={alice_gain}, bob_gain={bob_gain})")


if __name__ == "__main__":
    main()
