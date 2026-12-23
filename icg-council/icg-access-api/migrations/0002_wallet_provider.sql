-- add provider label ('plug' | 'oisy') so the dashboard can show which wallet each principal belongs to
ALTER TABLE wallets ADD COLUMN provider TEXT NOT NULL DEFAULT 'plug';
