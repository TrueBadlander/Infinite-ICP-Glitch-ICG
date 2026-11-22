#!/usr/bin/env python3
"""Check the public distribution-progress query during real local payouts.

Run: python3 tests/test_distribution_progress_local.py
Uses the production Token and Indexer with a fault-injecting ICP ledger on a
temporary, project-local replica. No production source is changed.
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
    FEE, ICP, ROOT, committed, credit, debt, set_actions, setup_build,
)
from test_top_rewarded_wallets_local import (
    account, call, free_port, local_env, mint, principal, run, start_replica,
)


def progress(work, *, anonymous=False):
    if anonymous:
        value = json.loads(run(
            work, "--identity", "anonymous", "canister", "--network", "local",
            "call", "indexer", "is_distribution_in_progress", "--query",
            "--output", "json",
        ))
        return value[0] if isinstance(value, list) else value
    return call(work, "indexer", "is_distribution_in_progress", query=True)


def expect_progress(work, expected):
    # The UI query is public: an anonymous caller must see the same state as
    # the owner, including while the owner awaits a ledger transfer.
    assert progress(work) is expected
    assert progress(work, anonymous=True) is expected


def balance(work, owner):
    return int(call(work, "faulty_icp", "icrc1_balance_of",
                    f"({account(owner)})", query=True))


def test_progress(work, user, indexer):
    expect_progress(work, False)
    empty = call(work, "indexer", "distribute_rewards")
    assert int(empty["successful"]) == 0, empty
    expect_progress(work, False)
    print("PASS: owner and anonymous queries report idle before and after an unfunded round")

    credit(work, indexer, ICP)
    set_actions(work, "Hold")
    before_count = committed(work)
    before_balance = balance(work, user)
    with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
        first = pool.submit(call, work, "indexer", "distribute_rewards")
        try:
            deadline = time.monotonic() + 20
            while not call(work, "faulty_icp", "is_holding", query=True):
                assert time.monotonic() < deadline, "ledger never held the payout"
                time.sleep(0.05)
            expect_progress(work, True)

            overlapping = call(work, "indexer", "distribute_rewards")
            assert int(overlapping["totalAccounts"]) == 0, overlapping
            assert int(overlapping["successful"]) == 0, overlapping
            assert int(overlapping["distributedICP"]) == 0, overlapping
            assert committed(work) == before_count
            assert balance(work, user) == before_balance
            assert call(work, "faulty_icp", "is_holding", query=True) is True
            assert not first.done(), "held payout completed before ledger release"
            expect_progress(work, True)
            print("PASS: in-flight payout stays visible and an overlapping round cannot clear its lock")
        finally:
            # Always release the fixture, including after a failed assertion,
            # so the executor and disposable replica can shut down cleanly.
            call(work, "faulty_icp", "admin_release")
        completed = first.result(timeout=30)

    assert int(completed["successful"]) == 1, completed
    assert int(completed["distributionRound"]) == int(overlapping["distributionRound"])
    assert committed(work) == before_count + 1
    assert balance(work, user) - before_balance == ICP - FEE
    assert debt(work, user) == 0
    expect_progress(work, False)
    print("PASS: confirmed payout credits the wallet once and returns the progress query to idle")

    # A definite ledger rejection must release the distribution lock without
    # discarding the unpaid claim. The following round proves it can run again.
    credit(work, indexer, ICP)
    set_actions(work, "Insufficient")
    before_count = committed(work)
    before_balance = balance(work, user)
    failed = call(work, "indexer", "distribute_rewards")
    assert int(failed["failed"]) == 1 and int(failed["successful"]) == 0, failed
    assert committed(work) == before_count
    assert balance(work, user) == before_balance
    assert debt(work, user) == ICP
    expect_progress(work, False)
    print("PASS: rejected payout reports idle while preserving the unpaid reward")

    set_actions(work)
    recovered = call(work, "indexer", "distribute_rewards")
    assert int(recovered["successful"]) == 1, recovered
    assert int(recovered["distributionRound"]) == int(failed["distributionRound"]) + 1
    assert committed(work) == before_count + 1
    assert balance(work, user) - before_balance == ICP - FEE
    assert debt(work, user) == 0
    expect_progress(work, False)
    print("PASS: the next round pays the preserved debt and finishes idle")


def main():
    if not shutil.which("dfx") or not (ROOT / ".mops").is_dir():
        raise SystemExit("dfx and cached Mops dependencies are required")
    version = tomllib.loads((ROOT / "mops.toml").read_text())["toolchain"]["moc"]
    compiler = Path.home() / ".cache" / "mops" / "moc" / version / "moc"
    if not compiler.is_file():
        raise SystemExit(f"The pinned Motoko compiler is not cached: {compiler}")
    os.environ["DFX_MOC_PATH"] = str(compiler)

    with tempfile.TemporaryDirectory(prefix="icg-distribution-progress-") as temp:
        work = Path(temp)
        setup_build(work)
        config_path = work / "dfx.json"
        config = json.loads(config_path.read_text())
        config["networks"] = {"local": {"type": "ephemeral"}}
        config_path.write_text(json.dumps(config))
        try:
            start_replica(work, free_port())
            run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger",
                "--argument", "(null)", timeout=300)
            for name in ("faulty_icp", "indexer"):
                run(work, "deploy", "--network", "local", "--no-wallet", name, timeout=300)
            ids = {name: run(work, "canister", "--network", "local", "id", name)
                   for name in ("icg_ledger", "faulty_icp", "indexer")}
            user = principal(810)
            call(work, "icg_ledger", "admin_init")
            call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
            mint(work, user, 10 * ICP)
            call(work, "indexer", "admin_set_token_canister", f'(principal "{ids["icg_ledger"]}")')
            call(work, "indexer", "admin_set_icp_canister", f'(principal "{ids["faulty_icp"]}")')
            call(work, "indexer", "admin_tick")
            test_progress(work, user, ids["indexer"])
        finally:
            subprocess.run(["dfx", "stop"], cwd=work, env=local_env(work),
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
