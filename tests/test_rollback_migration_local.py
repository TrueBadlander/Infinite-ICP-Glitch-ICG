#!/usr/bin/env python3
"""Recover legacy rollback state once, without reviving stale singleton mirrors."""

import json
import re

from local_policy_harness import Replica, call, principal, run


COUNTING_POOL_MO = """
import Buffer "mo:base/Buffer";

actor class CountingPool() {
  type Request = { token : Text; amount : Nat; fee : Nat };
  type Result = {
    #ok : Nat;
    #err : {
      #CommonError;
      #InternalError : Text;
      #UnsupportedToken : Text;
      #InsufficientFunds;
    };
  };
  let withdrawals = Buffer.Buffer<Request>(4);

  public func withdraw(args : Request) : async Result {
    withdrawals.add(args);
    #ok(args.amount);
  };

  public query func get_withdrawals() : async [Request] {
    Buffer.toArray(withdrawals);
  };
};
"""

FEE = 10_000
LEGACY_AMOUNT = 200_000_000
MODERN_AMOUNT = 300_000_000
STALE_AMOUNT = 90_000_000


def fixture_source(source, pool, singleton_token, singleton_amount, modern=None):
    """Seed only initial state in a disposable copy; install does not run postupgrade."""
    values = {
        "pending_rollback_pool": f'?Principal.fromText("{pool}")',
        "pending_rollback_token": f'?Principal.fromText("{singleton_token}")',
        "pending_rollback_amount": f"?{singleton_amount}",
        "pending_rollback_fee": f"?{FEE}",
        "pending_rollbacks": "[]",
    }
    if modern is not None:
        token, amount = modern
        values["pending_rollbacks"] = (
            f'[(Principal.fromText("{pool}"), Principal.fromText("{token}"), '
            f"{amount}, {FEE})]"
        )
    for name, value in values.items():
        pattern = rf"(stable var {name}\s*:[^=\n]+?=\s*)[^;\n]+;"
        source, count = re.subn(pattern, lambda m: m.group(1) + value + ";", source)
        assert count == 1, f"Expected exactly one stable declaration for {name}"
    return source


def assert_withdrawals(work, expected):
    actual = [
        (item["token"], int(item["amount"]), int(item["fee"]))
        for item in call(work, "migration_pool", "get_withdrawals", query=True)
    ]
    assert actual == expected, f"Unexpected recovery calls: {actual}; expected {expected}"


def assert_empty_retry(work, canister):
    result = call(work, canister, "admin_retry_rollback")
    assert "err" in result and "no pending" in result["err"].lower(), result


def upgrade(work, canister):
    run(work, "deploy", "--network", "local", "--no-wallet", canister,
        "--mode", "upgrade", "--upgrade-unchanged", timeout=300)


def main():
    with Replica() as work:
        config_path = work / "dfx.json"
        config = json.loads(config_path.read_text())
        config["canisters"]["migration_pool"] = {
            "type": "motoko", "main": "CountingPool.mo"
        }
        (work / "CountingPool.mo").write_text(COUNTING_POOL_MO)
        config_path.write_text(json.dumps(config, indent=2))
        run(work, "deploy", "--network", "local", "--no-wallet", "migration_pool")
        pool = run(work, "canister", "--network", "local", "id", "migration_pool")

        # Both fixtures use the candidate's stable types and default-disabled timers.
        # Only their initial recovery values differ. No repository source is patched.
        candidate_path = "src/backend/src/Indexer.mo"
        candidate = (work / candidate_path).read_text()
        legacy_token = principal(910)
        modern_token = principal(911)
        stale_token = principal(912)
        fixtures = {
            "indexer": fixture_source(candidate, pool, legacy_token, LEGACY_AMOUNT),
            "mirror_indexer": fixture_source(
                candidate, pool, stale_token, STALE_AMOUNT,
                modern=(modern_token, MODERN_AMOUNT),
            ),
        }
        for name, source in fixtures.items():
            fixture_path = f"src/backend/src/{name}_migration_fixture.mo"
            (work / fixture_path).write_text(source)
            config["canisters"][name] = {
                "type": "motoko", "main": fixture_path, "args": "--incremental-gc"
            }
        config_path.write_text(json.dumps(config, indent=2))
        for name in fixtures:
            run(work, "deploy", "--network", "local", "--no-wallet", name)
        assert_withdrawals(work, [])

        # Upgrade both fixtures to the untouched candidate implementation.
        for name in fixtures:
            config["canisters"][name]["main"] = candidate_path
        config_path.write_text(json.dumps(config, indent=2))

        # A genuine singleton migrates into the queue and is recovered exactly once.
        upgrade(work, "indexer")
        result = call(work, "indexer", "admin_retry_rollback")
        assert "ok" in result, result
        expected = [(legacy_token, LEGACY_AMOUNT, FEE)]
        assert_withdrawals(work, expected)
        assert_empty_retry(work, "indexer")
        upgrade(work, "indexer")
        assert_empty_retry(work, "indexer")
        assert_withdrawals(work, expected)

        # A populated queue takes precedence over a stale singleton for another token.
        upgrade(work, "mirror_indexer")
        result = call(work, "mirror_indexer", "admin_retry_rollback")
        assert "ok" in result, result
        expected.append((modern_token, MODERN_AMOUNT, FEE))
        assert_withdrawals(work, expected)
        assert_empty_retry(work, "mirror_indexer")
        upgrade(work, "mirror_indexer")
        assert_empty_retry(work, "mirror_indexer")
        assert_withdrawals(work, expected)

        print("PASS: legacy rollback migrated once; stale singleton stayed cleared across upgrades")


if __name__ == "__main__":
    main()
