#!/usr/bin/env python3
"""Regression test: null subaccount and 32-byte zero subaccount must canonicalize to one account."""

from local_policy_harness import Replica, balance, call, mint, principal, run


UNIT = 100_000_000
ZERO_SUBACCOUNT_BLOB = "\\00" * 32


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
            "--argument", "(null)")
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        token = run(work, "canister", "--network", "local", "id", "icg_ledger")
        indexer = run(work, "canister", "--network", "local", "id", "indexer")
        alice, bob, treasury = principal(201), principal(202), principal(203)

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        mint(work, alice, 100 * UNIT)
        mint(work, bob, 100 * UNIT)
        mint(work, treasury, UNIT + 10_000)

        call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
        call(work, "indexer", "admin_set_icp_canister", f'(principal "{token}")')
        call(work, "indexer", "admin_tick")

        st_before = call(work, "indexer", "status", query=True)
        assert int(st_before["accounts"]) == 3, f"Expected 3 accounts (alice, bob, treasury) before alias transfer, got {st_before}"

        # Send 0.5 ICG from Treasury to Alice's explicit 32-byte zero subaccount
        call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{alice}"; subaccount = opt blob "{ZERO_SUBACCOUNT_BLOB}" }}; amount = 50_000_000; fee = opt 10_000; memo = null; from_subaccount = null; created_at_time = null }})',
            impersonate=treasury,
        )

        call(work, "indexer", "admin_tick")
        st_after = call(work, "indexer", "status", query=True)
        assert int(st_after["accounts"]) == 3, f"Alias created duplicate account! status={st_after}"

        page = call(work, "indexer", "get_nonzero_accounts_page", "(0, 20)", query=True)
        accounts = page["accounts"] if isinstance(page, dict) else page
        total_cached = sum(int(entry["balance"]) for entry in accounts)
        assert total_cached < 202 * UNIT, f"Double-counted balance in cache! total_cached={total_cached}"

        # Distribute 1 ICG reward and verify Alice does not get 2x Bob's payout
        mint(work, indexer, UNIT)
        before_alice = balance(work, alice)
        before_bob = balance(work, bob)
        res = call(work, "indexer", "distribute_rewards")
        assert int(res["successful"]) == 3, res

        alice_gain = balance(work, alice) - before_alice
        bob_gain = balance(work, bob) - before_bob
        assert alice_gain < int(bob_gain * 1.05), (
            f"Alice received disproportionate payout! alice_gain={alice_gain}, bob_gain={bob_gain}"
        )
        print(f"PASS: zero-subaccount alias canonicalized (alice_gain={alice_gain}, bob_gain={bob_gain})")


if __name__ == "__main__":
    main()
