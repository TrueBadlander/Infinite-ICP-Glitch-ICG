import { Principal } from '@dfinity/principal';
import type { Env, WalletRow } from '../types';
import { json, err } from '../types';
import {
  getNonce,
  deleteNonce,
  getWalletsByUser,
  getPrincipalOwner,
  removeWalletByUser,
  getValidInvitation,
} from '../lib/db';
import { getBalance, verifyTransferOwnership } from '../lib/icp';
import { checkNonce, consumeNonce } from '../lib/canister';

const VALID_PROVIDERS = new Set(['plug', 'oisy', 'nns']);

async function buildSummary(env: Env, userId: string, extra?: { principal: string; balance: bigint }) {
  const rows: WalletRow[] = await getWalletsByUser(env.DB, userId);

  const walletBalances = await Promise.all(
    rows.map(async (w) => ({
      principal: w.principal,
      provider: w.provider || 'plug',
      balance: (await getBalance(w.principal)).toString(),
    })),
  );

  const totalBalance = walletBalances.reduce((sum, w) => sum + BigInt(w.balance), 0n);
  const threshold = BigInt(env.WHALE_THRESHOLD);
  const eligible = totalBalance >= threshold;
  const progressPercent = threshold === 0n
    ? 100
    : Math.min(100, Number((totalBalance * 100n) / threshold));

  const validInvite = eligible ? await getValidInvitation(env.DB, userId) : null;

  return {
    ...(extra ? { principal: extra.principal, balance: extra.balance.toString() } : {}),
    wallets: walletBalances,
    total_balance: totalBalance.toString(),
    threshold: threshold.toString(),
    eligible,
    progress_percent: progressPercent,
    wallets_linked: walletBalances.length,
    invite_link: validInvite?.invite_link ?? null,
  };
}

export async function handleWalletVerify(req: Request, env: Env): Promise<Response> {
  let body: { user_id?: string; challenge_id?: string; principal?: string; provider?: string };
  try { body = await req.json(); }
  catch { return err('Invalid JSON', 400); }

  const { user_id, challenge_id, principal, provider = 'plug' } = body;
  if (!user_id || !challenge_id || !principal) {
    return err('user_id, challenge_id, and principal are required', 400);
  }

  const normalizedProvider = VALID_PROVIDERS.has(provider.toLowerCase())
    ? provider.toLowerCase()
    : 'plug';

  const nonce = await getNonce(env.DB, challenge_id);
  if (!nonce) return err('Challenge not found or expired', 401);
  if (nonce.user_id !== user_id) return err('Challenge mismatch', 401);

  let normalizedPrincipal: string;
  try { normalizedPrincipal = Principal.fromText(principal).toText(); }
  catch { return err('Invalid ICP principal', 400); }

  if (normalizedProvider === 'nns') {
    const parts = nonce.nonce.split(':');
    if (parts[0] !== 'nns' || parts.length < 4 || parts[1] !== normalizedPrincipal) {
      return err('Challenge mismatch', 401);
    }

    const expectedAmountE8s = BigInt(parts[2]);
    const minTimestampSec = Number(parts[3]);
    const verifyTo = (env.NNS_VERIFY_ADDRESS || env.AUTH_CANISTER_ID || '').trim();

    let verified: boolean;
    try {
      verified = await verifyTransferOwnership(
        normalizedPrincipal,
        verifyTo,
        expectedAmountE8s,
        minTimestampSec,
      );
    } catch (e: any) {
      return err(`Ledger query failed: ${e.message}`, 502);
    }

    if (!verified) {
      return err('Matching ICG transfer not found yet — send the exact amount from NNS and try again.', 401);
    }

    await deleteNonce(env.DB, challenge_id);
  } else {
    let verified: boolean;
    try { verified = await checkNonce(env.AUTH_CANISTER_ID, nonce.nonce, normalizedPrincipal, env.AUTH_HOST); }
    catch (e: any) { return err(`Auth canister unreachable: ${e.message}`, 502); }

    if (!verified) {
      return err('Wallet ownership not confirmed — approve the verification call in your wallet', 401);
    }

    await Promise.all([
      deleteNonce(env.DB, challenge_id),
      consumeNonce(env.AUTH_CANISTER_ID, nonce.nonce, env.AUTH_HOST).catch(() => {}),
    ]);
  }

  const existingOwner = await getPrincipalOwner(env.DB, normalizedPrincipal);
  if (existingOwner && existingOwner !== user_id) {
    return err('This principal is already linked to another account', 409);
  }

  let principalBalance: bigint;
  try { principalBalance = await getBalance(normalizedPrincipal); }
  catch (e: any) { return err(`Balance query failed: ${e.message}`, 502); }

  if (!existingOwner) {
    await env.DB
      .prepare(
        'INSERT OR IGNORE INTO wallets (id, user_id, principal, provider, verified_at) VALUES (?, ?, ?, ?, ?)',
      )
      .bind(crypto.randomUUID(), user_id, normalizedPrincipal, normalizedProvider, Math.floor(Date.now() / 1000))
      .run();
  }

  const summary = await buildSummary(env, user_id, { principal: normalizedPrincipal, balance: principalBalance });
  return json(summary);
}

export async function handleWalletList(req: Request, env: Env): Promise<Response> {
  let body: { user_id?: string };
  try { body = await req.json(); }
  catch { return err('Invalid JSON', 400); }

  const { user_id } = body;
  if (!user_id?.trim()) return err('user_id is required', 400);

  try {
    const summary = await buildSummary(env, user_id.trim());
    return json(summary);
  } catch (e: any) {
    return err(`Failed to load wallets: ${e.message}`, 502);
  }
}

export async function handleWalletRemove(req: Request, env: Env): Promise<Response> {
  let body: { user_id?: string; principal?: string };
  try { body = await req.json(); }
  catch { return err('Invalid JSON', 400); }

  const { user_id, principal } = body;
  if (!user_id?.trim() || !principal?.trim()) {
    return err('user_id and principal are required', 400);
  }

  await removeWalletByUser(env.DB, user_id.trim(), principal.trim());

  try {
    const summary = await buildSummary(env, user_id.trim());
    return json(summary);
  } catch (e: any) {
    return err(`Failed to refresh wallets: ${e.message}`, 502);
  }
}
