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


def queues(work):
    return call(work, "indexer", "get_unknown_transfers", query=True)


def committed(work):
    return int(call(work, "faulty_icp", "committed_count", query=True))


def test_recovery(work, user, indexer):
    # A first call stays outstanding while a second ingress tries to start a
    # round. The second must return without issuing another ledger transfer.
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
    assert committed(work) == 1
    assert not queues(work)["pending"]
    print("PASS: overlapping ingress did not start a second payout")

    # The ledger debits, then loses the response. A retry reports temporary
    # unavailability. The original outcome is still unknown, even though a
    # later retry returned an Err variant.
    credit(work, indexer, ICP)
    before = int(call(
        work, "faulty_icp", "icrc1_balance_of", f"({account(user)})", query=True))
    set_actions(work, "CommitThenReject", "Unavailable")
    round_two = call(work, "indexer", "distribute_rewards")
    assert int(round_two["distributionRound"]) == 2, round_two
    assert int(round_two["successful"]) == 0, round_two
    assert committed(work) == 2
    assert len(queues(work)["pending"]) == 1
    assert debt(work, user) == 0
    received = int(call(work, "faulty_icp", "icrc1_balance_of",
                        f"({account(user)})", query=True)) - before
    assert received == ICP - FEE, received

    # Simulate an upgrade while the stable journal still contains the debt.
    run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
        "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
    assert len(queues(work)["pending"]) == 1
    set_actions(work)
    call(work, "indexer", "distribute_rewards")
    assert not queues(work)["pending"]
    assert committed(work) == 2, "reconciliation paid a second time"
    assert dict(leaderboard(work))[user] == ICP - FEE + (ICP - FEE)
    stats = call(work, "indexer", "get_distribution_stats", query=True)
    assert int(stats["totalDistributedICP"]) == 2 * ICP, stats
    net = stats["netDistributedICP"]
    net_amount = int(net[0] if isinstance(net, list) else
                     net["Some"] if isinstance(net, dict) else net)
    assert net_amount == 2 * (ICP - FEE), stats
    settled = call(work, "indexer", "get_events_by_type",
                   "(variant { UnknownTransferSettled }, null, null, variant { No })",
                   query=True)
    assert settled, "late settlement has no filterable audit event"
    snapshot = call(work, "indexer", "get_distribution_snapshot", "(2)", query=True)
    assert int(snapshot["successful"]) == 0, snapshot  # as at round close
    print("PASS: uncertain debit survived upgrade and settled once via Duplicate")

    # A known rejection creates debt. Simulate the balance subsequently being
    # reduced so that only part of that debt can be paid. The remaining gross
    # claim survives, and a future transfer fee comes out of that claim.
    credit(work, indexer, ICP)
    set_actions(work, "Insufficient")
    failed = call(work, "indexer", "distribute_rewards")
    assert int(failed["failed"]) == 1, failed
    assert debt(work, user) == ICP
    call(work, "faulty_icp", "admin_debit", f"({account(indexer)}, {ICP // 2})")
    set_actions(work)
    partial = call(work, "indexer", "distribute_rewards")
    assert int(partial["successful"]) == 1, partial
    assert debt(work, user) == ICP // 2, debt(work, user)
    print("PASS: failed send and partial payment preserve the unpaid debt")

    # Repeat the partial payout with an ambiguous reply; the shortfall and
    # in-flight amount must live in different durable records.
    credit(work, indexer, ICP // 4)
    set_actions(work, "CommitThenReject", "Unavailable")
    partial_unknown = call(work, "indexer", "distribute_rewards")
    assert int(partial_unknown["successful"]) == 0, partial_unknown
    assert len(queues(work)["pending"]) == 1
    assert 0 < debt(work, user) < ICP
    count = committed(work)
    set_actions(work)
    call(work, "indexer", "distribute_rewards")
    assert committed(work) == count
    assert not queues(work)["pending"]
    assert 0 < debt(work, user) < ICP
    print("PASS: partial unknown transfer retains its separate shortfall")

    # An unanswered send that ages out of ledger deduplication cannot be
    # safely retried under a fresh timestamp. Keep it in the manual queue and
    # reserve the funds so the next round cannot spend the liability.
    credit(work, indexer, ICP // 4)
    set_actions(work, "RejectBefore", "Unavailable")
    call(work, "indexer", "distribute_rewards")
    assert len(queues(work)["pending"]) == 1
    count = committed(work)
    set_actions(work, "TooOld")
    call(work, "indexer", "distribute_rewards")
    queue = queues(work)
    assert not queue["pending"] and len(queue["needs_manual_check"]) == 1, queue
    assert committed(work) == count
    print("PASS: TooOld moves to manual review without spending reserved ICP")

    # A TooOld error from the first call has no earlier unanswered transfer.
    # It is a definite rejection and must restore debt, not enter manual review.
    manual_count = len(queue["needs_manual_check"])
    before_debt = debt(work, user)
    credit(work, indexer, ICP)
    set_actions(work, "TooOld")
    known_too_old = call(work, "indexer", "distribute_rewards")
    assert int(known_too_old["failed"]) == 1, known_too_old
    assert debt(work, user) > before_debt
    assert not queues(work)["pending"]
    assert len(queues(work)["needs_manual_check"]) == manual_count
    assert committed(work) == count
    print("PASS: first-call TooOld restores pending debt without manual review")

    # A holder can sell or burn every ICG token while an earlier failed payout
    # is still owed. No current holdings remain, but the debt must still pay.
    pending_only = debt(work, user)
    assert pending_only > FEE, pending_only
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
    credit(work, indexer, pending_only + ICP)
    set_actions(work)
    before_ghost = int(call(work, "faulty_icp", "icrc1_balance_of",
                            f"({account(user)})", query=True))
    ghost_round = call(work, "indexer", "distribute_rewards")
    after_ghost = int(call(work, "faulty_icp", "icrc1_balance_of",
                           f"({account(user)})", query=True))
    assert int(ghost_round["totalUserBalances"]) == 0, ghost_round
    assert int(ghost_round["successful"]) == 1, ghost_round
    assert after_ghost - before_ghost == pending_only - FEE
    assert debt(work, user) == 0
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
