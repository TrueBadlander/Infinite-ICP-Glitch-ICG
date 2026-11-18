#!/usr/bin/env python3
"""Tax policy regression on an isolated local replica; never calls mainnet."""

from local_policy_harness import Replica, account, balance, call, mint, principal, run


UNIT = 100_000_000


def transfer(work, sender, receiver, amount):
    result = call(work, "icg_ledger", "icrc1_transfer",
                  f"(record {{ to = {account(receiver)}; amount = {amount}; "
                  "fee = null; memo = null; from_subaccount = null; created_at_time = null })",
                  impersonate=sender)
    assert "Ok" in result, result


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
            "--argument", "(null)")
        dex, taxed, exempt, retained, treasury = (principal(i) for i in (101, 102, 103, 104, 105))
        call(work, "icg_ledger", "admin_init")
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{dex}")')
        # The default minting account is owner; paying tax there would burn it.
        call(work, "icg_ledger", "admin_set_treasury", f"({account(treasury)})")
        for wallet in (dex, taxed, exempt):
            mint(work, wallet, 100 * UNIT)

        # A fee exemption does not override the launch transfer gate.
        call(work, "icg_ledger", "admin_add_fee_exempt_account", f'(principal "{exempt}")')
        blocked = call(work, "icg_ledger", "icrc1_transfer",
                       f"(record {{ to = {account(dex)}; amount = {UNIT}; "
                       "fee = null; memo = null; from_subaccount = null; created_at_time = null })",
                       impersonate=exempt)
        assert "Err" in blocked and "Public trading is not live" in str(blocked), blocked
        call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")

        unauthorized = call(work, "icg_ledger", "admin_add_fee_exempt_account",
                            f'(principal "{retained}")', impersonate=taxed, expect_error=True)
        assert "refused message" in unauthorized.lower() or "unauthorized" in unauthorized.lower(), unauthorized

        call(work, "icg_ledger", "admin_set_fee_exempt_accounts",
             f'(vec {{ principal "{retained}"; principal "{exempt}" }})')
        assert call(work, "icg_ledger", "is_registered_dex_public",
                    f'(principal "{dex}")', query=True) is True
        config = call(work, "icg_ledger", "get_tax_config", query=True)
        assert config["treasury_account"][0]["owner"] == treasury, config
        denied_query = call(work, "icg_ledger", "get_fee_exempt_accounts", query=True,
                            impersonate=taxed, expect_error=True)
        assert "unauthorized" in denied_query.lower() or "refused message" in denied_query.lower(), denied_query
        registered = call(work, "icg_ledger", "get_fee_exempt_accounts", query=True)
        assert len(registered) == 2 and set(registered) == {exempt, retained}, registered

        treasury_before = balance(work, treasury)
        transfer(work, dex, taxed, 10 * UNIT)
        assert balance(work, treasury) > treasury_before, "ordinary buy should collect tax"

        treasury_before = balance(work, treasury)
        transfer(work, dex, exempt, 10 * UNIT)
        assert balance(work, treasury) == treasury_before, "exempt buy must not collect tax"

        treasury_before = balance(work, treasury)
        transfer(work, taxed, dex, UNIT)
        assert balance(work, treasury) > treasury_before, "ordinary sell should collect tax"

        treasury_before = balance(work, treasury)
        transfer(work, exempt, dex, UNIT)
        assert balance(work, treasury) == treasury_before, "exempt sell must not collect tax"

        call(work, "icg_ledger", "admin_remove_fee_exempt_account", f'(principal "{exempt}")')
        treasury_before = balance(work, treasury)
        transfer(work, exempt, dex, UNIT)
        assert balance(work, treasury) > treasury_before, "removal must restore ordinary sell tax"
        remaining = call(work, "icg_ledger", "get_fee_exempt_accounts", query=True)
        assert remaining == [retained], remaining

        print("PASS: owner-only policy, buy/sell tax, launch gate")

        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
            "--mode", "upgrade", "--upgrade-unchanged")
        assert call(work, "icg_ledger", "get_fee_exempt_accounts", query=True) == [retained]
        print("PASS: registry survives local Token upgrade")


if __name__ == "__main__":
    main()
