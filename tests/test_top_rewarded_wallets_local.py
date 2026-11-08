#!/usr/bin/env python3
"""Exercise cumulative net rewards against a disposable local replica.

Run from any directory: python3 tests/test_top_rewarded_wallets_local.py
Requires dfx and the project's already installed Mops dependencies.
"""

import base64
import hashlib
import json
import os
import shutil
import socket
import subprocess
import tempfile
import zlib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
HOLDINGS = (10, 20, 30, 40, 50, 60)  # ICG, with eight decimals
FUNDING = 10 * 100_000_000  # The local token also stands in for ICP.


def principal(number):
    # A deterministic 29-byte self-authenticating principal (28-byte hash + tag).
    raw = hashlib.sha224(f"icg-reward-test-{number}".encode()).digest() + b"\x02"
    encoded = base64.b32encode(zlib.crc32(raw).to_bytes(4, "big") + raw)
    chars = encoded.decode().rstrip("=").lower()
    return "-".join(chars[i : i + 5] for i in range(0, len(chars), 5))


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def run(cwd, *args, timeout=180):
    command = ["dfx", *args]
    result = subprocess.run(command, cwd=cwd, env=local_env(cwd), text=True,
                            capture_output=True, timeout=timeout)
    if result.returncode:
        raise AssertionError(f"{' '.join(command)} failed:\n{result.stdout}\n{result.stderr}")
    return result.stdout.strip()


def local_env(cwd):
    env = os.environ.copy()
    env["DFX_NETWORK"] = "local"
    return env


def start_replica(cwd, port):
    # dfx may leave a child holding stdout open; a file avoids a pipe hang.
    with tempfile.TemporaryFile(mode="w+t") as log:
        result = subprocess.run(
            ["dfx", "start", "--background", "--host", f"127.0.0.1:{port}"],
            cwd=cwd, env=local_env(cwd), stdout=log, stderr=subprocess.STDOUT,
            timeout=60,
        )
        if result.returncode:
            log.seek(0)
            raise AssertionError(f"local dfx start failed:\n{log.read()}")


def call(cwd, canister, method, argument=None, *, query=False):
    args = ["canister", "--network", "local", "call", canister, method]
    if argument is not None:
        args.append(argument)
    if query:
        args.append("--query")
    args += ["--output", "json"]
    output = run(cwd, *args)
    if not output:
        return None
    result = json.loads(output)
    return result[0] if isinstance(result, list) and len(result) == 1 else result


def account(owner):
    return f'record {{ owner = principal "{owner}"; subaccount = null }}'


def mint(cwd, owner, amount):
    result = call(
        cwd, "icg_ledger", "mint",
        f"(record {{ to = {account(owner)}; amount = {amount}; "
        "memo = null; created_at_time = null })",
    )
    assert "Ok" in result, f"mint to {owner} failed: {result}"


def balance(cwd, owner):
    return int(call(cwd, "icg_ledger", "icrc1_balance_of", f"({account(owner)})", query=True))


def leaderboard(cwd):
    result = call(cwd, "indexer", "get_top_rewarded_wallets", query=True)
    assert result["complete"] is True, result
    rows = [
        (entry["0"], int(entry["1"])) if isinstance(entry, dict)
        else (entry[0], int(entry[1]))
        for entry in result["wallets"]
    ]
    assert len(rows) <= 5, rows
    assert rows == sorted(rows, key=lambda row: (-row[1], row[0])), rows
    return rows


def check_round(cwd, users, cumulative, round_number):
    before = {user: balance(cwd, user) for user in users}
    result = call(cwd, "indexer", "distribute_rewards")
    assert int(result["distributionRound"]) == round_number, result
    assert int(result["successful"]) == len(users), result
    assert int(result["failed"]) == 0, result

    # The ledger balance delta is the actual net payment; no fee or pending
    # amount is counted. Derive the expected top five independently of events.
    received = {user: balance(cwd, user) - before[user] for user in users}
    assert all(amount > 0 for amount in received.values()), received
    for user, amount in received.items():
        cumulative[user] += amount
    expected = sorted(cumulative.items(), key=lambda row: (-row[1], row[0]))[:5]
    assert leaderboard(cwd) == expected, (leaderboard(cwd), expected)
    assert sum(received.values()) + 10_000 * len(users) == int(result["distributedICP"]), result
    print(f"PASS: round {round_number}: six paid, net totals and top five match ledger deltas")


def main():
    if not shutil.which("dfx"):
        raise SystemExit("dfx is required")
    if not (ROOT / ".mops").is_dir():
        raise SystemExit("Install the pinned Mops dependencies first: mops install")

    with tempfile.TemporaryDirectory(prefix="icg-rewards-local-") as temp:
        work = Path(temp)
        for filename in ("dfx.json", "mops.toml", "mops.lock"):
            shutil.copy2(ROOT / filename, work / filename)
        shutil.copytree(ROOT / "src", work / "src")
        shutil.copytree(ROOT / "canisters", work / "canisters")
        shutil.copytree(ROOT / ".mops", work / ".mops", symlinks=True)

        # Never use the repository's local canister state or the IC mainnet.
        assert not (work / ".dfx").exists()
        port = free_port()
        try:
            start_replica(work, port)
            run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger", "--argument", "(null)", timeout=300)
            run(work, "deploy", "--network", "local", "--no-wallet", "indexer", timeout=300)
            token = run(work, "canister", "--network", "local", "id", "icg_ledger")
            indexer = run(work, "canister", "--network", "local", "id", "indexer")

            call(work, "icg_ledger", "admin_init")
            call(work, "icg_ledger", "admin_set_bot_blocking", "(false)")
            users = [principal(i) for i in range(6)]
            for user, holding in zip(users, HOLDINGS):
                mint(work, user, holding * 100_000_000)
            call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
            call(work, "indexer", "admin_set_icp_canister", f'(principal "{token}")')
            call(work, "indexer", "admin_tick")
            assert not leaderboard(work), "new installation should have no rewarded wallets"

            cumulative = dict.fromkeys(users, 0)
            mint(work, indexer, FUNDING)
            check_round(work, users, cumulative, 1)
            assert users[0] not in dict(leaderboard(work)), "smallest first-round wallet should rank sixth"

            # The former sixth-place wallet grows. This tests the incremental
            # top-five update when a wallet outside the cache overtakes it.
            mint(work, users[0], 1_000 * 100_000_000)
            call(work, "indexer", "admin_tick")
            mint(work, indexer, FUNDING)
            check_round(work, users, cumulative, 2)
            assert users[0] in dict(leaderboard(work)), "former sixth-place wallet did not enter top five"

            before_upgrade = leaderboard(work)
            run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
                "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
            assert leaderboard(work) == before_upgrade, "ranking changed across upgrade"
            print("PASS: cumulative totals and ranking survive an Indexer upgrade")
        finally:
            subprocess.run(["dfx", "stop"], cwd=work, env=local_env(work),
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
