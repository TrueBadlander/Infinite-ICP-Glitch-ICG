#!/usr/bin/env python3
"""Preserve legacy alias debts and distinct subaccounts across repeated upgrades."""

import json

from local_policy_harness import Replica, call, principal, run


ZERO_SUBACCOUNT = "\\00" * 32
REAL_SUBACCOUNT = "\\00" * 31 + "\\01"


def stored_pending_fixture(owner, other):
    rows = [
        (owner, "null", 1_000_000),
        (owner, f'?"{ZERO_SUBACCOUNT}"', 2_000_000),
        (owner, f'?"{REAL_SUBACCOUNT}"', 3_000_000),
        (owner, '?"\\00"', 4_000_000),
        (other, "null", 5_000_000),
    ]
    entries = ",\n".join(
        f'({{ owner = Principal.fromText("{wallet}"); subaccount = {sub}; }}, {amount})'
        for wallet, sub, amount in rows
    )
    return '''import Principal "mo:base/Principal";
shared persistent actor class StoredPendingIndexer() {
  type Account = { owner : Principal; subaccount : ?Blob };
  stable var pending_rewards_snapshot : [(Account, Nat)] = [ENTRIES];
};
'''.replace("ENTRIES", entries)


# Read-only observation hook in the disposable candidate copy. Production
# restoration, hashing, equality and preupgrade persistence remain unchanged.
PENDING_STATE_QUERY = '''
  public query func test_pending_state(wallet : Principal) : async {
    entries : Nat; total : Nat; canonicalDefaults : Nat;
    defaultAmount : Nat; zeroAmount : Nat; realAmount : Nat; shortAmount : Nat;
  } {
    var total : Nat = 0;
    var canonicalDefaults : Nat = 0;
    for ((account, amount) in pending_rewards.entries()) {
      total += amount;
      if (account.owner == wallet and account.subaccount == null) {
        canonicalDefaults += 1;
      };
    };
    {
      entries = pending_rewards.size(); total; canonicalDefaults;
      defaultAmount = get_pending_reward({ owner = wallet; subaccount = null });
      zeroAmount = get_pending_reward({ owner = wallet; subaccount = ?"ZERO" });
      realAmount = get_pending_reward({ owner = wallet; subaccount = ?"REAL" });
      shortAmount = get_pending_reward({ owner = wallet; subaccount = ?"\\00" });
    };
  };
'''.replace("ZERO", ZERO_SUBACCOUNT).replace("REAL", REAL_SUBACCOUNT)


def main():
    with Replica() as work:
        owner, other = principal(921), principal(922)
        config_path = work / "dfx.json"
        config = json.loads(config_path.read_text())
        fixture_path = "StoredPendingIndexer.mo"
        (work / fixture_path).write_text(stored_pending_fixture(owner, other))
        config["canisters"]["indexer"]["main"] = fixture_path
        config_path.write_text(json.dumps(config, indent=2))
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")

        candidate_path = "src/backend/src/Indexer.mo"
        candidate = (work / candidate_path).read_text()
        query_tag = "#get_wallet_rewards : () -> Principal;"
        assert candidate.count(query_tag) == 2
        candidate = candidate.replace(
            query_tag, query_tag + "\n      #test_pending_state : () -> Principal;"
        )
        query_case = "case (#get_wallet_rewards _) true;"
        assert candidate.count(query_case) == 1
        candidate = candidate.replace(
            query_case, query_case + "\n      case (#test_pending_state _) true;"
        )
        marker = "  system func preupgrade() {"
        assert candidate.count(marker) == 1
        (work / candidate_path).write_text(candidate.replace(marker, PENDING_STATE_QUERY + marker))
        config["canisters"]["indexer"]["main"] = candidate_path
        config_path.write_text(json.dumps(config, indent=2))

        expected = {
            "entries": 4,
            "total": 15_000_000,
            "canonicalDefaults": 1,
            "defaultAmount": 3_000_000,
            "zeroAmount": 3_000_000,
            "realAmount": 3_000_000,
            "shortAmount": 4_000_000,
        }
        for _ in range(2):
            run(work, "deploy", "--network", "local", "--no-wallet", "indexer",
                "--mode", "upgrade", "--upgrade-unchanged", timeout=300)
            state = call(work, "indexer", "test_pending_state",
                         f'(principal "{owner}")', query=True)
            assert {key: int(value) for key, value in state.items()} == expected, state
            for wallet, pending in ((owner, 3_000_000), (other, 5_000_000)):
                reward = call(work, "indexer", "get_wallet_rewards",
                              f'(principal "{wallet}")', query=True)
                assert int(reward["pending"]) == pending, reward

        print("PASS: alias debts merged without loss; distinct subaccounts and totals survive repeated upgrades")


if __name__ == "__main__":
    main()
