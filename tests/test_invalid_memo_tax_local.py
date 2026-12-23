#!/usr/bin/env python3
"""Scenario test: invalid 65-byte memo must reject before any tax is charged."""

import time
from local_policy_harness import Replica, balance, call, mint, principal, run


UNIT = 100_000_000
LONG_MEMO = "x" * 65


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger", "--argument", "(null)")
        token = run(work, "canister", "--network", "local", "id", "icg_ledger")

        alice = principal(201)
        bob = principal(202)
        dex = principal(203)
        treasury = token

        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{dex}")')
        call(work, "icg_ledger", "admin_set_treasury", f'(record {{ owner = principal "{treasury}"; subaccount = null }})')

        mint(work, alice, 100 * UNIT)
        mint(work, dex, 100 * UNIT)

        now_ns = time.time_ns()

        # 1. Plain transfer with 65-byte memo
        a0, b0, t0 = balance(work, alice), balance(work, bob), balance(work, treasury)
        res_plain = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = opt blob "{LONG_MEMO}"; from_subaccount = null; created_at_time = opt {now_ns} }})',
            impersonate=alice,
        )
        assert "Err" in res_plain, f"Expected Err for 65-byte memo plain transfer, got {res_plain}"
        assert (balance(work, alice), balance(work, bob), balance(work, treasury)) == (a0, b0, t0)

        # 2. Taxed sell (Alice -> DEX) with 65-byte memo -> Treasury must gain 0
        a1, d1, t1 = balance(work, alice), balance(work, dex), balance(work, treasury)
        res_sell = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{dex}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = opt blob "{LONG_MEMO}"; from_subaccount = null; created_at_time = opt {now_ns + 1_000_000} }})',
            impersonate=alice,
        )
        assert "Err" in res_sell, f"Expected Err for 65-byte memo taxed sell, got {res_sell}"
        assert (balance(work, alice), balance(work, dex), balance(work, treasury)) == (a1, d1, t1), (
            f"Balances changed on rejected taxed sell! treasury_gain={balance(work, treasury) - t1}"
        )

        # 3. Taxed buy (DEX -> Bob) with 65-byte memo -> Treasury must gain 0
        d2, b2, t2 = balance(work, dex), balance(work, bob), balance(work, treasury)
        res_buy = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = opt blob "{LONG_MEMO}"; from_subaccount = null; created_at_time = opt {now_ns + 2_000_000} }})',
            impersonate=dex,
        )
        assert "Err" in res_buy, f"Expected Err for 65-byte memo taxed buy, got {res_buy}"
        assert (balance(work, dex), balance(work, bob), balance(work, treasury)) == (d2, b2, t2), (
            f"Balances changed on rejected taxed buy! treasury_gain={balance(work, treasury) - t2}"
        )

        # 4. Valid 64-byte memo must succeed (limit is 64, not 32)
        valid_64_memo = "x" * 64
        res_64 = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = opt blob "{valid_64_memo}"; from_subaccount = null; created_at_time = opt {now_ns + 3_000_000} }})',
            impersonate=alice,
        )
        assert "Ok" in res_64, f"Expected Ok for 64-byte memo, got {res_64}"

        print("PASS: 64-byte memo accepted; 65-byte memo rejected before any tax charge on plain, taxed sell, and taxed buy")


if __name__ == "__main__":
    main()
