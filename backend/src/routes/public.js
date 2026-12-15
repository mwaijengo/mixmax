const express = require('express');
const db = require('../db');
const config = require('../config');
const S = require('../services/serializers');
const { signUser, requireUser, optionalUser } = require('../middleware/auth');
const { activeSubscription } = require('../services/subscription');
const appSettings = require('../services/appSettings');

const r = express.Router();

/* ---------- Auth (device based, no password) ---------- */
r.post('/auth/device', (req, res) => {
  const deviceId = String(req.body?.deviceId || '').trim();
  if (deviceId.length < 8 || deviceId.length > 128) return res.status(400).json({ error: 'invalid deviceId' });
  let user = db.prepare('SELECT * FROM users WHERE device_id = ?').get(deviceId);
  if (!user) {
    const info = db.prepare('INSERT INTO users (device_id) VALUES (?)').run(deviceId);
    user = db.prepare('SELECT * FROM users WHERE id = ?').get(info.lastInsertRowid);
  }
  res.json({ token: signUser(user), user: publicUser(user) });
});

function publicUser(u) {
  return { id: u.id, name: u.name, phone: u.phone, createdAt: u.created_at };
}

r.get('/me', requireUser, (req, res) => {
  res.json({ user: publicUser(req.user), subscription: activeSubscription(req.user.id) });
});

r.patch('/me', requireUser, (req, res) => {
  const { normalizePhone } = require('../payments');
  const name = req.body?.name !== undefined ? String(req.body.name).trim().slice(0, 80) : req.user.name;
  let phone = req.user.phone;
  if (req.body?.phone !== undefined) {
    phone = normalizePhone(req.body.phone);
    if (!phone) return res.status(400).json({ error: 'Namba ya simu si sahihi' });
  }
  db.prepare('UPDATE users SET name = ?, phone = ? WHERE id = ?').run(name, phone, req.user.id);
  const user = db.prepare('SELECT * FROM users WHERE id = ?').get(req.user.id);
  res.json({ user: publicUser(user) });
});

/* ---------- Config ---------- */
r.get('/config', (_req, res) => {
  const rows = db.prepare("SELECT key, value FROM app_config WHERE key NOT IN ('player', 'payments')").all();
  const out = {};
  for (const { key, value } of rows) {
    try { out[key] = JSON.parse(value); } catch { out[key] = value; }
  }
  // Always complete, so the app never depends on values built into it.
  out.player = appSettings.get('player');
  out.about = appSettings.get('about');
  const pay = appSettings.get('payments');
  delete pay.provider; // server-side only
  out.payments = pay;
  res.json(out);
});

/* ---------- Home ---------- */
r.get('/home', (_req, res) => {
  const banners = db.prepare('SELECT * FROM banners WHERE is_active = 1 ORDER BY sort, id').all().map(S.banner);
  const featured = db.prepare('SELECT * FROM channels WHERE is_active = 1 AND is_featured = 1 ORDER BY sort, id').all().map((c) => S.channel(c));
  const channels = db.prepare('SELECT * FROM channels WHERE is_active = 1 ORDER BY sort, id').all().map((c) => S.channel(c));
  res.json({ banners, featured, channels });
});

/* ---------- Channels ---------- */
r.get('/categories', (_req, res) => {
  res.json(db.prepare('SELECT id, name FROM categories ORDER BY sort, name').all());
});

r.get('/channels', (req, res) => {
  const where = ['is_active = 1'];
  const params = [];
  if (req.query.category) { where.push('category_id = ?'); params.push(String(req.query.category)); }
  if (req.query.featured === '1') where.push('is_featured = 1');
  if (req.query.q) { where.push('name LIKE ?'); params.push(`%${String(req.query.q).slice(0, 50)}%`); }
  const rows = db.prepare(`SELECT * FROM channels WHERE ${where.join(' AND ')} ORDER BY sort, id`).all(...params);
  res.json(rows.map((c) => S.channel(c)));
});

r.get('/channels/:id', (req, res) => {
  const row = db.prepare('SELECT * FROM channels WHERE id = ? AND is_active = 1').get(req.params.id);
  if (!row) return res.status(404).json({ error: 'not found' });
  res.json(S.channel(row));
});

/** Stream URLs are only released to subscribers (or for free channels). */
r.get('/channels/:id/stream', requireUser, (req, res) => {
  const row = db.prepare('SELECT * FROM channels WHERE id = ? AND is_active = 1').get(req.params.id);
  if (!row) return res.status(404).json({ error: 'not found' });
  const sub = activeSubscription(req.user.id);
  if (!row.is_free && !sub) {
    return res.status(402).json({ error: 'subscription_required', message: 'Lipia kifurushi ili kutazama kituo hiki' });
  }
  const stream = S.stream(row);
  if (!stream) return res.status(503).json({ error: 'no_stream', message: 'Kituo hiki hakipatikani kwa sasa' });
  // `streams` keeps app versions from before the single-link change working (plain links only).
  // `player` is sent with every play, so playback fixes from the admin reach users immediately.
  res.json({ channel: S.channel(row), stream, player: S.playerFor(row, appSettings.get('player')), streams: [{ label: 'Auto', url: stream.url }] });
});

r.get('/channels/:id/live-match', (req, res) => {
  const row = db.prepare(`SELECT * FROM fixtures WHERE channel_id = ? AND status = 'live'
                          ORDER BY kickoff_at DESC LIMIT 1`).get(req.params.id);
  if (!row) return res.json(null);
  const league = db.prepare('SELECT * FROM leagues WHERE id = ?').get(row.league_id);
  res.json({ ...S.fixture(row), league: league ? leagueOut(league) : null });
});

/* ---------- Fixtures (Ratiba) ---------- */
function leagueOut(l) {
  return { id: l.id, name: l.name, country: l.country, logoUrl: l.logo_url };
}

function localDayRange(dateStr) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) return null;
  const start = new Date(`${dateStr}T00:00:00${config.tzOffset}`);
  if (isNaN(start)) return null;
  const end = new Date(start.getTime() + 86400000);
  return [start.toISOString(), end.toISOString()];
}

function localDateString(d) {
  const sign = config.tzOffset.startsWith('-') ? -1 : 1;
  const [h, m] = config.tzOffset.slice(1).split(':').map(Number);
  const shifted = new Date(d.getTime() + sign * (h * 60 + m) * 60000);
  return shifted.toISOString().slice(0, 10);
}

/** Next N days (starting today, local time) that have fixtures; today and tomorrow are always included. */
r.get('/fixtures/days', (req, res) => {
  const count = Math.min(parseInt(req.query.count || '5', 10) || 5, 14);
  const today = localDateString(new Date());
  const rows = db.prepare('SELECT kickoff_at FROM fixtures WHERE kickoff_at >= ? ORDER BY kickoff_at')
    .all(localDayRange(today)[0]);
  const days = new Map();
  days.set(today, 0);
  const tomorrow = localDateString(new Date(Date.now() + 86400000));
  days.set(tomorrow, 0);
  for (const { kickoff_at } of rows) {
    const d = localDateString(new Date(kickoff_at));
    days.set(d, (days.get(d) || 0) + 1);
  }
  const out = [...days.entries()].sort((a, b) => a[0].localeCompare(b[0]))
    .filter(([d, n], i) => i < 2 || n > 0)
    .slice(0, count)
    .map(([date, matches]) => ({ date, matches }));
  res.json({ today, days: out });
});

r.get('/fixtures', (req, res) => {
  const date = String(req.query.date || localDateString(new Date()));
  const range = localDayRange(date);
  if (!range) return res.status(400).json({ error: 'invalid date' });
  const where = ['kickoff_at >= ?', 'kickoff_at < ?'];
  const params = [...range];
  if (req.query.league) { where.push('league_id = ?'); params.push(String(req.query.league)); }
  const rows = db.prepare(`SELECT * FROM fixtures WHERE ${where.join(' AND ')} ORDER BY kickoff_at`).all(...params);
  const leagues = db.prepare('SELECT * FROM leagues ORDER BY sort, name').all();
  const groups = leagues
    .map((l) => ({ league: leagueOut(l), fixtures: rows.filter((f) => f.league_id === l.id).map(S.fixture) }))
    .filter((g) => g.fixtures.length);
  res.json({ date, groups });
});

/** All upcoming fixtures for one league ("Tazama Zote"). */
r.get('/leagues/:id/fixtures', (req, res) => {
  const league = db.prepare('SELECT * FROM leagues WHERE id = ?').get(req.params.id);
  if (!league) return res.status(404).json({ error: 'not found' });
  const from = localDayRange(localDateString(new Date()))[0];
  const rows = db.prepare('SELECT * FROM fixtures WHERE league_id = ? AND kickoff_at >= ? ORDER BY kickoff_at LIMIT 100')
    .all(league.id, from);
  res.json({ league: leagueOut(league), fixtures: rows.map(S.fixture) });
});

/* ---------- Notifications (inbox) ---------- */
r.get('/notifications', requireUser, (req, res) => {
  const subscribed = activeSubscription(req.user.id) ? 1 : 0;
  const rows = db.prepare(`SELECT * FROM notifications
                           WHERE audience = 'all'
                              OR (audience = 'subscribed' AND ? = 1)
                              OR (audience = 'free' AND ? = 0)
                              OR (audience = 'user' AND user_id = ?)
                           ORDER BY id DESC LIMIT 50`).all(subscribed, subscribed, req.user.id);
  res.json(rows.map((n) => ({
    id: n.id,
    title: n.title,
    body: n.body,
    channelId: n.channel_id,
    createdAt: `${n.created_at.replace(' ', 'T')}Z`,
  })));
});

/* ---------- Plans ---------- */
r.get('/plans', optionalUser, (_req, res) => {
  res.json(db.prepare('SELECT * FROM plans WHERE is_active = 1 ORDER BY sort, price').all().map(S.plan));
});

module.exports = r;
module.exports.localDateString = localDateString;
