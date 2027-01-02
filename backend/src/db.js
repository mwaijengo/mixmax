const fs = require('fs');
const path = require('path');
const Database = require('better-sqlite3');
const config = require('./config');

function openDb(dbPath) {
  fs.mkdirSync(path.dirname(path.resolve(dbPath)), { recursive: true });
  return new Database(dbPath);
}

let db;
let activeDbPath = config.dbPath;
let isEphemeralDb = false;
try {
  db = openDb(config.dbPath);
  console.log('[db] opened persistent SQLite at', path.resolve(config.dbPath));
} catch (err) {
  // Volume / path issues on Railway must not take the API down.
  const fallback = path.join('/tmp', 'mixmax.db');
  activeDbPath = fallback;
  isEphemeralDb = true;
  console.error('[db] WARNING: failed to open', config.dbPath, '-', err.message, '- falling back to EPHEMERAL', fallback);
  db = openDb(fallback);
}
db.dbPath = activeDbPath;
db.isEphemeral = isEphemeralDb;
db.pragma('journal_mode = WAL');
db.pragma('synchronous = FULL');
db.pragma('busy_timeout = 5000');
db.pragma('foreign_keys = ON');

/** Flushes WAL frames into the main SQLite file so data survives restarts/redeploys. */
db.flush = (mode = 'PASSIVE') => {
  try {
    db.pragma(`wal_checkpoint(${mode})`);
  } catch (err) {
    console.warn('[db] wal_checkpoint failed:', err.message);
  }
};

db.exec(`
CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  device_id TEXT UNIQUE NOT NULL,
  name TEXT,
  phone TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS categories (
  id TEXT PRIMARY KEY,           -- e.g. tanzania, sports
  name TEXT NOT NULL,
  sort INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS channels (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  slug TEXT UNIQUE NOT NULL,
  name TEXT NOT NULL,
  logo_url TEXT,
  category_id TEXT REFERENCES categories(id) ON DELETE SET NULL,
  is_featured INTEGER NOT NULL DEFAULT 0,
  is_free INTEGER NOT NULL DEFAULT 0,
  is_active INTEGER NOT NULL DEFAULT 1,
  is_live INTEGER NOT NULL DEFAULT 1,
  streams TEXT NOT NULL DEFAULT '[]', -- JSON [{label,url}]
  sort INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS banners (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  subtitle TEXT,
  image_url TEXT,
  cta_label TEXT DEFAULT 'Tazama Sasa',
  channel_id INTEGER REFERENCES channels(id) ON DELETE SET NULL,
  sort INTEGER NOT NULL DEFAULT 0,
  is_active INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS leagues (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  country TEXT,
  logo_url TEXT,
  sort INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS fixtures (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  league_id TEXT NOT NULL REFERENCES leagues(id) ON DELETE CASCADE,
  home_team TEXT NOT NULL,
  home_short TEXT,
  home_logo TEXT,
  away_team TEXT NOT NULL,
  away_short TEXT,
  away_logo TEXT,
  kickoff_at TEXT NOT NULL,      -- ISO-8601 UTC
  channel_id INTEGER REFERENCES channels(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'scheduled', -- scheduled | live | finished
  home_score INTEGER,
  away_score INTEGER,
  minute TEXT
);
CREATE INDEX IF NOT EXISTS idx_fixtures_kickoff ON fixtures(kickoff_at);

CREATE TABLE IF NOT EXISTS plans (
  id TEXT PRIMARY KEY,           -- week1, month1 ...
  name TEXT NOT NULL,
  price INTEGER NOT NULL,        -- TZS
  duration_days INTEGER NOT NULL,
  is_popular INTEGER NOT NULL DEFAULT 0,
  is_active INTEGER NOT NULL DEFAULT 1,
  sort INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS payments (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  reference TEXT UNIQUE NOT NULL,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  plan_id TEXT NOT NULL REFERENCES plans(id),
  amount INTEGER NOT NULL,
  network TEXT NOT NULL,         -- mpesa | airtel | tigo | halopesa
  phone TEXT NOT NULL,
  payer_name TEXT,
  status TEXT NOT NULL DEFAULT 'pending', -- pending | success | failed
  provider TEXT NOT NULL,
  provider_ref TEXT,
  message TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS subscriptions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  plan_id TEXT NOT NULL REFERENCES plans(id),
  payment_id INTEGER REFERENCES payments(id),
  starts_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_subs_user ON subscriptions(user_id, expires_at);

CREATE TABLE IF NOT EXISTS app_config (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
`);

db.exec(`
CREATE TABLE IF NOT EXISTS notifications (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  audience TEXT NOT NULL DEFAULT 'all',   -- all | subscribed | free | user
  user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
  channel_id INTEGER REFERENCES channels(id) ON DELETE SET NULL,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Synced matches an admin deleted: the sports sync must not bring them back.
CREATE TABLE IF NOT EXISTS hidden_fixtures (ext_id TEXT PRIMARY KEY);

-- Flash / promotional offers created by admin (free or discounted, limited quantity & expiry).
CREATE TABLE IF NOT EXISTS offers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  description TEXT,
  duration_value INTEGER NOT NULL,
  duration_unit TEXT NOT NULL,            -- hours | days | weeks | months
  is_free INTEGER NOT NULL DEFAULT 1,
  price INTEGER NOT NULL DEFAULT 0,
  original_price INTEGER,
  max_claims INTEGER NOT NULL DEFAULT 100,
  claimed_count INTEGER NOT NULL DEFAULT 0,
  expires_at TEXT NOT NULL,               -- ISO-8601 UTC
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_offers_active_exp ON offers(is_active, expires_at);

CREATE TABLE IF NOT EXISTS offer_claims (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  offer_id INTEGER NOT NULL REFERENCES offers(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  payment_id INTEGER REFERENCES payments(id) ON DELETE SET NULL,
  claimed_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE(offer_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_offer_claims_user ON offer_claims(user_id, offer_id);
`);

/* ---------- Lightweight migrations (idempotent) ---------- */
function addColumn(table, column, ddl) {
  const cols = db.prepare(`PRAGMA table_info(${table})`).all();
  if (!cols.some((c) => c.name === column)) db.exec(`ALTER TABLE ${table} ADD COLUMN ${column} ${ddl}`);
}
addColumn('fixtures', 'ext_id', 'TEXT');                       // id at the sports data provider
addColumn('fixtures', 'source', "TEXT NOT NULL DEFAULT 'manual'"); // manual | demo | sportsdb
addColumn('leagues', 'ext_id', 'TEXT');
addColumn('channels', 'thumb_style', "TEXT NOT NULL DEFAULT 'text'"); // text | url | emoji
// One stream per channel: the player picks HD/SD from the variants inside it.
addColumn('channels', 'stream_url', 'TEXT');
addColumn('channels', 'stream_format', "TEXT NOT NULL DEFAULT 'auto'");   // auto | hls | dash | other
addColumn('channels', 'drm_type', "TEXT NOT NULL DEFAULT 'none'");        // none | clearkey | widevine
addColumn('channels', 'drm_license_url', 'TEXT');                        // Widevine (or ClearKey) license server
addColumn('channels', 'drm_keys', 'TEXT');                               // ClearKey "kid:key" pairs (hex), one per line
addColumn('channels', 'referer', 'TEXT');
addColumn('channels', 'origin', 'TEXT');
addColumn('channels', 'user_agent', 'TEXT');
addColumn('channels', 'extra_headers', 'TEXT');                          // more headers, one "Name: value" per line
addColumn('channels', 'player_engine', "TEXT NOT NULL DEFAULT 'default'"); // default | exo | basic
// Admin grants: where a subscription came from and the admin's note.
addColumn('subscriptions', 'source', "TEXT NOT NULL DEFAULT 'payment'"); // payment | admin | offer
addColumn('subscriptions', 'note', 'TEXT');
addColumn('payments', 'offer_id', 'INTEGER');
// Firebase Cloud Messaging device token per user + push delivery counts on notifications.
addColumn('users', 'fcm_token', 'TEXT');
addColumn('users', 'fcm_updated_at', 'TEXT');
addColumn('notifications', 'push_sent', 'INTEGER NOT NULL DEFAULT 0');
addColumn('notifications', 'push_failed', 'INTEGER NOT NULL DEFAULT 0');
db.exec('CREATE INDEX IF NOT EXISTS idx_users_fcm_token ON users(fcm_token)');
// Hidden plans used for admin grants ("Zawadi") and promo offers ("Ofa Maalum"). Not sold directly in plans list.
db.prepare(`INSERT OR IGNORE INTO plans (id, name, price, duration_days, is_popular, is_active, sort)
            VALUES ('gift', 'Zawadi', 0, 1, 0, 0, 999)`).run();
db.prepare(`INSERT OR IGNORE INTO plans (id, name, price, duration_days, is_popular, is_active, sort)
            VALUES ('offer', 'Ofa Maalum', 0, 1, 0, 0, 998)`).run();
db.exec('CREATE UNIQUE INDEX IF NOT EXISTS idx_fixtures_ext ON fixtures(ext_id)');
// Move channels from the old multi-link list to the single stream URL (prefer an "Auto" link).
for (const ch of db.prepare("SELECT id, streams FROM channels WHERE stream_url IS NULL OR TRIM(stream_url) = ''").all()) {
  let list = [];
  try { list = JSON.parse(ch.streams || '[]'); } catch { /* ignore bad JSON */ }
  const pick = list.find((s) => /auto/i.test(s?.label || '')) || list[0];
  if (pick?.url) db.prepare('UPDATE channels SET stream_url = ? WHERE id = ?').run(String(pick.url).trim(), ch.id);
}
// Existing channels that already have a logo URL should keep showing the image.
db.prepare(`UPDATE channels SET thumb_style = 'url' WHERE thumb_style = 'text' AND logo_url IS NOT NULL AND TRIM(logo_url) != ''`).run();

module.exports = db;
