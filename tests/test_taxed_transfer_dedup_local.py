#!/usr/bin/env python3
"""Local transfer retries, expiry, bounded retention and partial-payment upgrades.

Temporary hooks supply the ledger clock and expose record counts only. Transfer,
tax, expiry and upgrade logic run unchanged; no test endpoints ship in Token.mo.
"""

import json
from local_policy_harness import Replica, balance, call, mint, principal, run


UNIT = 100_000_000
TEST_TIME = 1_800_000_000_000_000_000


def install_clock_hooks(work):
    token_path = work / "src/backend/src/Token.mo"
    source = token_path.read_text()
    anchor = '  D.print("loading the state");'
    assert source.count(anchor) == 1
    source = source.replace(anchor, f"  stable var test_clock : Nat64 = {TEST_TIME};\n\n" + anchor)
    assert source.count("get_time = null;") == 1
    source = source.replace("get_time = null;", "get_time = ?(func() : Int { Nat64.toNat(test_clock) });")
    tag = "      #upgradeArchive : () -> Bool;"
    assert source.count(tag) == 2
    source = source.replace(tag, tag + "\n      #test_set_time : () -> Nat64;\n      #test_dedup_stats : () -> ();")
    hooks = '''
  public shared ({ caller }) func test_set_time(timestamp : Nat64) : async () {
    assert (caller == owner);
    assert (timestamp >= test_clock);
    test_clock := timestamp;
  };

  public query func test_dedup_stats() : async { completed : Nat; partial : Nat; cutoff : Nat64 } {
    { completed = taxed_tx_dedup.size(); partial = taxed_tx_partial.size(); cutoff = taxed_tx_expired_before };
  };
'''
    anchor = "  system func preupgrade() {"
    assert source.count(anchor) == 1
    token_path.write_text(source.replace(anchor, hooks + "\n" + anchor))
    config_path = work / "dfx.json"
    config = json.loads(config_path.read_text())
    config["canisters"]["icg_ledger"].pop("candid", None)
    config_path.write_text(json.dumps(config))


def stats(work):
    return {k: int(v) for k, v in call(work, "icg_ledger", "test_dedup_stats", query=True).items()}


def transfer(work, sender, recipient, timestamp, amount=UNIT):
    return call(
        work, "icg_ledger", "icrc1_transfer",
        f'(record {{ to = record {{ owner = principal "{recipient}"; subaccount = null }}; '
        f'amount = {amount}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {timestamp} }})',
        impersonate=sender,
    )


def expect_error(result, name):
    assert "Err" in result and name in result["Err"], (name, result)


def upgrade(work):
    run(work, "deploy", "--network", "local", "--no-wallet", "--upgrade-unchanged", "icg_ledger", "--argument", "(null)")


def test_retention(work, alice, bob, dex, treasury):
    # Use the real ledger configuration API with a deterministic clock so every
    # nanosecond boundary is tested without sleeps or wall-clock assumptions.
    assert call(work, "icg_ledger", "admin_update_icrc1",
                "(vec { variant { TransactionWindow = 1000 }; variant { PermittedDrift = 100 } })") == [True, True]
    now = TEST_TIME + 10_000_000
    call(work, "icg_ledger", "test_set_time", f"({now})")
    assert stats(work)["completed"] >= 6

    owners = (alice, bob, dex, treasury)
    before = tuple(balance(work, p) for p in owners)
    for sender, recipient in ((alice, bob), (alice, dex), (dex, bob)):
        expect_error(transfer(work, sender, recipient, now - 1101), "TooOld")
        result = transfer(work, sender, recipient, now + 101)
        expect_error(result, "CreatedInFuture")
        assert int(result["Err"]["CreatedInFuture"]["ledger_time"]) == now, result
    assert tuple(balance(work, p) for p in owners) == before, "Invalid timestamps charged a payment or tax"
    assert stats(work)["completed"] == 0, stats(work)

    # Accept both inclusive boundaries. Insert the newer timestamp first to
    # ensure cleanup does not assume requests arrive in chronological order.
    newest = now + 100
    oldest = now - 1100
    assert "Ok" in transfer(work, dex, bob, newest)
    assert "Ok" in transfer(work, alice, dex, oldest)
    assert stats(work)["completed"] == 2, stats(work)
    call(work, "icg_ledger", "test_set_time", f"({now + 1})")
    expect_error(transfer(work, alice, dex, oldest), "TooOld")
    assert stats(work)["completed"] == 1, stats(work)
    expect_error(transfer(work, dex, bob, newest), "Duplicate")

    # The tax succeeds but the recipient payment cannot yet be funded. Its
    # liability must survive cleanup and an upgrade after the timestamp expires.
    partial_dex, buyer = principal(209), principal(210)
    call(work, "icg_ledger", "admin_add_dex", f'(principal "{partial_dex}")')
    mint(work, partial_dex, UNIT)
    partial_time = now + 1
    expect_error(transfer(work, partial_dex, buyer, partial_time, 10 * UNIT), "InsufficientFunds")
    assert stats(work)["partial"] == 1, stats(work)
    expired_now = now + 1201
    call(work, "icg_ledger", "test_set_time", f"({expired_now})")
    upgrade(work)  # preupgrade also prunes expired completed records
    assert stats(work)["completed"] == 0 and stats(work)["partial"] == 1, stats(work)
    call(work, "icg_ledger", "admin_add_fee_exempt_account", f'(principal "{buyer}")')
    mint(work, partial_dex, 20 * UNIT)
    treasury_before = balance(work, treasury)
    buyer_before = balance(work, buyer)
    assert "Ok" in transfer(work, partial_dex, buyer, partial_time, 10 * UNIT)
    assert balance(work, buyer) - buyer_before == 949_990_000
    assert balance(work, treasury) == treasury_before, "Expired partial retry charged tax twice"
    assert stats(work)["partial"] == 0 and stats(work)["completed"] == 0, stats(work)
    after = (balance(work, partial_dex), balance(work, buyer), balance(work, treasury))
    expect_error(transfer(work, partial_dex, buyer, partial_time, 10 * UNIT), "TooOld")
    assert (balance(work, partial_dex), balance(work, buyer), balance(work, treasury)) == after

    # Increasing the configured window must not revive a request whose record
    # was already removed. The rejection boundary persists across upgrades.
    cutoff = stats(work)["cutoff"]
    assert call(work, "icg_ledger", "admin_update_icrc1",
                "(vec { variant { TransactionWindow = 100000000 } })") == [True]
    upgrade(work)
    assert stats(work)["cutoff"] == cutoff, stats(work)
    before = tuple(balance(work, p) for p in owners)
    expect_error(transfer(work, alice, dex, oldest), "TooOld")
    expect_error(transfer(work, dex, bob, newest), "TooOld")
    assert tuple(balance(work, p) for p in owners) == before
    assert "Ok" in transfer(work, alice, dex, expired_now), "Fresh transfer rejected after window change"
    expect_error(transfer(work, alice, dex, expired_now), "Duplicate")
    print("PASS: timestamp boundaries, expired-record pruning, out-of-order requests, partial upgrade recovery and window-change replay protection")


def main():
    with Replica() as work:
        install_clock_hooks(work)
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
            "--argument", "(null)")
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

        now_ns = TEST_TIME

        # 1. Plain transfer deduplication (Alice -> Bob)
        ts1 = now_ns
        res1 = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts1} }})',
            impersonate=alice,
        )
        assert "Ok" in res1, f"Plain transfer 1 failed: {res1}"
        res1_retry = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts1} }})',
            impersonate=alice,
        )
        assert "Err" in res1_retry and "Duplicate" in res1_retry["Err"], f"Plain retry should be Duplicate: {res1_retry}"

        # 2. Taxed sell deduplication (Alice -> DEX)
        ts2 = now_ns + 1_000_000
        alice_before = balance(work, alice)
        dex_before = balance(work, dex)
        treasury_before = balance(work, treasury)

        res2 = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{dex}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts2} }})',
            impersonate=alice,
        )
        assert "Ok" in res2, f"Taxed sell 1 failed: {res2}"

        res2_retry = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{dex}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts2} }})',
            impersonate=alice,
        )
        assert "Err" in res2_retry and "Duplicate" in res2_retry["Err"], f"Taxed sell retry should be Duplicate: {res2_retry}"

        alice_loss = alice_before - balance(work, alice)
        dex_gain = balance(work, dex) - dex_before
        treasury_gain = balance(work, treasury) - treasury_before
        assert dex_gain == 10 * UNIT, f"DEX should gain 10 ICG once, got {dex_gain}"
        assert alice_loss < 11 * UNIT, f"Alice should only be debited once, lost {alice_loss}"
        assert treasury_gain > 0 and treasury_gain <= int(0.5 * UNIT), f"Treasury should only gain once, got {treasury_gain}"

        # 3. Taxed buy deduplication (DEX -> Bob)
        ts3 = now_ns + 2_000_000
        bob_before = balance(work, bob)

        res3 = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts3} }})',
            impersonate=dex,
        )
        assert "Ok" in res3, f"Taxed buy 1 failed: {res3}"

        res3_retry = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts3} }})',
            impersonate=dex,
        )
        assert "Err" in res3_retry and "Duplicate" in res3_retry["Err"], f"Taxed buy retry should be Duplicate: {res3_retry}"

        bob_gain = balance(work, bob) - bob_before
        assert bob_gain < 10 * UNIT, f"Bob should only be credited once, gained {bob_gain}"

        # 4. Unfunded DEX fails taxed buy with created_at_time, then gets funded and retries -> must still pay tax
        empty_dex = principal(205)
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{empty_dex}")')
        ts4 = now_ns + 3_000_000
        res4_fail = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts4} }})',
            impersonate=empty_dex,
        )
        assert "Err" in res4_fail, f"Unfunded DEX buy should fail, got {res4_fail}"

        mint(work, empty_dex, 20 * UNIT)
        treasury_before_4 = balance(work, treasury)
        res4_ok = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts4} }})',
            impersonate=empty_dex,
        )
        assert "Ok" in res4_ok, f"Funded DEX retry should succeed, got {res4_ok}"
        treasury_gain_4 = balance(work, treasury) - treasury_before_4
        assert treasury_gain_4 > 0, f"Tax was skipped on retry after failed tax leg! treasury_gain_4={treasury_gain_4}"

        # 5. Upgrade icg_ledger and retry ts4 -> must still return Duplicate
        run(work, "deploy", "--network", "local", "--no-wallet", "--upgrade-unchanged", "icg_ledger", "--argument", "(null)")
        res4_after_upgrade = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{bob}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts4} }})',
            impersonate=empty_dex,
        )
        assert "Err" in res4_after_upgrade and "Duplicate" in res4_after_upgrade["Err"], (
            f"Retry after upgrade should still be Duplicate! got {res4_after_upgrade}"
        )

        # 6. Exempt seller plain transfer -> remove exemption -> identical retry must return Duplicate
        exempt_seller = principal(206)
        mint(work, exempt_seller, 30 * UNIT)
        call(work, "icg_ledger", "admin_add_fee_exempt_account", f'(principal "{exempt_seller}")')
        ts5 = now_ns + 4_000_000
        res5_exempt = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{dex}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts5} }})',
            impersonate=exempt_seller,
        )
        assert "Ok" in res5_exempt, f"Exempt transfer failed: {res5_exempt}"

        call(work, "icg_ledger", "admin_remove_fee_exempt_account", f'(principal "{exempt_seller}")')
        res5_retry = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{dex}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts5} }})',
            impersonate=exempt_seller,
        )
        assert "Err" in res5_retry and "Duplicate" in res5_retry["Err"], (
            f"Retry after losing exemption should return Duplicate! got {res5_retry}"
        )

        # 7. Partial buy (tax succeeds, recipient leg fails) -> recipient becomes fee_exempt -> retry must still only deliver user_net
        partial_dex = principal(207)
        exempt_buyer = principal(208)
        call(work, "icg_ledger", "admin_add_dex", f'(principal "{partial_dex}")')
        mint(work, partial_dex, 1 * UNIT)  # enough for 0.5 ICG tax, not enough for 9.5 ICG user leg
        ts6 = now_ns + 5_000_000
        res6_partial = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{exempt_buyer}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts6} }})',
            impersonate=partial_dex,
        )
        assert "Err" in res6_partial, f"Partial buy should fail on recipient leg, got {res6_partial}"

        assert stats(work)["partial"] == 1, stats(work)
        upgrade(work)
        assert stats(work)["partial"] == 1, "Upgrade discarded a partial recipient payment"

        call(work, "icg_ledger", "admin_add_fee_exempt_account", f'(principal "{exempt_buyer}")')
        mint(work, partial_dex, 20 * UNIT)
        buyer_before = balance(work, exempt_buyer)
        res6_retry = call(
            work,
            "icg_ledger",
            "icrc1_transfer",
            f'(record {{ to = record {{ owner = principal "{exempt_buyer}"; subaccount = null }}; amount = {10 * UNIT}; fee = null; memo = null; from_subaccount = null; created_at_time = opt {ts6} }})',
            impersonate=partial_dex,
        )
        assert "Ok" in res6_retry, f"Partial buy retry failed: {res6_retry}"
        buyer_gain = balance(work, exempt_buyer) - buyer_before
        assert buyer_gain == 949_990_000, f"Partial buy retry ignored prior tax! Expected 949990000, got {buyer_gain}"

        print(f"PASS: taxed transfer deduplication (alice_loss={alice_loss}, dex_gain={dex_gain}, bob_gain={bob_gain}, treasury_gain_4={treasury_gain_4}, buyer_gain={buyer_gain})")
        test_retention(work, alice, bob, dex, treasury)


if __name__ == "__main__":
    main()
