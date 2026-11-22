#!/usr/bin/env python3
"""Exercise team-fee recovery against fault-injecting local ledger canisters.

Run: python3 tests/test_team_fee_recovery_local.py
Requires dfx and this checkout's cached Mops dependencies. Nothing is deployed
to mainnet. Test-only hooks are added to a temporary copy of the Indexer so the
real send helper and admin wrapper can be tested without a mock swap pool.
"""

import concurrent.futures
import json
import os
import shutil
import subprocess
import tempfile
import time
import tomllib
from pathlib import Path

from test_distribution_payout_recovery_local import (
    FEE, ICP, ROOT, committed, credit, set_actions, setup_build,
)
from test_top_rewarded_wallets_local import (
    account, call, free_port, local_env, principal, run, start_replica,
)


def setup_team_build(work):
    setup_build(work)
    config_path = work / "dfx.json"
    config = json.loads(config_path.read_text())
    del config["canisters"]["icg_ledger"]
    config["canisters"]["other_icp"] = dict(config["canisters"]["faulty_icp"])
    config["networks"] = {"local": {"type": "ephemeral"}}
    config_path.write_text(json.dumps(config))

    # Extend only the disposable actor's interface. The hooks accrue an owed
    # team share and invoke the production helper with the automatic memo.
    # They do not implement or replace any transfer/reconciliation logic.
    path = work / "src" / "backend" / "src" / "Indexer.mo"
    source = path.read_text()
    marker = "#admin_flush_pending_team_fee : () -> ();"
    assert source.count(marker) == 2, "Indexer ingress declarations changed"
    source = source.replace(marker, marker + "\n"
        "    #test_accrue_team_fee : () -> Nat;\n"
        "    #test_auto_team_fee : () -> Nat;")
    hooks = """
  // Local regression hooks; never written into the production source tree.
  public shared ({ caller }) func test_accrue_team_fee(amount : Nat) : async () {
    assert_owner(caller);
    pending_team_fee_balance += amount;
  };

  public shared ({ caller }) func test_auto_team_fee(amount : Nat) : async Result.Result<Nat, Text> {
    assert_owner(caller);
    pending_team_fee_balance += amount;
    await* send_pending_team_fee(
      Memos.teamFee(distribution_round + 1),
      distribution_round + 1,
      pending_team_fee_balance,
    );
  };
"""
    source = source.rstrip()
    assert source.endswith("}"), "Indexer actor closing brace changed"
    path.write_text(source[:-1] + hooks + "\n}\n")


def optional(value):
    if value is None or value == [] or value == {"None": None}:
        return None
    if isinstance(value, list):
        assert len(value) == 1, value
        return value[0]
    if isinstance(value, dict) and "Some" in value:
        return value["Some"]
    return value


def journal(work):
    return optional(call(work, "indexer", "get_pending_team_transfer", query=True))


def stats(work):
    return call(work, "indexer", "get_team_fee_stats", query=True)


def pending(work):
    return int(stats(work)["pendingAmount"])


def balance(work, owner, ledger="faulty_icp"):
    return int(call(work, ledger, "icrc1_balance_of", f"({account(owner)})", query=True))


def accrue(work, amount):
    call(work, "indexer", "test_accrue_team_fee", f"({amount})")


def flush(work):
    return call(work, "indexer", "admin_flush_pending_team_fee")


def auto_send(work, accrued=0):
    return call(work, "indexer", "test_auto_team_fee", f"({accrued})")


def expect(result, variant):
    assert isinstance(result, dict) and variant in result, result
    return result[variant]


def wait_for_hold(work):
    deadline = time.monotonic() + 20
    while not call(work, "faulty_icp", "is_holding", query=True):
        assert time.monotonic() < deadline, "mock ledger never held the transfer"
        time.sleep(0.05)


def test_recovery(work, team, other_team, indexer, ledger, other_ledger):
    credit(work, indexer, 20 * ICP)
    expect(flush(work), "err")  # Precondition failure must not latch the lock.
    call(work, "indexer", "admin_set_team_fee_account", f"({account(team)})")

    # The first transfer commits but its reply is lost. Temporary retry errors
    # preserve the exact request; an upgrade and changed settings must not route
    # the original transfer to another ledger, recipient, fee or memo.
    accrue(work, ICP)
    set_actions(work, "CommitThenReject")
    expect(flush(work), "err")
    first = journal(work)
    assert first is not None and not first["needs_manual_check"], first
    assert int(first["amount"]) == ICP - FEE and int(first["fee"]) == FEE, first
    assert int(first["created_at_time"]) > 0, first
    assert pending(work) == ICP and committed(work) == 1
    assert balance(work, team) == ICP - FEE
    assert int(stats(work)["totalDistributed"]) == 0

    set_actions(work, "Unavailable")
    expect(flush(work), "err")
    assert journal(work) == first and pending(work) == ICP
    run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
        "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
    assert journal(work) == first and pending(work) == ICP

    call(work, "indexer", "admin_set_team_fee_account", f"({account(other_team)})")
    call(work, "indexer", "admin_set_icp_canister", f'(principal "{other_ledger}")')
    call(work, "indexer", "admin_set_token_fees", f"({FEE}, {2 * FEE})")
    set_actions(work)
    expect(flush(work), "ok")
    assert journal(work) is None and pending(work) == 0
    assert committed(work) == 1, "lost response caused a second debit"
    assert int(call(work, "other_icp", "committed_count", query=True)) == 0
    assert balance(work, other_team) == 0 and balance(work, other_team, "other_icp") == 0
    settled = stats(work)
    assert int(settled["totalDistributed"]) == ICP - FEE, settled
    assert int(settled["totalCollectedGross"]) == ICP, settled
    expect(flush(work), "err")
    assert stats(work) == settled, "repeat flush counted the confirmed payment twice"
    print("PASS: lost reply survives retries, upgrades and config changes; Duplicate settles once")

    call(work, "indexer", "admin_set_icp_canister", f'(principal "{ledger}")')
    call(work, "indexer", "admin_set_team_fee_account", f"({account(team)})")
    call(work, "indexer", "admin_set_token_fees", f"({FEE}, {FEE})")

    # An automatic send rejects before debit. A manual retry must reuse the
    # automatic request, including its memo, and must not find a stuck lock.
    set_actions(work, "RejectBefore")
    expect(auto_send(work, ICP), "err")
    second = journal(work)
    assert second is not None and pending(work) == ICP
    assert second["memo"] != first["memo"], (first, second)
    before = balance(work, team)
    set_actions(work)
    expect(flush(work), "ok")
    assert journal(work) is None and pending(work) == 0
    assert committed(work) == 2 and balance(work, team) - before == ICP - FEE
    print("PASS: rejected automatic call releases the lock and retries through the admin path")

    # Hold a manual flush while a new swap accrues more fees. Its attempted
    # automatic send must share the lock, and the successful old flush may
    # subtract only the amount it captured before awaiting the ledger.
    accrue(work, ICP)
    set_actions(work, "Hold")
    before_count = committed(work)
    before = balance(work, team)
    with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
        first_call = pool.submit(flush, work)
        try:
            wait_for_hold(work)
            held = journal(work)
            assert int(held["amount"]) + int(held["fee"]) == ICP, held
            expect(auto_send(work, ICP // 2), "err")
            expect(flush(work), "err")
            assert pending(work) == ICP + ICP // 2 and journal(work) == held
        finally:
            call(work, "faulty_icp", "admin_release")
        expect(first_call.result(timeout=30), "ok")
    assert pending(work) == ICP // 2, "in-flight flush erased newly accrued team fees"
    assert committed(work) == before_count + 1
    assert balance(work, team) - before == ICP - FEE
    expect(auto_send(work), "ok")
    assert pending(work) == 0 and journal(work) is None
    assert balance(work, team) - before == ICP + ICP // 2 - 2 * FEE
    print("PASS: manual flush and automatic send share a lock; new fees remain owed")

    # Repeat in the opposite direction so the automatic helper must actually
    # acquire the lock too, rather than merely respect a manual flush's lock.
    set_actions(work, "Hold")
    before_count = committed(work)
    with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
        first_call = pool.submit(auto_send, work, ICP)
        try:
            wait_for_hold(work)
            expect(flush(work), "err")
            expect(auto_send(work, ICP // 4), "err")
        finally:
            call(work, "faulty_icp", "admin_release")
        expect(first_call.result(timeout=30), "ok")
    assert pending(work) == ICP // 4 and committed(work) == before_count + 1
    expect(flush(work), "ok")
    assert pending(work) == 0 and journal(work) is None
    print("PASS: automatic transfer also blocks overlapping manual and automatic sends")

    # A definite error on the first attempt retains debt without retaining an
    # uncertain attempt. Both an ordinary error and first-call TooOld may be
    # followed by a fresh successful attempt.
    for action in ("Insufficient", "TooOld"):
        accrue(work, ICP)
        before_count = committed(work)
        set_actions(work, action)
        expect(flush(work), "err")
        assert journal(work) is None and pending(work) == ICP
        set_actions(work)
        expect(flush(work), "ok")
        assert pending(work) == 0 and committed(work) == before_count + 1
    print("PASS: definite first-call rejection retains the debt and releases the lock")

    # An older unknown outcome is different: TooOld cannot prove the first
    # send failed. Leave it reserved for manual review, even if more fees accrue.
    accrue(work, ICP)
    set_actions(work, "RejectBefore")
    expect(flush(work), "err")
    old = journal(work)
    before_count = committed(work)
    set_actions(work, "TooOld")
    expect(flush(work), "err")
    manual = journal(work)
    assert manual is not None and manual["needs_manual_check"], manual
    assert {k: v for k, v in manual.items() if k != "needs_manual_check"} == {
        k: v for k, v in old.items() if k != "needs_manual_check"
    }
    set_actions(work)
    expect(auto_send(work, ICP // 2), "err")
    expect(flush(work), "err")
    assert journal(work) == manual and pending(work) == ICP + ICP // 2
    assert committed(work) == before_count, "manual-review attempt was replaced with a fresh transfer"
    print("PASS: expired unknown transfer stays reserved and blocks fresh transfers")


def main():
    if not shutil.which("dfx") or not (ROOT / ".mops").is_dir():
        raise SystemExit("dfx and cached Mops dependencies are required")
    version = tomllib.loads((ROOT / "mops.toml").read_text())["toolchain"]["moc"]
    compiler = Path.home() / ".cache" / "mops" / "moc" / version / "moc"
    if compiler.is_file():
        os.environ["DFX_MOC_PATH"] = str(compiler)

    with tempfile.TemporaryDirectory(prefix="icg-team-fee-recovery-") as temp:
        work = Path(temp)
        setup_team_build(work)
        started = False
        try:
            start_replica(work, free_port())
            started = True
            for name in ("faulty_icp", "other_icp", "indexer"):
                run(work, "deploy", "--network", "local", "--no-wallet", name, timeout=300)
            ids = {name: run(work, "canister", "--network", "local", "id", name)
                   for name in ("faulty_icp", "other_icp", "indexer")}
            call(work, "indexer", "admin_set_icp_canister", f'(principal "{ids["faulty_icp"]}")')
            test_recovery(work, principal(700), principal(701), ids["indexer"],
                          ids["faulty_icp"], ids["other_icp"])
        finally:
            if started:
                subprocess.run(["dfx", "stop"], cwd=work, env=local_env(work),
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
