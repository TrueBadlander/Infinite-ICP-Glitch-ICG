#!/usr/bin/env python3
"""Reward exclusion policy regression on an isolated local replica."""

from local_policy_harness import Replica, balance, call, mint, principal, run


UNIT = 100_000_000


def status(work):
    return call(work, "indexer", "status", query=True)


def distribute(work):
    return call(work, "indexer", "distribute_rewards")


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
            "--argument", "(null)")
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        token = run(work, "canister", "--network", "local", "id", "icg_ledger")
        indexer = run(work, "canister", "--network", "local", "id", "indexer")
        alice, bob = principal(201), principal(202)

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        mint(work, alice, 10 * UNIT)
        mint(work, bob, 10 * UNIT)
        call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
        call(work, "indexer", "admin_set_icp_canister", f'(principal "{token}")')
        call(work, "indexer", "admin_tick")
        assert int(status(work)["accounts"]) == 2, status(work)

        rejected = call(work, "indexer", "admin_add_reward_excluded_account",
                        f'(principal "{alice}")', impersonate=bob, expect_error=True)
        assert "refused message" in rejected.lower() or "unauthorized" in rejected.lower(), rejected

        call(work, "indexer", "admin_set_reward_excluded_accounts",
             f'(vec {{ principal "{alice}" }})')
        denied_query = call(work, "indexer", "get_reward_excluded_accounts", query=True,
                            impersonate=bob, expect_error=True)
        assert "unauthorized" in denied_query.lower() or "refused message" in denied_query.lower(), denied_query
        assert call(work, "indexer", "get_reward_excluded_accounts", query=True) == [alice]
        assert int(status(work)["accounts"]) == 1, status(work)

        mint(work, indexer, 5 * UNIT)
        before_alice, before_bob = balance(work, alice), balance(work, bob)
        first = distribute(work)
        assert int(first["successful"]) == 1, first
        assert balance(work, alice) == before_alice, "excluded holder was paid"
        assert balance(work, bob) > before_bob, "eligible holder was not paid"

        mint(work, alice, 10 * UNIT)
        call(work, "indexer", "admin_tick")

        # Removal restores eligibility from the cached balance without a new token transaction.
        call(work, "indexer", "admin_remove_reward_excluded_account",
             f'(principal "{alice}")')
        assert call(work, "indexer", "get_reward_excluded_accounts", query=True) == []
        assert int(status(work)["accounts"]) == 2, status(work)
        mint(work, indexer, 5 * UNIT)
        before_alice = balance(work, alice)
        before_bob = balance(work, bob)
        second = distribute(work)
        assert int(second["successful"]) == 2, second
        assert balance(work, alice) > before_alice, "holder was not restored after exclusion removal"
        assert balance(work, alice) - before_alice > balance(work, bob) - before_bob, (
            "balance changes while excluded were not synced")
        print("PASS: owner-only registry, exclusion, and balance restoration")

        call(work, "indexer", "admin_add_reward_excluded_account", f'(principal "{alice}")')
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
            "--mode", "upgrade", "--upgrade-unchanged")
        assert call(work, "indexer", "get_reward_excluded_accounts", query=True) == [alice]
        assert int(status(work)["accounts"]) == 1, status(work)
        call(work, "indexer", "admin_remove_reward_excluded_account",
             f'(principal "{alice}")')
        assert int(status(work)["accounts"]) == 2, status(work)
        print("PASS: registry and excluded balance survive local upgrade")


if __name__ == "__main__":
    main()
