#!/usr/bin/env python3
"""Regression test: distribute_rewards must sync to the token ledger tip before paying out."""

from local_policy_harness import Replica, balance, call, mint, principal, run


UNIT = 100_000_000


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
            "--argument", "(null)")
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        token = run(work, "canister", "--network", "local", "id", "icg_ledger")
        indexer = run(work, "canister", "--network", "local", "id", "indexer")

        alice = principal(201)
        bob = principal(202)
        flooder = principal(203)
        dex = principal(204)
        sink = principal(205)

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{dex}")')
        call(work, "icg_ledger", "admin_set_indexer_account", f'(record {{ owner = principal "{indexer}"; subaccount = null }})')

        mint(work, alice, 10_500_020_000)
        mint(work, bob, 10_000_000_000)
        mint(work, flooder, 100_000_000)

        call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
        call(work, "indexer", "admin_set_icp_canister", f'(principal "{token}")')
        call(work, "indexer", "admin_tick")

        # Create a >500 transaction backlog from Flooder
        for _ in range(501):
            call(
                work,
                "icg_ledger",
                "icrc1_transfer",
                f'(record {{ to = record {{ owner = principal "{sink}"; subaccount = null }}; amount = 1; fee = null; memo = null; from_subaccount = null; created_at_time = null }})',
                impersonate=flooder,
            )

        # Alice sells her entire balance to the registered DEX
        alice_bal = balance(work, alice)
        call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{dex}"; subaccount = null }}; amount = {alice_bal - 10_000}; fee = null; memo = null; from_subaccount = null; created_at_time = null }})',
            impersonate=alice,
        )
        assert balance(work, alice) == 0, f"Expected Alice ledger balance 0, got {balance(work, alice)}"

        # One tick only processes 500 transactions, leaving Alice's sale in the backlog
        call(work, "indexer", "admin_tick")

        # Fund rewards and distribute
        mint(work, indexer, UNIT)
        before_alice = balance(work, alice)
        before_bob = balance(work, bob)
        call(work, "indexer", "distribute_rewards")

        alice_gain = balance(work, alice) - before_alice
        bob_gain = balance(work, bob) - before_bob
        assert alice_gain == 0, f"Zero-balance seller Alice received payout! alice_gain={alice_gain}"
        assert bob_gain > 0, f"Bob should have received rewards! bob_gain={bob_gain}"
        print(f"PASS: stale balance distribution prevented (alice_gain={alice_gain}, bob_gain={bob_gain})")


if __name__ == "__main__":
    main()
