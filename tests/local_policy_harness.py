"""Disposable local replica helpers for economic-policy regression tests."""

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
TOKEN_NAME = "icg_ledger"
INDEXER_NAME = "indexer"


def principal(number):
    raw = hashlib.sha224(f"icg-policy-test-{number}".encode()).digest() + b"\x02"
    encoded = base64.b32encode(zlib.crc32(raw).to_bytes(4, "big") + raw)
    chars = encoded.decode().rstrip("=").lower()
    return "-".join(chars[i : i + 5] for i in range(0, len(chars), 5))


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def local_env():
    env = os.environ.copy()
    env["DFX_NETWORK"] = "local"
    return env


def run(work, *args, timeout=300, expect_error=False):
    command = ["dfx", *args]
    result = subprocess.run(command, cwd=work, env=local_env(), text=True,
                            capture_output=True, timeout=timeout)
    if expect_error:
        assert result.returncode, f"Expected rejection: {' '.join(command)}\n{result.stdout}"
        return result.stderr + result.stdout
    if result.returncode:
        raise AssertionError(f"{' '.join(command)} failed:\n{result.stdout}\n{result.stderr}")
    return result.stdout.strip()


def call(work, canister, method, argument=None, *, query=False, impersonate=None,
         expect_error=False):
    args = ["canister", "--network", "local", "call", canister, method]
    if argument is not None:
        args.append(argument)
    if query:
        args.append("--query")
    if impersonate is not None:
        args.extend(["--impersonate", impersonate])
    args.extend(["--output", "json"])
    output = run(work, *args, expect_error=expect_error)
    if expect_error:
        return output
    if not output:
        return None
    return json.loads(output)


def account(owner):
    return f'record {{ owner = principal "{owner}"; subaccount = null }}'


def mint(work, owner, amount):
    result = call(work, TOKEN_NAME, "mint",
                  f"(record {{ to = {account(owner)}; amount = {amount}; "
                  "memo = null; created_at_time = null })")
    assert "Ok" in result, result


def balance(work, owner):
    return int(call(work, TOKEN_NAME, "icrc1_balance_of", f"({account(owner)})", query=True))


class Replica:
    def __init__(self):
        self.temp = None
        self.work = None

    def __enter__(self):
        assert shutil.which("dfx"), "dfx is required"
        assert (ROOT / ".mops").is_dir(), "Install pinned dependencies with mops install"
        self.temp = tempfile.TemporaryDirectory(prefix="icg-policy-local-")
        self.work = Path(self.temp.name)
        try:
            config = {
                "version": 1,
                "canisters": {
                    TOKEN_NAME: {"type": "motoko", "main": "src/backend/src/Token.mo",
                                 "args": "--incremental-gc", "candid": "canisters/icg_ledger.did"},
                    INDEXER_NAME: {"type": "motoko", "main": "src/backend/src/Indexer.mo",
                                   "args": "--incremental-gc"},
                },
                "defaults": {"build": {"packtool": "mops sources", "args": ""},
                             "replica": {"subnet_type": "system"}},
            }
            (self.work / "dfx.json").write_text(json.dumps(config))
            for name in ("mops.toml", "mops.lock"):
                shutil.copy2(ROOT / name, self.work / name)
            for name in ("src", "canisters"):
                shutil.copytree(ROOT / name, self.work / name)
            shutil.copytree(ROOT / ".mops", self.work / ".mops", symlinks=True)
            port = free_port()
            with tempfile.TemporaryFile(mode="w+t") as log:
                started = subprocess.run(
                    ["dfx", "start", "--background", "--host", f"127.0.0.1:{port}"],
                    cwd=self.work, env=local_env(), stdout=log, stderr=subprocess.STDOUT,
                    timeout=60,
                )
                if started.returncode:
                    log.seek(0)
                    raise AssertionError(f"local dfx start failed:\n{log.read()}")
            return self.work
        except BaseException:
            self.temp.cleanup()
            raise

    def __exit__(self, _type, _value, _traceback):
        try:
            if self.work is not None:
                subprocess.run(["dfx", "stop"], cwd=self.work, env=local_env(),
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
        finally:
            if self.temp is not None:
                self.temp.cleanup()
