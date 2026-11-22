#!/usr/bin/env python3
"""Check dust filtering and real payouts against disposable local canisters.

Run: python3 tests/test_dust_balances_local.py
Requires dfx, Python 3.11+, and cached Mops dependencies. Builds the unchanged
Token and Indexer; an ICP ledger fixture supplies rejected transfers and real
local balance changes. No mainnet calls or production source edits are made.
"""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import tomllib

ROOT = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
from test_distribution_payout_recovery_local import setup_build, credit, set_actions, debt, ICP, FEE
from test_top_rewarded_wallets_local import account, call, free_port, local_env, mint, principal, run, start_replica

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def passed(message, **evidence):
    print('PASS:', message, json.dumps(evidence), flush=True)

def rows(value):
    if value is None:
        return []
    if isinstance(value, dict):
        return [value]
    return value

def cached(work):
    data = call(work, 'indexer', 'get_nonzero_accounts_page', '(0, 100)', query=True)
    return {row['account']['owner']: int(row['balance']) for row in rows(data)}

def ledger_balance(work, user, ledger='faulty_icp'):
    return int(call(work, ledger, 'icrc1_balance_of', f'({account(user)})', query=True))

def burn(work, user, amount):
    output = run(work, 'canister', '--network', 'local', 'call', 'icg_ledger', 'burn',
        f'(record {{ amount = {amount}; from_subaccount = null; memo = null; created_at_time = null }})',
        '--impersonate', user, '--output', 'json')
    result = json.loads(output)
    assert 'Ok' in str(result), result

def reward_total(work, user):
    result = call(work, 'indexer', 'get_wallet_rewards', f'(principal "{user}")', query=True)
    return int(result['total'])

def pay(work, users, expected, denominator):
    before = {u: ledger_balance(work, u) for u in users}
    totals = {u: reward_total(work, u) for u in users}
    result = call(work, 'indexer', 'distribute_rewards')
    actual = {u: ledger_balance(work, u) - before[u] for u in users}
    assert actual == expected, {'expected': expected, 'actual': actual, 'round': result}
    assert int(result['totalUserBalances']) == denominator, result
    count = sum(amount > 0 for amount in expected.values())
    assert int(result['successful']) == count and int(result['failed']) == 0, result
    assert int(result['distributedICP']) == sum(expected.values()) + count * FEE, result
    for u in users:
        assert reward_total(work, u) - totals[u] == actual[u], (u, totals, actual)
    return actual

def main():
    source_paths = [ROOT / 'src/backend/src' / name for name in ('Indexer.mo', 'Token.mo', 'Types.mo')]
    source_hashes = {str(path): digest(path) for path in source_paths}
    version = tomllib.loads((ROOT / 'mops.toml').read_text())['toolchain']['moc']
    os.environ['DFX_MOC_PATH'] = str(Path.home() / '.cache/mops/moc' / version / 'moc')
    with tempfile.TemporaryDirectory(prefix='icg-dust-distribution-') as temporary:
        work = Path(temporary)
        setup_build(work)
        port = free_port()
        config_path = work / 'dfx.json'
        config = json.loads(config_path.read_text())
        config['networks'] = {'local': {'type': 'ephemeral', 'bind': f'127.0.0.1:{port}'}}
        config_path.write_text(json.dumps(config))
        for path in source_paths:
            assert digest(work / path.relative_to(ROOT)) == source_hashes[str(path)]
        print('Starting isolated local replica:', work, port, flush=True)
        try:
            start_replica(work, port)
            for name in ('icg_ledger', 'faulty_icp', 'indexer'):
                print('Building and installing:', name, flush=True)
                extra = ['--argument', '(null)'] if name == 'icg_ledger' else []
                run(work, 'deploy', '--network', 'local', '--no-wallet', name, *extra, timeout=300)
            ids = {name: run(work, 'canister', '--network', 'local', 'id', name)
                   for name in ('icg_ledger', 'faulty_icp', 'indexer')}
            a, b, c = [principal(i) for i in (801, 802, 803)]
            users = [a, b, c]
            call(work, 'icg_ledger', 'admin_init')
            call(work, 'icg_ledger', 'admin_set_bot_blocking', '(false)')
            mint(work, a, ICP)
            mint(work, c, 9999)
            call(work, 'indexer', 'admin_set_token_canister', f'(principal "{ids["icg_ledger"]}")')
            call(work, 'indexer', 'admin_set_icp_canister', f'(principal "{ids["faulty_icp"]}")')
            call(work, 'indexer', 'admin_tick')
            assert cached(work) == {a: ICP}, cached(work)
            credit(work, ids['indexer'], ICP)
            set_actions(work, 'Insufficient')
            failed = call(work, 'indexer', 'distribute_rewards')
            assert int(failed['failed']) == 1 and int(failed['successful']) == 0, failed
            assert debt(work, a) == ICP
            assert all(ledger_balance(work, u) == 0 for u in users)
            passed('Below-threshold holder excluded; failed real payout creates pending debt', pending_e8s=debt(work, a))

            burn(work, a, ICP - 9999)
            mint(work, b, 10000)
            call(work, 'indexer', 'admin_tick')
            assert ledger_balance(work, a, 'icg_ledger') == 9999
            assert cached(work) == {b: 10000}, cached(work)
            assert debt(work, a) == ICP
            passed('Dust eviction removes old balance; exact threshold retained; debt unchanged', cache={'B': 10000})

            run(work, 'deploy', '--network', 'local', '--no-wallet', 'indexer', '--mode', 'upgrade',
                '--upgrade-unchanged', timeout=300)
            assert cached(work) == {b: 10000}
            assert debt(work, a) == ICP
            passed('Evicted cache and pending debt survive local Indexer upgrade')

            credit(work, ids['indexer'], ICP)
            set_actions(work)
            paid = pay(work, users, {a: ICP - FEE, b: ICP - FEE, c: 0}, 10000)
            assert debt(work, a) == 0
            passed('Dust holder receives debt only; active holder receives all new rewards', net_e8s={'A': paid[a], 'B': paid[b], 'C': paid[c]})

            credit(work, ids['indexer'], ICP)
            paid = pay(work, users, {a: 0, b: ICP - FEE, c: 0}, 10000)
            passed('Following round gives dust holders no new reward', net_e8s={'A': paid[a], 'B': paid[b], 'C': paid[c]})

            mint(work, a, 1)
            call(work, 'indexer', 'admin_tick')
            assert cached(work) == {a: 10000, b: 10000}, cached(work)
            credit(work, ids['indexer'], 2 * ICP)
            pay(work, users, {a: ICP - FEE, b: ICP - FEE, c: 0}, 20000)
            passed('One-unit increase restores eligibility exactly at threshold', net_e8s={'A': ICP - FEE, 'B': ICP - FEE})

            mint(work, c, 2)
            call(work, 'indexer', 'admin_tick')
            holdings = {a: 10000, b: 10000, c: 10001}
            assert cached(work) == holdings
            credit(work, ids['indexer'], 3 * ICP)
            pool = ledger_balance(work, ids['indexer'])
            expected = {u: pool * bal // 30001 - FEE for u, bal in holdings.items()}
            pay(work, users, expected, 30001)
            passed('Above-threshold balance participates with exact proportional payout', net_e8s={'A': expected[a], 'B': expected[b], 'C': expected[c]})

            credit(work, ids['indexer'], 3 * ICP)
            set_actions(work, 'Insufficient', 'Insufficient', 'Insufficient')
            result = call(work, 'indexer', 'distribute_rewards')
            assert int(result['failed']) == 3, result
            debts = {u: debt(work, u) for u in users}
            assert all(value > FEE for value in debts.values())
            burn(work, a, 10000)
            call(work, 'indexer', 'admin_tick')
            assert ledger_balance(work, a, 'icg_ledger') == 0
            assert cached(work) == {b: 10000, c: 10001}
            assert debt(work, a) == debts[a]
            set_actions(work)
            new_pool = ledger_balance(work, ids['indexer']) - sum(debts.values())
            expected = {a: debts[a] - FEE,
                        b: debts[b] + new_pool * 10000 // 20001 - FEE,
                        c: debts[c] + new_pool * 10001 // 20001 - FEE}
            pay(work, users, expected, 20001)
            assert all(debt(work, u) == 0 for u in users)
            passed('Zero holding is removed while its pending reward is paid', net_e8s={'A': expected[a], 'B': expected[b], 'C': expected[c]})
        finally:
            print('Stopping disposable local replica', flush=True)
            stopped = subprocess.run(['dfx', 'stop'], cwd=work, env=local_env(work),
                capture_output=True, text=True, timeout=30)
            assert stopped.returncode == 0, stopped.stderr
            assert all(digest(path) == source_hashes[str(path)] for path in source_paths), 'Production source changed during test'
    print('PASS: all eight dust distribution scenarios; local replica stopped', flush=True)

if __name__ == '__main__':
    main()
