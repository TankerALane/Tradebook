-- D1 database for "Contribute NPC data" (functions/api/contribute.ts). Create it once:
--   npx wrangler d1 execute tradebook-contrib --remote --file d1/schema.sql
-- Safe to run again (IF NOT EXISTS).

-- Pending /tb export submissions, read by scripts/merge_vendor_shares.py --d1.
CREATE TABLE IF NOT EXISTS submissions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    received_at INTEGER NOT NULL,              -- unix seconds
    addon_version TEXT NOT NULL,
    game_build TEXT NOT NULL,
    vendors INTEGER NOT NULL,
    trainers INTEGER NOT NULL,
    auctioneers INTEGER NOT NULL,
    confirmed INTEGER NOT NULL,
    text_hash TEXT NOT NULL UNIQUE,            -- SHA-256 of the share text: a paste is stored once
    share TEXT NOT NULL,                       -- the share text (NPC data only)
    status TEXT NOT NULL DEFAULT 'pending',    -- pending, merged or rejected
    merged TEXT NOT NULL DEFAULT '',           -- NPCs already merged from it ("V:123 T:456"; C = confirmations)
    processed_at INTEGER
);
CREATE INDEX IF NOT EXISTS submissions_status ON submissions (status, id);

-- The rate limit: one row per submission attempt, a keyed hash of the address that changes daily.
-- Rows older than 24 hours are deleted on every attempt.
CREATE TABLE IF NOT EXISTS rate (
    ip_hash TEXT NOT NULL,
    at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS rate_ip ON rate (ip_hash, at);
