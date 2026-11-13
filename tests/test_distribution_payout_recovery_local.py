#!/usr/bin/env python3
"""Fault-inject payout outcomes against a disposable local replica only.

Run: python3 tests/test_distribution_payout_recovery_local.py
The test builds from cached Mops packages and never targets the IC network.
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

from test_top_rewarded_wallets_local import (
    account, call, free_port, leaderboard, local_env, mint,
    principal, run, start_replica,
)


ROOT = Path(__file__).resolve().parents[1]
ICP = 100_000_000
FEE = 10_000


def setup_build(work):
    shutil.copytree(ROOT / "src", work / "src")
    shutil.copytree(ROOT / "canisters", work / "canisters")
    shutil.copytree(ROOT / ".mops", work / ".mops", symlinks=True)
    (work / "tests" / "fixtures").mkdir(parents=True)
    shutil.copy2(ROOT / "tests" / "fixtures" / "FaultyIcpLedger.mo",
                 work / "tests" / "fixtures" / "FaultyIcpLedger.mo")

    # This supplies cached package paths without changing the user's Mops
    # toolchain configuration or downloading packages during the test.
    flags = []
    for package in sorted((work / ".mops").glob("*@*")):
        if (package / "src").is_dir():
            flags.append(f"--package {package.name.split('@')[0]} .mops/{package.name}/src")
    for package in sorted((work / ".mops" / "_github").iterdir()):
        if (package / "src").is_dir() and not package.name.startswith("base-"):
            flags.append(f"--package {package.name.split('#')[0]} .mops/_github/{package.name}/src")
    (work / "cached-sources.sh").write_text(
        "#!/bin/sh\ncat <<'PACKAGES'\n" + "\n".join(flags) + "\nPACKAGES\n"
    )

    config = {
        "version": 1,
        "canisters": {
            "icg_ledger": {
                "type": "motoko", "main": "src/backend/src/Token.mo",
                "candid": "canisters/icg_ledger.did", "args": "-v --incremental-gc",
            },
            "indexer": {
                "type": "motoko", "main": "src/backend/src/Indexer.mo",
                "args": "-v --incremental-gc", "gzip": True,
            },
            "faulty_icp": {
                "type": "motoko", "main": "tests/fixtures/FaultyIcpLedger.mo",
            },
        },
        "defaults": {
            "build": {"packtool": "sh cached-sources.sh", "args": ""},
            "replica": {"subnet_type": "system"},
        },
    }
    (work / "dfx.json").write_text(json.dumps(config))


def set_actions(work, *names):
    values = "; ".join(f"variant {{ {name} }}" for name in names)
    call(work, "faulty_icp", "admin_set_actions", f"(vec {{ {values} }})")


def credit(work, owner, amount):
    call(work, "faulty_icp", "admin_credit", f"({account(owner)}, {amount})")


def debt(work, owner):
    return int(call(work, "indexer", "get_wallet_rewards",
                    f'(principal "{owner}")', query=True)["pending"])


def committed(work):
    return int(call(work, "faulty_icp", "committed_count", query=True))


def test_recovery(work, user, indexer):
    # Hold the first transfer while another ingress tries to distribute.
    credit(work, indexer, ICP)
    set_actions(work, "Hold")
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        first = pool.submit(call, work, "indexer", "distribute_rewards")
        deadline = time.monotonic() + 15
        while not call(work, "faulty_icp", "is_holding", query=True):
            assert time.monotonic() < deadline, "mock ledger never held the transfer"
            time.sleep(0.05)
        overlapping = call(work, "indexer", "distribute_rewards")
        assert int(overlapping["successful"]) == 0, overlapping
        assert int(overlapping["distributionRound"]) == 1, overlapping
        call(work, "faulty_icp", "admin_release")
        completed = first.result(timeout=30)
    assert int(completed["successful"]) == 1, completed
    assert int(completed["distributionRound"]) == 1, completed
    assert committed(work) == 1
    assert debt(work, user) == 0
    assert int(call(work, "faulty_icp", "icrc1_balance_of",
                    f"({account(user)})", query=True)) == ICP - FEE
    print("PASS: overlapping ingress did not start a second payout")

    # A definite failure creates one gross pending claim. Repeating the same
    # failed payout must neither allocate the held ICP again nor double debt.
    credit(work, indexer, ICP)
    set_actions(work, "Insufficient")
    failed = call(work, "indexer", "distribute_rewards")
    assert int(failed["failed"]) == 1, failed
    assert debt(work, user) == ICP
    assert committed(work) == 1
    set_actions(work, "Insufficient")
    failed_again = call(work, "indexer", "distribute_rewards")
    assert int(failed_again["failed"]) == 1, failed_again
    assert debt(work, user) == ICP, "a repeated failure counted old debt again"
    assert committed(work) == 1
    print("PASS: repeated known failures preserve one pending claim")

    # Reduce the ledger balance below the pending claim. Only half can be
    # paid, and the remaining gross claim must survive for another round.
    call(work, "faulty_icp", "admin_debit", f"({account(indexer)}, {ICP // 2})")
    set_actions(work)
    before = int(call(work, "faulty_icp", "icrc1_balance_of",
                      f"({account(user)})", query=True))
    partial = call(work, "indexer", "distribute_rewards")
    assert int(partial["successful"]) == 1, partial
    assert debt(work, user) == ICP // 2, debt(work, user)
    assert committed(work) == 2
    after = int(call(work, "faulty_icp", "icrc1_balance_of",
                     f"({account(user)})", query=True))
    assert after - before == ICP // 2 - FEE
    print("PASS: partial payment preserves exactly the unpaid shortfall")

    # Selling or burning all ICG must not forfeit a previously owed reward.
    pending_only = debt(work, user)
    token_balance = int(call(work, "icg_ledger", "icrc1_balance_of",
                             f"({account(user)})", query=True))
    burned = json.loads(run(
        work, "canister", "--network", "local", "call", "icg_ledger", "burn",
        "(record { amount = " + str(token_balance) +
        "; from_subaccount = null; memo = null; created_at_time = null })",
        "--impersonate", user, "--output", "json",
    ))
    assert "Ok" in str(burned), burned
    call(work, "indexer", "admin_tick")
    assert int(call(work, "icg_ledger", "icrc1_balance_of",
                    f"({account(user)})", query=True)) == 0
    credit(work, indexer, pending_only)
    preview = call(work, "indexer", "get_rewards_preview", "(0, 10)")
    assert int(preview["totalUserBalances"]) == 0, preview
    assert int(preview["totalAccounts"]) == 1, preview
    assert len(preview["accounts"]) == 1, preview
    row = preview["accounts"][0]
    assert row["account"]["owner"] == user, row
    assert int(row["balance"]) == 0, row
    assert int(row["reward"]) == pending_only - FEE, row
    assert debt(work, user) == pending_only
    assert committed(work) == 2
    print("PASS: pending-only preview includes a zero-holding wallet")

    set_actions(work)
    before = int(call(work, "faulty_icp", "icrc1_balance_of",
                      f"({account(user)})", query=True))
    ghost_round = call(work, "indexer", "distribute_rewards")
    after = int(call(work, "faulty_icp", "icrc1_balance_of",
                     f"({account(user)})", query=True))
    assert int(ghost_round["totalUserBalances"]) == 0, ghost_round
    assert int(ghost_round["successful"]) == 1, ghost_round
    assert after - before == pending_only - FEE
    assert debt(work, user) == 0
    assert committed(work) == 3
    print("PASS: zero-holding wallet receives its outstanding pending reward")


def main():
    if not shutil.which("dfx"):
        raise SystemExit("dfx is required")
    if not (ROOT / ".mops").is_dir():
        raise SystemExit("Cached Mops dependencies are required: mops install")

    # Use the compiler pinned by this checkout when Mops cached it but its
    # optional shell toolchain wrapper has not been initialized.
    moc_version = tomllib.loads((ROOT / "mops.toml").read_text())["toolchain"]["moc"]
    cached_moc = Path.home() / ".cache" / "mops" / "moc" / moc_version / "moc"
    if cached_moc.is_file():
        os.environ["DFX_MOC_PATH"] = str(cached_moc)

    with tempfile.TemporaryDirectory(prefix="icg-payout-recovery-") as temp:
        work = Path(temp)
        setup_build(work)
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
            user = principal(100)
            call(work, "icg_ledger", "admin_init")
            call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
            mint(work, user, 10 * ICP)
            call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
            call(work, "indexer", "admin_set_icp_canister", f'(principal "{icp}")')
            call(work, "indexer", "admin_tick")
            test_recovery(work, user, indexer)
        finally:
            if started:
                subprocess.run(["dfx", "stop"], cwd=work, env=local_env(work),
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
