#!/usr/bin/env python3
"""Exercise wallet reward storage and top-five totals on a disposable replica.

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
FEE = 10_000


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


def tuple_values(entry, length):
    return [entry[str(i)] for i in range(length)] if isinstance(entry, dict) else entry


def leaderboard(cwd, canister="indexer"):
    result = call(cwd, canister, "get_top_rewarded_wallets", query=True)
    assert result["complete"] is True, result
    rows = [
        (row[0], int(row[1]))
        for entry in result["wallets"]
        for row in [tuple_values(entry, 2)]
    ]
    assert len(rows) <= 5, rows
    assert rows == sorted(rows, key=lambda row: (-row[1], row[0])), rows
    return rows


def check_records(cwd, cumulative, last_paid, latest_round, canister="indexer"):
    # This stage exposes only the pre-existing total-only leaderboard query.
    # The new per-wallet and last-payment query fields arrive separately.
    top = call(cwd, canister, "get_top_rewarded_wallets", query=True)
    assert set(top) == {"complete", "wallets"}, top
    expected = sorted(cumulative.items(), key=lambda row: (-row[1], row[0]))[:5]
    assert leaderboard(cwd, canister) == expected, (top, expected)


def check_stats(cwd, cumulative, gross, round_number, canister="indexer"):
    result = call(cwd, canister, "get_distribution_stats", query=True)
    assert int(result["totalDistributedICP"]) == gross, result
    assert int(result["totalRoundsCompleted"]) == round_number, result
    return result


def check_round(cwd, users, cumulative, last_paid, gross, round_number, paid_users=None):
    paid_users = set(users if paid_users is None else paid_users)
    before = {user: balance(cwd, user) for user in users}
    result = call(cwd, "indexer", "distribute_rewards")
    assert int(result["distributionRound"]) == round_number, result
    assert int(result["successful"]) == len(paid_users), result
    assert int(result["failed"]) == 0, result

    # The ledger balance delta is the actual net payment; no fee or pending
    # amount is counted. Derive the expected top five independently of events.
    received = {user: balance(cwd, user) - before[user] for user in users}
    assert {user for user, amount in received.items() if amount > 0} == paid_users, received
    assert all(amount >= 0 for amount in received.values()), received
    for user, amount in received.items():
        cumulative[user] += amount
        if amount:
            last_paid[user] = (round_number, amount)
    round_gross = sum(received.values()) + FEE * len(paid_users)
    assert round_gross == int(result["distributedICP"]), result
    gross += round_gross
    check_records(cwd, cumulative, last_paid, round_number)
    check_stats(cwd, cumulative, gross, round_number)
    print(f"PASS: round {round_number}: leaderboard totals and gross payouts match independent ledger deltas")
    return gross


def check_migrated_map_payouts(cwd, canister, cumulative, round_number):
    # Checking a saved top-five cache alone cannot prove the underlying map
    # was migrated. New payments must add to the stored lifetime totals.
    token = run(cwd, "canister", "--network", "local", "id", "icg_ledger")
    indexer = run(cwd, "canister", "--network", "local", "id", canister)
    call(cwd, canister, "admin_set_token_canister", f'(principal "{token}")')
    call(cwd, canister, "admin_set_icp_canister", f'(principal "{token}")')
    call(cwd, canister, "admin_tick")
    expected = dict(cumulative)
    checked = set()
    last_paid = dict.fromkeys(cumulative, (0, 0))
    boosted = None
    for offset in (1, 2):
        if offset == 2:
            # Force the one wallet still outside the top-five result into the
            # cache, so all six migrated map entries are checked after updates.
            hidden = set(expected) - checked
            assert len(hidden) == 1, hidden
            boosted = hidden.pop()
            mint(cwd, boosted, 10_000 * 100_000_000)
            call(cwd, canister, "admin_tick")
        before = {user: balance(cwd, user) for user in expected}
        mint(cwd, indexer, FUNDING if offset == 1 else 10 * FUNDING)
        result = call(cwd, canister, "distribute_rewards")
        assert int(result["distributionRound"]) == round_number + offset, result
        assert int(result["successful"]) == len(expected), result
        assert int(result["failed"]) == 0, result
        received = {user: balance(cwd, user) - before[user] for user in expected}
        assert all(amount > 0 for amount in received.values()), received
        assert int(result["distributedICP"]) == sum(received.values()) + FEE * len(expected)
        for user, amount in received.items():
            expected[user] += amount
        check_records(cwd, expected, last_paid, round_number + offset, canister)
        checked.update(user for user, _ in leaderboard(cwd, canister))
        if boosted is not None:
            assert boosted in dict(leaderboard(cwd, canister)), "boosted wallet did not enter top five"
    assert checked == set(cumulative), (checked, cumulative)
    print("PASS: new payouts retain all six migrated wallet totals, including an uncached wallet")


def check_snapshot_upgrade(cwd, config, cumulative, last_paid, gross, round_number, *, migrated):
    # This fixture uses the original stable field names and types, but contains
    # no reward algorithm or event history. Its totals come from ledger balance
    # deltas above. This tests the real Indexer's storage upgrade without a dependency
    # on an unpublished Git commit or keeping a second Indexer implementation.
    rows = ",\n".join(f'(Principal.fromText("{user}"), {amount})'
                       for user, amount in cumulative.items())
    top = ",\n".join(f'(Principal.fromText("{user}"), {amount})'
                      for user, amount in sorted(cumulative.items(), key=lambda row: (-row[1], row[0]))[:5])
    records = ",\n".join(
        f'(Principal.fromText("{user}"), {{ total = {amount}; '
        f'lastRound = {last_paid[user][0]}; lastAmount = {last_paid[user][1]} }})'
        for user, amount in cumulative.items()
    )
    # The record-format fixture has already migrated its rewards, but retains
    # stale false flags. Queries must expose those records without a new round.
    stored_rewards = (
        '  stable var rewarded_wallet_totals_snapshot : [(Principal, Nat)] = [];\n'
        '  stable var rewarded_wallet_records_snapshot : [(Principal, '
        '{ total : Nat; lastRound : Nat; lastAmount : Nat })] = [' + records + '];'
        if migrated else
        '  stable var rewarded_wallet_totals_snapshot : [(Principal, Nat)] = [' + rows + '];'
    )
    fixture = '''import Principal "mo:base/Principal";
shared persistent actor class StoredRewardIndexer() {
STORED_REWARDS
  stable var top_rewarded_wallets : [(Principal, Nat)] = [TOP];
  stable var reward_totals_initialized : Bool = false;
  stable var reward_totals_complete : Bool = false;
LAST_PAYMENT_FLAG
  stable var distribution_round : Nat = ROUND;
  stable var total_user_rewards_distributed : Nat = GROSS;
  public query func get_top_rewarded_wallets() : async {
    complete : Bool; wallets : [(Text, Nat)]
  } { { complete = reward_totals_initialized and reward_totals_complete; wallets = [] } };
};
'''.replace("STORED_REWARDS", stored_rewards).replace("LAST_PAYMENT_FLAG",
    "  stable var reward_last_payment_backfilled : Bool = false;" if migrated else "").replace("TOP", top).replace("ROUND", str(round_number)).replace("GROSS", str(gross))
    canister = "migrated_indexer" if migrated else "legacy_indexer"
    fixture_path = f"{canister}.mo"
    (cwd / fixture_path).write_text(fixture)
    config["canisters"][canister] = {
        "type": "motoko", "main": fixture_path, "args": "-v --incremental-gc", "gzip": True,
    }
    (cwd / "dfx.json").write_text(json.dumps(config))
    run(cwd, "deploy", "--network", "local", "--no-wallet", canister, timeout=300)
    assert call(cwd, canister, "get_top_rewarded_wallets", query=True)["complete"] is False
    config["canisters"][canister]["main"] = "src/backend/src/Indexer.mo"
    (cwd / "dfx.json").write_text(json.dumps(config))
    run(cwd, "deploy", "--network", "local", "--no-wallet", canister, "--mode", "upgrade", timeout=300)
    expected_last_paid = last_paid if migrated else dict.fromkeys(cumulative, (0, 0))
    check_records(cwd, cumulative, expected_last_paid, round_number, canister)
    check_stats(cwd, cumulative, gross, round_number, canister)
    run(cwd, "deploy", "--network", "local", "--no-wallet", canister,
        "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
    check_records(cwd, cumulative, expected_last_paid, round_number, canister)
    check_stats(cwd, cumulative, gross, round_number, canister)
    label = "migrated records" if migrated else "legacy totals"
    print(f"PASS: {label} with stale false flags are visible before the next payout; repeated upgrade preserves rewards")
    check_migrated_map_payouts(cwd, canister, cumulative, round_number)


def main():
    if not shutil.which("dfx"):
        raise SystemExit("dfx is required")
    if not (ROOT / ".mops").is_dir():
        raise SystemExit("Install the pinned Mops dependencies first: mops install")

    with tempfile.TemporaryDirectory(prefix="icg-rewards-local-") as temp:
        work = Path(temp)
        for filename in ("mops.toml", "mops.lock"):
            shutil.copy2(ROOT / filename, work / filename)
        shutil.copytree(ROOT / "src", work / "src")
        shutil.copytree(ROOT / "canisters", work / "canisters")
        shutil.copytree(ROOT / ".mops", work / ".mops", symlinks=True)

        # The repository deliberately keeps deployment config local. Generate
        # this test's isolated config so it also works in a clean checkout.
        config = {
            "version": 1,
            "canisters": {
                "icg_ledger": {"type": "motoko", "main": "src/backend/src/Token.mo",
                               "args": "-v --incremental-gc", "candid": "canisters/icg_ledger.did"},
                "indexer": {"type": "motoko", "main": "src/backend/src/Indexer.mo",
                            "args": "-v --incremental-gc", "gzip": True},
            },
            "defaults": {"build": {"packtool": "mops sources"}, "replica": {"subnet_type": "system"}},
            "networks": {"local": {"bind": "127.0.0.1:0", "type": "ephemeral"}},
        }
        (work / "dfx.json").write_text(json.dumps(config))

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
            last_paid = dict.fromkeys(users, (0, 0))
            check_stats(work, cumulative, 0, 0)
            mint(work, indexer, FUNDING)
            gross = check_round(work, users, cumulative, last_paid, 0, 1)
            assert users[0] not in dict(leaderboard(work)), "smallest first-round wallet should rank sixth"

            # The former sixth-place wallet grows. This tests the incremental
            # top-five update when a wallet outside the cache overtakes it.
            mint(work, users[0], 1_000 * 100_000_000)
            call(work, "indexer", "admin_tick")
            mint(work, indexer, FUNDING)
            gross = check_round(work, users, cumulative, last_paid, gross, 2)
            assert users[0] in dict(leaderboard(work)), "former sixth-place wallet did not enter top five"

            # Only the largest holder meets this round's reward threshold.
            # Unpaid wallets must retain their existing lifetime totals.
            call(work, "indexer", "admin_set_min_reward_threshold", f"({FUNDING // 2})")
            mint(work, indexer, FUNDING)
            gross = check_round(work, users, cumulative, last_paid, gross, 3, [users[0]])

            before_upgrade = leaderboard(work)
            run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
                "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
            assert leaderboard(work) == before_upgrade, "ranking changed across upgrade"
            check_records(work, cumulative, last_paid, 3)
            check_stats(work, cumulative, gross, 3)
            print("PASS: leaderboard totals and gross payouts survive an Indexer upgrade")
            check_snapshot_upgrade(work, config, cumulative, last_paid, gross, 3, migrated=False)
            check_snapshot_upgrade(work, config, cumulative, last_paid, gross, 3, migrated=True)
        finally:
            subprocess.run(["dfx", "stop"], cwd=work, env=local_env(work),
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
