import { Principal } from '@dfinity/principal';
import type { Env } from '../types';
import { json, err } from '../types';
import { getPrincipalOwner, purgeExpiredNonces } from '../lib/db';
import { getBalance } from '../lib/icp';

function randomTransferAmountE8s(): number {
  const buf = new Uint32Array(1);
  crypto.getRandomValues(buf);
  return 100_000 + (buf[0] % 99_999) + 1; // 0.00100001 .. 0.00199999 ICG
}

export async function handleChallenge(req: Request, env: Env): Promise<Response> {
  let body: { user_id?: string; provider?: string; principal?: string };
  try { body = await req.json(); }
  catch { return err('Invalid JSON', 400); }

  const userId = body.user_id?.trim();
  if (!userId) return err('user_id is required', 400);

  await purgeExpiredNonces(env.DB);

  const id = crypto.randomUUID();
  const createdAtSec = Math.floor(Date.now() / 1000);

  if (body.provider?.toLowerCase() === 'nns') {
    const rawPrincipal = body.principal?.trim();
    if (!rawPrincipal) return err('principal is required for NNS verification', 400);

    let normalizedPrincipal: string;
    try { normalizedPrincipal = Principal.fromText(rawPrincipal).toText(); }
    catch { return err('Invalid ICP principal', 400); }

    const existingOwner = await getPrincipalOwner(env.DB, normalizedPrincipal);
    if (existingOwner) {
      return err(
        existingOwner === userId
          ? 'This principal is already linked to your account'
          : 'This principal is already linked to another account',
        409,
      );
    }

    const verifyTo = (env.NNS_VERIFY_ADDRESS || env.AUTH_CANISTER_ID || '').trim();
    try { Principal.fromText(verifyTo); }
    catch { return err('NNS verification address is not configured', 500); }

    const amountE8s = randomTransferAmountE8s();
    const amountIcg = (amountE8s / 100_000_000).toFixed(8);

    let balance: bigint;
    try { balance = await getBalance(normalizedPrincipal); }
    catch (e: any) { return err(`Balance query failed: ${e.message}`, 502); }

    if (balance < BigInt(amountE8s) + 10_000n) {
      return err('This principal has insufficient ICG balance to send the verification transfer.', 400);
    }
    const nonce = `nns:${normalizedPrincipal}:${amountE8s}:${createdAtSec}:${crypto.randomUUID().slice(0, 8)}`;
    const expires_at = createdAtSec + 600;

    await env.DB
      .prepare('INSERT INTO nonces (id, user_id, nonce, expires_at) VALUES (?, ?, ?, ?)')
      .bind(id, userId, nonce, expires_at)
      .run();

    return json({
      challenge_id: id,
      nonce,
      expires_at,
      nns: {
        to: verifyTo,
        amount_e8s: String(amountE8s),
        amount_icg: amountIcg,
        balance: balance.toString(),
      },
    });
  }

  const nonce = crypto.randomUUID().replace(/-/g, '') + crypto.randomUUID().replace(/-/g, '');
  const expires_at = createdAtSec + 300;

  await env.DB
    .prepare('INSERT INTO nonces (id, user_id, nonce, expires_at) VALUES (?, ?, ?, ?)')
    .bind(id, userId, nonce, expires_at)
    .run();

  return json({ challenge_id: id, nonce, expires_at });
}
