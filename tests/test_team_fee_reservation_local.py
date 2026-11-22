#!/usr/bin/env python3
"""Check team-fee reservations using real local reward distributions.

Run: python3 tests/test_team_fee_reservation_local.py
Requires dfx and this checkout's cached Mops dependencies. The production
Token and Indexer run against the fault-injecting ICP ledger on a disposable,
project-local replica. A temporary hook only seeds the pending team liability;
preview, payout, pending-holder accounting and upgrade code stay unchanged.
"""

import json
import os
import shutil
import subprocess
import tempfile
import tomllib
from pathlib import Path

from test_distribution_payout_recovery_local import (
    FEE, ICP, ROOT, committed, credit, debt, set_actions, setup_build,
)
from test_top_rewarded_wallets_local import (
    account, call, free_port, local_env, mint, principal, run, start_replica,
)


def setup_reservation_build(work):
    setup_build(work)
    config_path = work / "dfx.json"
    config = json.loads(config_path.read_text())
    config["networks"] = {"local": {"type": "ephemeral"}}
    config_path.write_text(json.dumps(config))

    path = work / "src" / "backend" / "src" / "Indexer.mo"
    source = path.read_text()
    marker = "#admin_flush_pending_team_fee : () -> ();"
    assert source.count(marker) == 2, "Indexer ingress declarations changed"
    source = source.replace(marker, marker + "\n"
        "    #test_accrue_team_fee : () -> Nat;")
    hook = """
  // Test-only setup in the disposable copy; production paths remain unchanged.
  public shared ({ caller }) func test_accrue_team_fee(amount : Nat) : async () {
    assert_owner(caller);
    pending_team_fee_balance += amount;
  };
"""
    source = source.rstrip()
    assert source.endswith("}"), "Indexer actor closing brace changed"
    path.write_text(source[:-1] + hook + "\n}\n")


def balance(work, owner):
    return int(call(work, "faulty_icp", "icrc1_balance_of",
                    f"({account(owner)})", query=True))


def team_pending(work):
    return int(call(work, "indexer", "get_team_fee_stats",
                    query=True)["pendingAmount"])


def preview(work):
    return call(work, "indexer", "get_rewards_preview", "(0, 20)")


def check_payment(work, user, indexer, gross, reserved):
    shown = preview(work)
    assert int(shown["availableICP"]) == gross, shown
    assert int(shown["totalAccounts"]) == 1, shown
    assert len(shown["accounts"]) == 1, shown
    row = shown["accounts"][0]
    assert row["account"]["owner"] == user, row
    assert int(row["reward"]) == gross - FEE, row
    before = balance(work, user)
    sends = committed(work)
    result = call(work, "indexer", "distribute_rewards")
    assert int(result["successful"]) == 1, result
    assert int(result["failed"]) == 0, result
    assert int(result["availableICP"]) == gross, result
    assert int(result["distributedICP"]) == gross, result
    assert committed(work) == sends + 1
    assert balance(work, user) - before == gross - FEE
    assert balance(work, indexer) == reserved
    assert team_pending(work) == reserved
    assert debt(work, user) == 0


def check_blocked(work, user, indexer, reserved):
    shown = preview(work)
    assert int(shown["availableICP"]) == 0, shown
    assert not shown["accounts"], shown
    before = balance(work, user)
    held = balance(work, indexer)
    sends = committed(work)
    result = call(work, "indexer", "distribute_rewards")
    assert int(result["availableICP"]) == 0, result
    assert int(result["successful"]) == 0, result
    assert int(result["distributedICP"]) == 0, result
    assert committed(work) == sends
    assert balance(work, user) == before
    assert balance(work, indexer) == held
    assert team_pending(work) == reserved


def test_reservation(work, user, indexer):
    credit(work, indexer, 3 * ICP)
    call(work, "indexer", "test_accrue_team_fee", f"({ICP})")
    assert team_pending(work) == ICP
    run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
        "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
    assert team_pending(work) == ICP
    print("PASS: pending team liability survives an Indexer upgrade")

    check_payment(work, user, indexer, 2 * ICP, ICP)
    print("PASS: preview matches the paid net reward; team ICP remains reserved")

    check_blocked(work, user, indexer, ICP)
    print("PASS: reservation equal to the ledger balance sends no reward")

    call(work, "indexer", "test_accrue_team_fee", f"({ICP // 2})")
    reserved = 3 * ICP // 2
    check_blocked(work, user, indexer, reserved)
    print("PASS: reservation above the ledger balance returns zero without trapping")

    # A definite ledger rejection creates a holder debt. On the next round,
    # that debt uses only funds above the team reserve and is not counted twice.
    credit(work, indexer, 3 * ICP)
    available = 5 * ICP // 2
    set_actions(work, "Insufficient")
    sends = committed(work)
    before = balance(work, user)
    rejected = call(work, "indexer", "distribute_rewards")
    assert int(rejected["availableICP"]) == available, rejected
    assert int(rejected["successful"]) == 0, rejected
    assert int(rejected["failed"]) == 1, rejected
    assert debt(work, user) == available
    assert committed(work) == sends
    assert balance(work, user) == before
    assert balance(work, indexer) == 4 * ICP
    assert team_pending(work) == reserved
    set_actions(work)
    check_payment(work, user, indexer, available, reserved)
    print("PASS: unpaid holder reward retries once without consuming the team reserve")


def main():
    if not shutil.which("dfx"):
        raise SystemExit("dfx is required")
    if not (ROOT / ".mops").is_dir():
        raise SystemExit("Cached Mops dependencies are required: mops install")
    version = tomllib.loads((ROOT / "mops.toml").read_text())["toolchain"]["moc"]
    cached_moc = Path.home() / ".cache" / "mops" / "moc" / version / "moc"
    if not cached_moc.is_file():
        raise SystemExit(f"The pinned Motoko compiler is required: {cached_moc}")
    os.environ["DFX_MOC_PATH"] = str(cached_moc)

    with tempfile.TemporaryDirectory(prefix="icg-team-reservation-") as temp:
        work = Path(temp)
        setup_reservation_build(work)
        started = False
        try:
            start_replica(work, free_port())
            started = True
            run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
                "--argument", "(null)", timeout=300)
            run(work, "deploy", "--network", "local", "--no-wallet", "faulty_icp", timeout=300)
            run(work, "deploy", "--network", "local", "--no-wallet", "indexer", timeout=300)
            token = run(work, "canister", "--network", "local", "id", "icg_ledger")
            icp = run(work, "canister", "--network", "local", "id", "faulty_icp")
            indexer = run(work, "canister", "--network", "local", "id", "indexer")
            user = principal(750)
            call(work, "icg_ledger", "admin_init")
            call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
            mint(work, user, 10 * ICP)
            call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
            call(work, "indexer", "admin_set_icp_canister", f'(principal "{icp}")')
            call(work, "indexer", "admin_tick")
            test_reservation(work, user, indexer)
        finally:
            if started:
                subprocess.run(["dfx", "stop"], cwd=work, env=local_env(work),
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
