#!/usr/bin/env python3
"""Regression test: cross-page transfer during step() must not inflate cached reward weights."""

import json
import subprocess
import threading
import time
from pathlib import Path
from local_policy_harness import Replica, balance, call, mint, principal, run


UNIT = 100_000_000

DELAY_TOKEN_MO = """
import Principal "mo:base/Principal";
import Types "src/backend/src/Types";

actor class DelayToken(target : Principal) = this {
  var hold : Bool = false;
  var holding : Bool = false;
  var release_flag : Bool = false;

  type Account = { owner : Principal; subaccount : ?Blob };
  type GetTransactionsRequest = { start : Nat; length : Nat };
  type BalanceBatchArgs = { accounts : [Account] };

  type Target = actor {
    get_transactions : (GetTransactionsRequest) -> async Types.GetTransactionsResponse;
    icrc4_balance_of_batch : (BalanceBatchArgs) -> async [Nat];
  };

  public func set_hold(v : Bool) : async () {
    hold := v;
    if (not v) { release_flag := true };
  };

  public query func is_holding() : async Bool { holding };

  public func release() : async () {
    hold := false;
    release_flag := true;
  };

  public func get_transactions(req : GetTransactionsRequest) : async Types.GetTransactionsResponse {
    let t : Target = actor(Principal.toText(target));
    await t.get_transactions(req);
  };

  public func icrc4_balance_of_batch(req : BalanceBatchArgs) : async [Nat] {
    if (hold) {
      holding := true;
      release_flag := false;
      while (not release_flag) {
        // yield one round
        await (actor(Principal.toText(Principal.fromActor(this))) : actor { ping : () -> async () }).ping();
      };
      holding := false;
    };
    let t : Target = actor(Principal.toText(target));
    await t.icrc4_balance_of_batch(req);
  };

  public func ping() : async () {};
};
"""


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger", "--argument", "(null)")
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        token = run(work, "canister", "--network", "local", "id", "icg_ledger")
        indexer = run(work, "canister", "--network", "local", "id", "indexer")

        # Add DelayToken canister to temporary dfx.json
        delay_mo_path = work / "DelayToken.mo"
        delay_mo_path.write_text(DELAY_TOKEN_MO)
        dfx_json_path = work / "dfx.json"
        dfx_cfg = json.loads(dfx_json_path.read_text())
        dfx_cfg["canisters"]["delay_token"] = {
            "type": "motoko",
            "main": "DelayToken.mo",
        }
        dfx_json_path.write_text(json.dumps(dfx_cfg, indent=2))

        run(work, "deploy", "--network", "local", "--no-wallet", "delay_token", "--argument", f'(principal "{token}")')
        delay_token = run(work, "canister", "--network", "local", "id", "delay_token")

        alice = principal(201)
        bob = principal(202)
        dex = principal(203)
        treasury = principal(204)

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")

        mint(work, alice, 10_000_000_000)
        mint(work, bob, 10_000_010_000)
        mint(work, dex, 10_000_000_000)
        mint(work, treasury, 100_010_000)

        call(work, "indexer", "admin_set_token_canister", f'(principal "{delay_token}")')
        call(work, "indexer", "admin_set_icp_canister", f'(principal "{token}")')
        call(work, "indexer", "admin_tick")

        # Treasury sends 1 ICG to Alice
        call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{alice}"; subaccount = null }}; amount = 100_000_000; fee = null; memo = null; from_subaccount = null; created_at_time = null }})',
            impersonate=treasury,
        )

        # Hold icrc4_balance_of_batch on DelayToken
        call(work, "delay_token", "set_hold", "(true)")

        tick_err = []
        def run_tick():
            try:
                call(work, "indexer", "admin_tick")
            except Exception as e:
                tick_err.append(e)

        t = threading.Thread(target=run_tick)
        t.start()

        # Wait until DelayToken is holding icrc4_balance_of_batch
        for _ in range(40):
            if call(work, "delay_token", "is_holding", query=True):
                break
            time.sleep(0.25)
        else:
            raise AssertionError("DelayToken never reached icrc4_balance_of_batch hold")

        # While held, Bob transfers 100 ICG to Alice
        call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{alice}"; subaccount = null }}; amount = 10_000_000_000; fee = null; memo = null; from_subaccount = null; created_at_time = null }})',
            impersonate=bob,
        )
        assert balance(work, bob) == 0, f"Expected Bob balance 0, got {balance(work, bob)}"

        call(work, "delay_token", "release")
        t.join(timeout=30)
        assert not tick_err, f"admin_tick failed: {tick_err}"

        # Fund 1 ICG reward and distribute
        mint(work, indexer, UNIT)
        alice_before = balance(work, alice)
        bob_before = balance(work, bob)
        dex_before = balance(work, dex)

        call(work, "indexer", "distribute_rewards")

        alice_gain = balance(work, alice) - alice_before
        bob_gain = balance(work, bob) - bob_before
        dex_gain = balance(work, dex) - dex_before
        total_paid = alice_gain + bob_gain + dex_gain
        coordinated_share = (alice_gain + bob_gain) / total_paid

        assert bob_gain == 0, f"Zero-balance Bob should receive 0, got {bob_gain}"
        assert coordinated_share < 0.68, (
            f"Coordinated share inflated! got {coordinated_share:.4f} (alice={alice_gain}, bob={bob_gain}, dex={dex_gain})"
        )
        print(f"PASS: cross-page sync prevented inflation (coordinated_share={coordinated_share:.4f}, alice_gain={alice_gain}, bob_gain={bob_gain}, dex_gain={dex_gain})")


if __name__ == "__main__":
    main()
