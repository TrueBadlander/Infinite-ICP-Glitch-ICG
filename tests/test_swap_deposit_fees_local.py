#!/usr/bin/env python3
"""Check production Indexer swap amounts on a disposable local replica.

Run: python3 tests/test_swap_deposit_fees_local.py
Requires dfx and already cached Mops dependencies/compiler. No mainnet calls.
The pool/ledgers are explicit mocks: this verifies request accounting and
rollback, not the live pool contract or token tax. The disposable Indexer copy
changes only the admin timer-start body to invoke its real automatic swap once.
"""

import json
import os
import shutil
import subprocess
import tempfile
import tomllib
from pathlib import Path

from test_distribution_payout_recovery_local import setup_build
from test_top_rewarded_wallets_local import account, call, free_port, local_env, run, start_replica


ROOT = Path(__file__).resolve().parents[1]
UNIT = 100_000_000
FEE = 10_000
TOTAL = 100 * UNIT
# A 100 ICG input allocates 10 to burn. The swap transfer, its net amount,
# and the pool credit each remove the applicable fee at their own stage.
TRANSFER = 90 * UNIT - FEE
DEPOSIT = 90 * UNIT - 2 * FEE
CREDIT = 90 * UNIT - 3 * FEE


def prepare(work):
    setup_build(work)
    config = json.loads((work / "dfx.json").read_text())
    config["networks"] = {"local": {"type": "ephemeral", "bind": "127.0.0.1:0"}}
    config["canisters"] = {
        "indexer": config["canisters"]["indexer"],
        "swap_icg": {"type": "motoko", "main": "tests/fixtures/SwapFeeLedger.mo"},
        "swap_icp": {"type": "motoko", "main": "tests/fixtures/SwapFeeLedger.mo"},
        "swap_pool": {"type": "motoko", "main": "tests/fixtures/SwapFeePool.mo"},
    }
    (work / "dfx.json").write_text(json.dumps(config))
    for name in ("SwapFeeLedger.mo", "SwapFeePool.mo"):
        shutil.copy2(ROOT / "tests" / "fixtures" / name, work / "tests" / "fixtures" / name)

    path = work / "src/backend/src/Indexer.mo"
    source = path.read_text()
    start = source.index("  public shared ({ caller }) func admin_start_swap_timer() : async () {")
    end = source.index("  public shared ({ caller }) func admin_stop_swap_timer()", start)
    source = source[:start] + """  public shared ({ caller }) func admin_start_swap_timer() : async () {
    assert_owner(caller);
    await swap_icg_for_icp_internal();
  };

""" + source[end:]
    path.write_text(source)


def reset(work, token, icp, pool, indexer, *, sell=True, fail=False):
    expected = CREDIT if sell else UNIT
    call(work, "swap_icg", "admin_set_balance", f"({account(indexer)}, {TOTAL})")
    call(work, "swap_icp", "admin_set_balance", f"({account(indexer)}, {TOTAL})")
    call(work, "swap_pool", "admin_reset",
         f'(principal "{token}", principal "{icp}", {expected}, '
         f'{str(sell).lower()}, {str(fail).lower()})')
    call(work, "indexer", "admin_set_token_canister", f'(principal "{token}")')
    call(work, "indexer", "admin_configure_swap", f'(principal "{pool}", principal "{icp}", 1, 0)')
    call(work, "indexer", "admin_set_token_fees", f"({FEE}, {FEE})")


def balance(work, ledger, owner):
    return int(call(work, ledger, "icrc1_balance_of", f"({account(owner)})", query=True))


def check_sell(work, token, icp, indexer, *, automatic, fail):
    if automatic:
        call(work, "indexer", "admin_start_swap_timer")
    else:
        result = call(work, "indexer", "swap", f"(variant {{ ICGToICP }}, {TOTAL})")
        assert ("err" if fail else "ok") in result, result
    state = call(work, "swap_pool", "state", query=True)
    assert int(state["deposits"]) == int(state["swaps"]) == 1, state
    assert int(state["combinedSwaps"]) == 0, state
    assert int(state["depositAmount"]) == DEPOSIT, state
    assert int(state["creditedAmount"]) == int(state["swapAmount"]) == CREDIT, state
    assert int(state["withdrawals"]) == 1, state
    assert int(state["icgCredit"]) == int(state["icpCredit"]) == 0, state
    history = call(work, "swap_icg", "history", query=True)
    assert [int(n) for n in history["transfers"]] == [TRANSFER], history
    if fail:
        assert int(state["withdrawalAmount"]) == CREDIT, state
        assert state["withdrawalToken"] == token, state
        assert balance(work, "swap_icg", indexer) == TOTAL - TRANSFER - FEE + CREDIT - FEE
        assert balance(work, "swap_icp", indexer) == TOTAL
        assert not history["burns"], history
    else:
        assert int(state["withdrawalAmount"]) == 2 * CREDIT, state
        assert state["withdrawalToken"] == icp, state
        assert balance(work, "swap_icp", indexer) == TOTAL + 2 * CREDIT - FEE
        burned = 10 * UNIT if automatic else 10 * UNIT - FEE
        assert [int(n) for n in history["burns"]] == [burned], history
        assert balance(work, "swap_icg", indexer) == TOTAL - TRANSFER - FEE - burned
    label = "automatic" if automatic else "manual"
    print(f"PASS: {label} ICG sell uses credited quote/swap amount and "
          f"{'rolls back the exact credit' if fail else 'withdraws the actual output'}", flush=True)


def main():
    if not shutil.which("dfx") or not (ROOT / ".mops").is_dir():
        raise SystemExit("dfx and cached Mops dependencies are required")
    version = tomllib.loads((ROOT / "mops.toml").read_text())["toolchain"]["moc"]
    compiler = Path.home() / ".cache/mops/moc" / version / "moc"
    if compiler.is_file():
        os.environ["DFX_MOC_PATH"] = str(compiler)

    with tempfile.TemporaryDirectory(prefix="icg-swap-fees-") as temp:
        work = Path(temp)
        prepare(work)
        try:
            start_replica(work, free_port())
            for name in ("swap_icg", "swap_icp", "swap_pool", "indexer"):
                run(work, "deploy", "--network", "local", "--no-wallet", name, timeout=300)
            token, icp, pool, indexer = [
                run(work, "canister", "--network", "local", "id", name)
                for name in ("swap_icg", "swap_icp", "swap_pool", "indexer")
            ]
            for automatic, fail in ((True, False), (True, True), (False, False), (False, True)):
                reset(work, token, icp, pool, indexer, fail=fail)
                check_sell(work, token, icp, indexer, automatic=automatic, fail=fail)

            reset(work, token, icp, pool, indexer, sell=False)
            result = call(work, "indexer", "swap", f"(variant {{ ICPToICG }}, {UNIT})")
            assert "ok" in result, result
            state = call(work, "swap_pool", "state", query=True)
            assert int(state["combinedSwaps"]) == 1, state
            assert int(state["swaps"]) == int(state["deposits"]) == 0, state
            assert int(state["swapAmount"]) == UNIT, state
            assert int(state["withdrawalAmount"]) == 2 * UNIT, state
            assert int(state["icgCredit"]) == 0, state
            history = call(work, "swap_icp", "history", query=True)
            assert [int(n) for n in history["approvals"]] == [0, UNIT + FEE], history
            assert balance(work, "swap_icg", indexer) == TOTAL + 2 * UNIT - FEE
            print("PASS: manual ICP buy quotes the full depositFromAndSwap input", flush=True)
        finally:
            # Local network is declared ephemeral in this temporary project;
            # cleanup also runs after a failed deploy or a partial start.
            subprocess.run(["dfx", "stop"], cwd=work, env=local_env(work),
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


if __name__ == "__main__":
    main()
