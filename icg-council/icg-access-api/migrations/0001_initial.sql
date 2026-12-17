-- nonces: temporary challenges for wallet linking sessions (~5 min TTL)
CREATE TABLE IF NOT EXISTS nonces (
  id         TEXT    PRIMARY KEY,
  user_id    TEXT    NOT NULL,
  nonce      TEXT    NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_nonces_user_id ON nonces(user_id);
CREATE INDEX IF NOT EXISTS idx_nonces_expires  ON nonces(expires_at);

-- wallets: who owns which ICP principal
-- first user to claim a principal wins (enforced by UNIQUE)
CREATE TABLE IF NOT EXISTS wallets (
  id          TEXT    PRIMARY KEY,
  user_id     TEXT    NOT NULL,
  principal   TEXT    NOT NULL UNIQUE,
  verified_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_wallets_user_id ON wallets(user_id);

-- invitations: one Telegram invite link per user, refreshed when it expires
CREATE TABLE IF NOT EXISTS invitations (
  id          TEXT    PRIMARY KEY,
  user_id     TEXT    NOT NULL UNIQUE,
  invite_link TEXT    NOT NULL,
  expires_at  INTEGER NOT NULL
);
