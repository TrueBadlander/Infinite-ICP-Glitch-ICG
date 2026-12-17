import type { NonceRow, WalletRow, InvitationRow } from '../types';

const now = () => Math.floor(Date.now() / 1000);

export async function purgeExpiredNonces(db: D1Database) {
  await db.prepare('DELETE FROM nonces WHERE expires_at < ?').bind(now()).run();
}

export async function getNonce(db: D1Database, id: string): Promise<NonceRow | null> {
  return db
    .prepare('SELECT * FROM nonces WHERE id = ? AND expires_at > ?')
    .bind(id, now())
    .first<NonceRow>();
}

export async function deleteNonce(db: D1Database, id: string) {
  await db.prepare('DELETE FROM nonces WHERE id = ?').bind(id).run();
}

export async function getWalletsByUser(db: D1Database, userId: string): Promise<WalletRow[]> {
  const result = await db
    .prepare('SELECT * FROM wallets WHERE user_id = ? ORDER BY verified_at ASC')
    .bind(userId)
    .all<WalletRow>();
  return result.results;
}

export async function removeWalletByUser(db: D1Database, userId: string, principal: string) {
  await db
    .prepare('DELETE FROM wallets WHERE user_id = ? AND principal = ?')
    .bind(userId, principal)
    .run();
}

// returns the user_id that already claimed this principal, or null if free
export async function getPrincipalOwner(db: D1Database, principal: string): Promise<string | null> {
  const row = await db
    .prepare('SELECT user_id FROM wallets WHERE principal = ?')
    .bind(principal)
    .first<{ user_id: string }>();
  return row?.user_id ?? null;
}

export async function getValidInvitation(db: D1Database, userId: string): Promise<InvitationRow | null> {
  return db
    .prepare('SELECT * FROM invitations WHERE user_id = ? AND expires_at > ?')
    .bind(userId, now())
    .first<InvitationRow>();
}
