import { Actor, HttpAgent } from '@dfinity/agent';
import { Principal } from '@dfinity/principal';
import { IDL } from '@dfinity/candid';

const ICG_LEDGER = 'vrmdm-paaaa-aaaae-ahdvq-cai';

const idlFactory = ({ IDL: I }: { IDL: typeof IDL }) => {
  const Account = I.Record({
    owner: I.Principal,
    subaccount: I.Opt(I.Vec(I.Nat8)),
  });
  const Account3 = I.Record({
    owner: I.Principal,
    subaccount: I.Opt(I.Vec(I.Nat8)),
  });
  const Approve = I.Record({
    amount: I.Nat,
    created_at_time: I.Opt(I.Nat64),
    expected_allowance: I.Opt(I.Nat),
    expires_at: I.Opt(I.Nat64),
    fee: I.Opt(I.Nat),
    from: Account3,
    memo: I.Opt(I.Vec(I.Nat8)),
    spender: Account3,
  });
  const Burn1 = I.Record({
    amount: I.Nat,
    created_at_time: I.Opt(I.Nat64),
    from: Account3,
    memo: I.Opt(I.Vec(I.Nat8)),
    spender: I.Opt(Account3),
  });
  const Mint2 = I.Record({
    amount: I.Nat,
    created_at_time: I.Opt(I.Nat64),
    memo: I.Opt(I.Vec(I.Nat8)),
    to: Account3,
  });
  const Transfer1 = I.Record({
    amount: I.Nat,
    created_at_time: I.Opt(I.Nat64),
    fee: I.Opt(I.Nat),
    from: Account3,
    memo: I.Opt(I.Vec(I.Nat8)),
    spender: I.Opt(Account3),
    to: Account3,
  });
  const Transaction1 = I.Record({
    approve: I.Opt(Approve),
    burn: I.Opt(Burn1),
    kind: I.Text,
    mint: I.Opt(Mint2),
    timestamp: I.Nat64,
    transfer: I.Opt(Transfer1),
  });
  const GetArchiveTxResponse = I.Record({
    transactions: I.Vec(Transaction1),
  });
  const LegacyArchiveFn = I.Func(
    [I.Record({ length: I.Nat, start: I.Nat })],
    [GetArchiveTxResponse],
    ['query'],
  );
  const LegacyArchivedRange = I.Record({
    callback: LegacyArchiveFn,
    length: I.Nat,
    start: I.Nat,
  });
  const GetTransactionsResponse = I.Record({
    archived_transactions: I.Vec(LegacyArchivedRange),
    first_index: I.Nat,
    log_length: I.Nat,
    transactions: I.Vec(Transaction1),
  });

  return I.Service({
    icrc1_balance_of: I.Func([Account], [I.Nat], ['query']),
    get_transactions: I.Func(
      [I.Record({ length: I.Nat, start: I.Nat })],
      [GetTransactionsResponse],
      ['query'],
    ),
  });
};

async function getLedgerActor() {
  const agent = await HttpAgent.create({ host: 'https://ic0.app' });
  return Actor.createActor(idlFactory as any, { agent, canisterId: ICG_LEDGER });
}

export async function getBalance(principalText: string): Promise<bigint> {
  const actor = await getLedgerActor();
  const balance = await (actor as any).icrc1_balance_of({
    owner: Principal.fromText(principalText),
    subaccount: [],
  });
  return BigInt(balance);
}

export async function getAggregatedBalance(principals: string[]): Promise<bigint> {
  if (principals.length === 0) return 0n;
  const balances = await Promise.all(principals.map(getBalance));
  return balances.reduce((sum, b) => sum + b, 0n);
}

interface LedgerTransfer {
  amount: bigint | number | string;
  from: { owner: Principal };
  to: { owner: Principal };
}

interface LedgerTransaction {
  kind: string;
  timestamp: bigint | number | string;
  transfer: [] | [LedgerTransfer];
}

interface GetTransactionsResult {
  first_index: bigint | number | string;
  log_length: bigint | number | string;
  transactions: LedgerTransaction[];
}

/**
 * Checks recent ICG ledger transactions for a micro-transfer proving ownership of `fromPrincipal`.
 */
export async function verifyTransferOwnership(
  fromPrincipal: string,
  toPrincipal: string,
  expectedAmountE8s: bigint,
  minTimestampSec: number,
): Promise<boolean> {
  const actor = await getLedgerActor();
  const tip = (await (actor as any).get_transactions({ start: 0n, length: 0n })) as GetTransactionsResult;

  const logLength = BigInt(tip.log_length);
  const firstIndex = BigInt(tip.first_index);
  if (logLength === 0n) return false;

  const windowStart = logLength > 100n ? logLength - 100n : 0n;
  const start = windowStart > firstIndex ? windowStart : firstIndex;
  const length = logLength - start;
  if (length <= 0n) return false;

  const res = (await (actor as any).get_transactions({ start, length })) as GetTransactionsResult;
  const minTsNs = BigInt(Math.max(0, minTimestampSec - 60)) * 1_000_000_000n;

  for (let i = res.transactions.length - 1; i >= 0; i--) {
    const tx = res.transactions[i];
    if (tx.kind !== 'transfer' || tx.transfer.length === 0) continue;
    if (BigInt(tx.timestamp) < minTsNs) break;

    const tr = tx.transfer[0];
    if (
      tr.from.owner.toText() === fromPrincipal &&
      tr.to.owner.toText() === toPrincipal &&
      BigInt(tr.amount) === expectedAmountE8s
    ) {
      return true;
    }
  }

  return false;
}
