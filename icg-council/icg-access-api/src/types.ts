export interface Env {
  DB: D1Database;
  TELEGRAM_BOT_TOKEN: string;
  WHALE_CHAT_ID: string;
  WHALE_THRESHOLD: string; // ICG in e8s, e.g. "50000000000000" = 500k ICG
  AUTH_CANISTER_ID: string; // the icg_auth canister on ICP mainnet
  AUTH_HOST?: string; // defaults to https://ic0.app; override for local dfx testing
  NNS_VERIFY_ADDRESS?: string; // optional override for NNS micro-transfer destination (defaults to AUTH_CANISTER_ID)
}

export interface NonceRow {
  id: string;
  user_id: string;
  nonce: string;
  expires_at: number;
}

export interface WalletRow {
  id: string;
  user_id: string;
  principal: string;
  provider: string;
  verified_at: number;
}

export interface InvitationRow {
  id: string;
  user_id: string;
  invite_link: string;
  expires_at: number;
}

export const json = (body: unknown, status = 200) =>
  Response.json(body, { status });

export const err = (message: string, status: number) =>
  json({ error: message }, status);
