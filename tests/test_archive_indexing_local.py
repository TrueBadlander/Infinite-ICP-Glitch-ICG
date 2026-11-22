#!/usr/bin/env python3
"""Verify archive account discovery and gap-safe cursors on an isolated replica.

Run: python3 tests/test_archive_indexing_local.py
Requires dfx and pinned Mops dependencies. No mainnet calls or repo state changes.
"""

import base64
import hashlib
import json
import os
import shutil
import socket
import subprocess
import tempfile
import tomllib
import zlib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def principal(number):
    raw = hashlib.sha224(f"icg-archive-test-{number}".encode()).digest() + b"\x02"
    chars = base64.b32encode(zlib.crc32(raw).to_bytes(4, "big") + raw).decode().rstrip("=").lower()
    return "-".join(chars[i : i + 5] for i in range(0, len(chars), 5))


def run(work, *args, timeout=180, succeeds=True):
    result = subprocess.run(["dfx", *args], cwd=work, text=True, capture_output=True,
                            env={**os.environ, "DFX_NETWORK": "local"}, timeout=timeout)
    if succeeds and result.returncode:
        raise AssertionError(f"dfx {' '.join(args)} failed:\n{result.stdout}\n{result.stderr}")
    if not succeeds:
        assert result.returncode, f"Expected rejection, got: {result.stdout}"
    return result.stdout.strip()


def call(work, canister, method, argument="()", *, query=False, succeeds=True):
    args = ["canister", "--network", "local", "call", canister, method, argument, "--output", "json"]
    if query:
        args.append("--query")
    output = run(work, *args, succeeds=succeeds)
    if not succeeds or not output:
        return None
    result = json.loads(output)
    return result[0] if isinstance(result, list) and len(result) == 1 else result


def account(owner):
    return f'record {{ owner = principal "{owner}"; subaccount = null }}'


def transaction(kind, owner, other=None):
    details = "amount = 1; memo = null; created_at_time = null"
    if kind == "mint":
        payload = f"to = {account(owner)}; {details}"
    elif kind == "transfer":
        payload = f"from = {account(owner)}; to = {account(other)}; fee = null; spender = null; {details}"
    elif kind == "burn":
        payload = f"from = {account(owner)}; spender = null; {details}"
    else:
        raise AssertionError(kind)
    fields = [f'kind = "{kind}"', "timestamp = 0 : nat64", "approve = null"]
    fields.extend(f"{field} = opt record {{ {payload} }}" if field == kind else f"{field} = null"
                  for field in ("mint", "transfer", "burn"))
    return "record { " + "; ".join(fields) + " }"


def history(work, transactions, first_live, archives, holdings):
    txs = "; ".join(transactions)
    ranges = "; ".join(f"record {{ start = {start}; length = {length} }}" for start, length in archives)
    balances = "; ".join(f"record {{ account = {account(owner)}; balance = {amount} }}"
                         for owner, amount in holdings.items())
    call(work, "ledger", "set_history", f"(vec {{ {txs} }}, {first_live}, vec {{ {ranges} }}, vec {{ {balances} }})")


def faults(work, *, limit=1000, reject=None, empty=None, balance=False, short=False):
    opt = lambda value: "null" if value is None else f"opt {value}"
    call(work, "ledger", "set_faults",
         f"({limit}, {opt(reject)}, {opt(empty)}, {str(balance).lower()}, {str(short).lower()})")


def cursor(work):
    value = call(work, "indexer", "status", query=True)["lastIndex"]
    if value is None or value == []:
        return None
    return int(value[0] if isinstance(value, list) else value)


def wallets(work):
    rows = call(work, "indexer", "get_nonzero_accounts_page", "(0, 100)", query=True)
    if isinstance(rows, dict):  # A single array item may be unwrapped by dfx.
        rows = [rows]
    return {row["account"]["owner"]: int(row["balance"]) for row in rows}


def tick(work, expected, *, succeeds=True):
    call(work, "indexer", "admin_tick", succeeds=succeeds)
    assert cursor(work) == expected, (cursor(work), expected)


def reset(work):
    call(work, "indexer", "admin_reset_sync_index")
    faults(work)


def main():
    if not shutil.which("dfx") or not (ROOT / ".mops").is_dir():
        raise SystemExit("Install dfx and the pinned Mops dependencies first.")
    moc_version = tomllib.loads((ROOT / "mops.toml").read_text())["toolchain"]["moc"]
    cached_moc = Path.home() / ".cache" / "mops" / "moc" / moc_version / "moc"
    if cached_moc.is_file():
        os.environ["DFX_MOC_PATH"] = str(cached_moc)
    with tempfile.TemporaryDirectory(prefix="icg-archive-local-") as temp:
        work = Path(temp)
        shutil.copytree(ROOT / "src", work / "src")
        shutil.copytree(ROOT / "tests" / "fixtures", work / "tests" / "fixtures")
        for filename in ("mops.toml", "mops.lock"):
            shutil.copy2(ROOT / filename, work / filename)
        (work / ".mops").symlink_to((ROOT / ".mops").resolve(), target_is_directory=True)
        # Use installed packages without modifying the user's optional Mops
        # toolchain wrappers or downloading dependencies during a test.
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
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        config = {
            "version": 1,
            "networks": {"local": {"bind": f"127.0.0.1:{port}", "type": "ephemeral"}},
            "defaults": {"build": {"packtool": "sh cached-sources.sh"}, "replica": {"subnet_type": "system"}},
            "canisters": {
                "ledger": {"type": "motoko", "main": "tests/fixtures/ArchiveLedger.mo"},
                "indexer": {"type": "motoko", "main": "src/backend/src/Indexer.mo", "args": "--incremental-gc"},
            },
        }
        (work / "dfx.json").write_text(json.dumps(config))
        try:
            with (work / "replica.log").open("w") as log:
                result = subprocess.run(["dfx", "start", "--background"], cwd=work, stdout=log,
                                        stderr=subprocess.STDOUT, timeout=90)
            assert result.returncode == 0, (work / "replica.log").read_text()
            run(work, "deploy", "--network", "local", "--no-wallet", timeout=300)
            ledger = run(work, "canister", "--network", "local", "id", "ledger")
            call(work, "indexer", "admin_set_token_canister", f'(principal "{ledger}")')
            users = [principal(i) for i in range(8)]
            # Keep archive holders above the ICG dust cutoff.
            amounts = {user: 10_000 + i for i, user in enumerate(users)}
            txs = [transaction("mint", users[0]), transaction("transfer", users[1], users[2]),
                   transaction("burn", users[3]), transaction("mint", users[4]),
                   transaction("transfer", users[5], users[6]), transaction("mint", users[7])]

            # Out-of-order references, mint/transfer/burn owners seen only in archives.
            history(work, txs, 4, [(2, 2), (0, 2)], amounts)
            faults(work, limit=1)
            tick(work, 0)
            assert wallets(work) == {users[0]: amounts[users[0]]}
            # Finish the first range, then receive a partial next range.
            tick(work, 2)
            assert set(wallets(work)) == set(users[:4])
            faults(work)
            tick(work, 5)
            assert wallets(work) == amounts
            tick(work, 5)
            print("PASS: legacy callback ABI, partial pages, archive-only holders, unordered archives and live tail")

            reset(work)
            faults(work, reject=2)
            tick(work, None, succeeds=False)
            faults(work)
            tick(work, 5)
            print("PASS: later archive rejection cannot skip earlier history or live transactions; retry succeeds")

            reset(work)
            faults(work, empty=2)
            tick(work, 1)
            tick(work, 1, succeeds=False)
            faults(work)
            tick(work, 5)
            print("PASS: empty archive page preserves the contiguous prefix and retries its missing index")

            reset(work)
            history(work, txs, 4, [(0, 2), (3, 1)], amounts)
            tick(work, 1)
            tick(work, 1, succeeds=False)
            history(work, txs, 4, [(0, 2), (2, 2)], amounts)
            tick(work, 5)
            print("PASS: archive descriptor gap cannot be crossed using a later archive or live first_index")

            reset(work)
            faults(work, balance=True)
            tick(work, None, succeeds=False)
            faults(work, short=True)
            tick(work, None, succeeds=False)
            faults(work)
            tick(work, 5)
            print("PASS: rejected or incomplete balance synchronization leaves the cursor retryable")

            reset(work)
            call(work, "indexer", "admin_set_sync_index", "(2)")
            tick(work, 5)
            print("PASS: a nonzero cursor resumes inside an archive range")

            reset(work)
            call(work, "ledger", "repeat_mint", f'(principal "{users[0]}", 505, 503)')
            tick(work, 499)
            tick(work, 504)
            print("PASS: archive reads respect the 500-transaction tick bound and continue into live history")

            reset(work)
            call(work, "ledger", "repeat_mint", f'(principal "{users[1]}", 1005, 0)')
            tick(work, 499)
            tick(work, 999)
            tick(work, 1004)
            tick(work, 1004)
            print("PASS: live-only ticks resume at nonzero offsets despite a global first_index of zero")
        finally:
            subprocess.run(["dfx", "stop"], cwd=work, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
