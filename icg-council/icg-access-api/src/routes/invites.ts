import type { Env } from '../types';
import { json, err } from '../types';
import { getWalletsByUser, getValidInvitation } from '../lib/db';
import { getAggregatedBalance } from '../lib/icp';
import { createInviteLink } from '../lib/telegram';

export async function handleInviteClaim(req: Request, env: Env): Promise<Response> {
  let body: { user_id?: string };
  try { body = await req.json(); }
  catch { return err('Invalid JSON', 400); }

  const { user_id } = body;
  if (!user_id?.trim()) return err('user_id is required', 400);

  // return the existing link if it's still alive (avoid burning a new one every click)
  const existing = await getValidInvitation(env.DB, user_id);
  if (existing) return json({ invite_link: existing.invite_link, cached: true });

  const wallets = await getWalletsByUser(env.DB, user_id);
  if (wallets.length === 0) return err('No wallets linked to this account', 403);

  let totalBalance: bigint;
  try { totalBalance = await getAggregatedBalance(wallets.map(w => w.principal)); }
  catch (e: any) { return err(`Balance query failed: ${e.message}`, 502); }

  const threshold = BigInt(env.WHALE_THRESHOLD);
  if (totalBalance < threshold) {
    return json({
      error: 'Insufficient balance',
      total_balance: totalBalance.toString(),
      threshold: threshold.toString(),
      progress_percent: Math.min(100, Number((totalBalance * 100n) / threshold)),
    }, 403);
  }

  let inviteLink: string;
  try { inviteLink = await createInviteLink(env.TELEGRAM_BOT_TOKEN, env.WHALE_CHAT_ID); }
  catch (e: any) { return err(`Telegram error: ${e.message}`, 502); }

  await env.DB
    .prepare(
      `INSERT INTO invitations (id, user_id, invite_link, expires_at)
       VALUES (?, ?, ?, ?)
       ON CONFLICT(user_id) DO UPDATE SET
         id = excluded.id,
         invite_link = excluded.invite_link,
         expires_at = excluded.expires_at`
    )
    .bind(crypto.randomUUID(), user_id, inviteLink, Math.floor(Date.now() / 1000) + 15 * 60)
    .run();

  return json({ invite_link: inviteLink, cached: false });
}
