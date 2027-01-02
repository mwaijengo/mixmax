/**
 * Admin API. Every request needs header:  X-Admin-Key: <ADMIN_API_KEY>
 * Generic CRUD for content tables + helpers for live scores and subscriptions.
 */
const express = require('express');
const { rateLimit } = require('express-rate-limit');
const db = require('../db');
const config = require('../config');
const { requireAdmin, signAdmin, safeEqual } = require('../middleware/auth');
const { grantPlan, grantTime, activeSubscription } = require('../services/subscription');
const S = require('../services/serializers');
const { settle } = require('./payments');
const appSettings = require('../services/appSettings');
const fcm = require('../services/fcm');

const r = express.Router();

/* ---------- Login: the admin app only asks for the password ---------- */
r.post('/login',
  rateLimit({ windowMs: 60_000, limit: 10, standardHeaders: true, legacyHeaders: false, message: { error: 'too_many_attempts' } }),
  (req, res) => {
    const password = String(req.body?.password ?? '');
    if (!config.adminPassword || !safeEqual(password, config.adminPassword)) {
      return res.status(401).json({ error: 'wrong_password', message: 'Password si sahihi' });
    }
    res.json({ token: signAdmin(), expiresInHours: 12 });
  });

r.use(requireAdmin);

/** Hand-editing score/status/teams/time of a synced match turns it into a manual one the sync leaves alone. */
r.patch('/fixtures/:id', (req, _res, next) => {
  const touched = ['status', 'home_score', 'away_score', 'minute', 'kickoff_at', 'home_team', 'away_team', 'league_id']
    .some((k) => req.body && req.body[k] !== undefined);
  if (touched) db.prepare("UPDATE fixtures SET source = 'manual' WHERE id = ? AND source = 'sportsdb'").run(req.params.id);
  next();
});

/** Deleting a synced match must stick: remember it so the live-data sync does not re-create it. */
r.delete('/fixtures/:id', (req, res) => {
  const row = db.prepare('SELECT ext_id FROM fixtures WHERE id = ?').get(req.params.id);
  if (!row) return res.status(404).json({ error: 'not found' });
  db.transaction(() => {
    if (row.ext_id) db.prepare('INSERT OR IGNORE INTO hidden_fixtures (ext_id) VALUES (?)').run(row.ext_id);
    db.prepare('DELETE FROM fixtures WHERE id = ?').run(req.params.id);
  })();
  res.json({ ok: true });
});

// table -> allowed columns (API uses snake_case column names directly)
const TABLES = {
  categories: { pk: 'id', cols: ['id', 'name', 'sort'] },
  channels: {
    pk: 'id',
    cols: ['slug', 'name', 'thumb_style', 'logo_url', 'category_id', 'is_featured', 'is_free', 'is_active', 'is_live', 'sort',
      'stream_url', 'stream_format', 'drm_type', 'drm_license_url', 'drm_keys', 'referer', 'origin', 'user_agent',
      'extra_headers', 'player_engine'],
  },
  banners: { pk: 'id', cols: ['title', 'subtitle', 'image_url', 'cta_label', 'channel_id', 'sort', 'is_active'] },
  leagues: { pk: 'id', cols: ['id', 'name', 'country', 'logo_url', 'sort'] },
  fixtures: { pk: 'id', cols: ['league_id', 'home_team', 'home_short', 'home_logo', 'away_team', 'away_short', 'away_logo', 'kickoff_at', 'channel_id', 'status', 'home_score', 'away_score', 'minute'] },
  plans: { pk: 'id', cols: ['id', 'name', 'price', 'duration_days', 'is_popular', 'is_active', 'sort'] },
};

function clean(table, body) {
  const out = {};
  for (const c of TABLES[table].cols) {
    if (body[c] === undefined) continue;
    let v = body[c];
    if (typeof v === 'boolean') v = v ? 1 : 0;
    out[c] = v;
  }
  if (table === 'channels') checkChannel(out);
  return out;
}

const ENUMS = {
  stream_format: ['auto', 'hls', 'dash', 'other'],
  drm_type: ['none', 'clearkey', 'widevine'],
  player_engine: ['default', 'exo', 'webview', 'basic'],
};

/** Rejects channel values the player could not use. Throws Error with an admin-facing message. */
function checkChannel(d) {
  for (const [k, allowed] of Object.entries(ENUMS)) {
    if (d[k] !== undefined && d[k] !== null && !allowed.includes(d[k])) throw new Error(`${k} must be one of: ${allowed.join(', ')}`);
    if (d[k] === null) delete d[k]; // NOT NULL columns keep their default
  }
  for (const k of ['stream_url', 'drm_license_url', 'referer', 'origin']) {
    if (d[k] === undefined || d[k] === null) continue;
    d[k] = String(d[k]).trim() || null;
    if (d[k] && !/^https?:\/\//i.test(d[k])) throw new Error(`${k} must start with http:// or https://`);
  }
  if (d.extra_headers !== undefined && d.extra_headers !== null) {
    const lines = String(d.extra_headers).split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
    for (const l of lines) {
      if (!/^[A-Za-z0-9-]+\s*:\s*\S/.test(l)) throw new Error(`Header line "${l}" must look like  Name: value`);
    }
    d.extra_headers = lines.join('\n') || null;
  }
  if (d.drm_keys !== undefined && d.drm_keys !== null) {
    const pairs = String(d.drm_keys).split(/[\s,]+/).filter(Boolean);
    for (const p of pairs) {
      if (!/^[0-9a-f]{32}:[0-9a-f]{32}$/i.test(p)) throw new Error(`ClearKey "${p}" must be KID:KEY, each 32 hex characters`);
    }
    d.drm_keys = pairs.map((p) => p.toLowerCase()).join('\n') || null;
  }
}

for (const table of Object.keys(TABLES)) {
  const { pk } = TABLES[table];

  r.get(`/${table}`, (_req, res) => res.json(db.prepare(`SELECT * FROM ${table} ORDER BY 1`).all()));

  r.get(`/${table}/:id`, (req, res) => {
    const row = db.prepare(`SELECT * FROM ${table} WHERE ${pk} = ?`).get(req.params.id);
    row ? res.json(row) : res.status(404).json({ error: 'not found' });
  });

  r.post(`/${table}`, (req, res) => {
    let data;
    try { data = clean(table, req.body || {}); } catch (e) { return res.status(400).json({ error: e.message }); }
    const keys = Object.keys(data);
    if (!keys.length) return res.status(400).json({ error: 'empty body' });
    try {
      const info = db.prepare(`INSERT INTO ${table} (${keys.join(',')}) VALUES (${keys.map(() => '?').join(',')})`)
        .run(...keys.map((k) => data[k]));
      const id = data[pk] ?? info.lastInsertRowid;
      if (table === 'channels' || table === 'categories' || table === 'banners' || table === 'plans') db.flush('TRUNCATE');
      res.status(201).json(db.prepare(`SELECT * FROM ${table} WHERE ${pk} = ?`).get(id));
    } catch (e) {
      res.status(400).json({ error: e.message });
    }
  });

  r.patch(`/${table}/:id`, (req, res) => {
    let data;
    try { data = clean(table, req.body || {}); } catch (e) { return res.status(400).json({ error: e.message }); }
    delete data[pk];
    const keys = Object.keys(data);
    if (!keys.length) return res.status(400).json({ error: 'empty body' });
    try {
      const info = db.prepare(`UPDATE ${table} SET ${keys.map((k) => `${k} = ?`).join(',')} WHERE ${pk} = ?`)
        .run(...keys.map((k) => data[k]), req.params.id);
      if (!info.changes) return res.status(404).json({ error: 'not found' });
      if (table === 'channels' || table === 'categories' || table === 'banners' || table === 'plans') db.flush('TRUNCATE');
      res.json(db.prepare(`SELECT * FROM ${table} WHERE ${pk} = ?`).get(req.params.id));
    } catch (e) {
      res.status(400).json({ error: e.message });
    }
  });

  r.delete(`/${table}/:id`, (req, res) => {
    const info = db.prepare(`DELETE FROM ${table} WHERE ${pk} = ?`).run(req.params.id);
    if (info.changes && (table === 'channels' || table === 'categories' || table === 'banners' || table === 'plans')) db.flush('TRUNCATE');
    info.changes ? res.json({ ok: true }) : res.status(404).json({ error: 'not found' });
  });
}

/**
 * Opens a stream link from the server with the channel's headers and reports what it found:
 * HLS master (with qualities), single-quality HLS, DASH, encryption hints. Used by "Check stream" in the admin.
 */
r.post('/stream-check', async (req, res) => {
  const rawUrl = String(req.body?.url || '').trim();
  const [urlPart, ...pipeParts] = rawUrl.split('|');
  const url = urlPart.trim();
  if (!/^https?:\/\//i.test(url)) return res.status(400).json({ error: 'Enter a link that starts with http:// or https://' });
  const headers = {
    Accept: '*/*',
    'Accept-Language': 'en-US,en;q=0.9,sw;q=0.8',
    Connection: 'keep-alive',
  };
  // Decode Azam/Nagra tok_<jwt> Referer/Origin automatically if present.
  const tokMatch = /\/tok_([^.]+)\.([^.]+)\.([^/]+)\//.exec(url);
  if (tokMatch) {
    try {
      const payload = JSON.parse(Buffer.from(tokMatch[2], 'base64url').toString('utf8'));
      const allowed = String(payload.url || payload.referer || payload.origin || '').trim();
      if (/^https?:\/\//i.test(allowed)) {
        const u = new URL(allowed);
        headers.Origin = u.origin;
        headers.Referer = `${u.origin}/`;
      }
    } catch { /* ignore malformed token */ }
  }
  // Inline pipe headers (url|Referer=...&User-Agent=...)
  for (const seg of pipeParts) {
    for (const pair of seg.split('&')) {
      const i = pair.indexOf('=');
      if (i > 0) {
        const k = pair.slice(0, i).trim();
        const v = pair.slice(i + 1).trim();
        if (k && v) headers[k] = v;
      }
    }
  }
  for (const line of String(req.body?.extra_headers || '').split('\n')) {
    const i = line.indexOf(':');
    if (i > 0) headers[line.slice(0, i).trim()] = line.slice(i + 1).trim();
  }
  if (req.body?.referer) headers.Referer = String(req.body.referer);
  if (req.body?.origin) headers.Origin = String(req.body.origin);
  headers['User-Agent'] = String(req.body?.user_agent || '') || headers['User-Agent'] || appSettings.get('player').userAgent;
  const started = Date.now();
  try {
    const resp = await fetch(url, { headers, redirect: 'follow', signal: AbortSignal.timeout(10_000) });
    const type = resp.headers.get('content-type') || '';
    const reader = resp.body?.getReader();
    let text = '';
    // Manifests are small; never read more than 512 KB of whatever the link returns.
    while (reader && text.length < 512 * 1024) {
      const { done, value } = await reader.read();
      if (done) break;
      text += Buffer.from(value).toString('utf8');
    }
    reader?.cancel().catch(() => {});
    res.json({ ok: resp.ok, status: resp.status, ms: Date.now() - started, contentType: type, finalUrl: resp.url, ...inspectManifest(text) });
  } catch (e) {
    res.json({ ok: false, status: 0, ms: Date.now() - started, error: e.name === 'TimeoutError' ? 'No answer within 10 seconds' : e.message });
  }
});

function inspectManifest(text) {
  if (text.startsWith('#EXTM3U')) {
    const byKey = new Map(); // one row per height (or per bitrate when there is no resolution)
    for (const [, attrs] of text.matchAll(/#EXT-X-STREAM-INF:([^\n]*)/g)) {
      const height = Number(/RESOLUTION=\d+x(\d+)/.exec(attrs)?.[1]) || null;
      const bandwidth = Number(/(?:^|,)BANDWIDTH=(\d+)/.exec(attrs)?.[1]) || null;
      const key = height ?? `bw${bandwidth}`;
      if (!byKey.has(key) || (bandwidth || 0) > (byKey.get(key).bandwidth || 0)) byKey.set(key, { height, bandwidth });
    }
    const variants = [...byKey.values()].sort((a, b) => (b.height || 0) - (a.height || 0) || (b.bandwidth || 0) - (a.bandwidth || 0));
    const method = /#EXT-X-(?:SESSION-)?KEY:[^\n]*METHOD=([A-Z0-9-]+)/.exec(text)?.[1];
    return {
      kind: text.includes('#EXT-X-STREAM-INF') ? 'hls-master' : 'hls-media',
      variants,
      encryption: method && method !== 'NONE' ? method : null,
    };
  }
  if (/<MPD[\s>]/.test(text)) {
    const byHeight = new Map();
    for (const [tag] of text.matchAll(/<Representation\b[^>]*>/g)) {
      const h = Number(/\sheight="(\d+)"/.exec(tag)?.[1]);
      if (!h) continue; // audio / text tracks
      const bw = Number(/\sbandwidth="(\d+)"/.exec(tag)?.[1]) || null;
      if (!byHeight.has(h) || (bw || 0) > (byHeight.get(h) || 0)) byHeight.set(h, bw);
    }
    const variants = [...byHeight].sort((a, b) => b[0] - a[0]).map(([height, bandwidth]) => ({ height, bandwidth }));
    const schemes = [];
    if (/edef8ba9-79d6-4ace-a3c8-27dcd51d21ed/i.test(text)) schemes.push('widevine');
    if (/e2719d58-a985-b3c9-781a-b030af78d30e|1077efec-c0b2-4d02-ace3-3c1e52e2fb4b/i.test(text)) schemes.push('clearkey');
    if (/9a04f079-9840-4286-ab92-e65be0885f95/i.test(text)) schemes.push('playready');
    const encrypted = /<ContentProtection/i.test(text);
    return { kind: 'dash', variants, encryption: encrypted ? (schemes.join(', ') || 'cenc') : null };
  }
  return { kind: 'unknown', variants: [], encryption: null };
}

/* Player and payment settings (see services/appSettings.js). GET returns current values and defaults. */
r.get('/settings/:section', (req, res) => {
  const d = appSettings.DEFAULTS[req.params.section];
  if (!d) return res.status(404).json({ error: 'not found' });
  const extra = req.params.section === 'payments'
    ? { providers: require('../payments').PROVIDERS, envProvider: config.payments.provider, activeProvider: appSettings.paymentProviderName() }
    : req.params.section === 'about' ? { icons: appSettings.LINK_ICONS } : {};
  res.json({ values: appSettings.get(req.params.section), defaults: d, ...extra });
});
r.put('/settings/:section', (req, res) => {
  if (!appSettings.DEFAULTS[req.params.section]) return res.status(404).json({ error: 'not found' });
  try {
    res.json({ values: appSettings.save(req.params.section, req.body) });
  } catch (e) {
    res.status(400).json({ error: e.message });
  }
});

/* App config: whatsapp, support phone, version, apk url, about, terms... */
r.get('/config', (_req, res) => res.json(db.prepare("SELECT * FROM app_config WHERE key NOT IN ('player', 'payments', 'about', 'ui')").all()));
r.put('/config', (req, res) => {
  const up = db.prepare('INSERT INTO app_config (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value');
  // player / payments are saved through /settings so they are validated.
  const tx = db.transaction((obj) => { for (const [k, v] of Object.entries(obj)) if (!appSettings.DEFAULTS[k]) up.run(k, JSON.stringify(v)); });
  tx(req.body || {});
  res.json({ ok: true });
});

/* Users, payments, subscriptions */
/** List users. ?q= name/phone/id/device ID, ?filter=all|active|expired|none, ?limit=&offset= */
r.get('/users', (req, res) => {
  const q = String(req.query.q || '').trim();
  const filter = String(req.query.filter || 'all');
  const limit = Math.min(parseInt(req.query.limit || '50', 10) || 50, 200);
  const offset = Math.max(parseInt(req.query.offset || '0', 10) || 0, 0);
  const now = new Date().toISOString();

  const where = [];
  const params = [];
  if (q) {
    // Device ID as the app shows it (e.g. 3F9A-0C21-B7E4) matches the start of the stored ID.
    const dev = q.replace(/[^0-9a-z]/gi, '').toLowerCase();
    where.push("(COALESCE(u.phone,'') LIKE ? OR COALESCE(u.name,'') LIKE ? OR CAST(u.id AS TEXT) = ? OR (length(?) >= 6 AND lower(u.device_id) LIKE ?))");
    params.push(`%${q}%`, `%${q}%`, q, dev, `${dev}%`);
  }
  const lastExp = '(SELECT MAX(expires_at) FROM subscriptions s WHERE s.user_id = u.id)';
  if (filter === 'active') { where.push(`${lastExp} > ?`); params.push(now); }
  else if (filter === 'expired') { where.push(`${lastExp} <= ?`); params.push(now); }
  else if (filter === 'none') where.push(`${lastExp} IS NULL`);
  const w = where.length ? `WHERE ${where.join(' AND ')}` : '';

  const total = db.prepare(`SELECT COUNT(*) n FROM users u ${w}`).get(...params).n;
  const rows = db.prepare(`SELECT u.*, (SELECT COUNT(*) FROM payments p WHERE p.user_id = u.id AND p.status = 'success') AS paid_count
                           FROM users u ${w} ORDER BY u.id DESC LIMIT ? OFFSET ?`).all(...params, limit, offset);
  res.json({ total, items: rows.map((u) => ({ ...u, subscription: activeSubscription(u.id) })) });
});

r.get('/users/:id', (req, res) => {
  const u = db.prepare('SELECT * FROM users WHERE id = ?').get(req.params.id);
  if (!u) return res.status(404).json({ error: 'not found' });
  res.json({
    ...u,
    subscription: activeSubscription(u.id),
    subscriptions: db.prepare(`SELECT s.*, p.name AS plan_name FROM subscriptions s JOIN plans p ON p.id = s.plan_id
                               WHERE s.user_id = ? ORDER BY s.id DESC LIMIT 50`).all(u.id),
    payments: db.prepare('SELECT * FROM payments WHERE user_id = ? ORDER BY id DESC LIMIT 50').all(u.id),
  });
});

r.patch('/users/:id', (req, res) => {
  const u = db.prepare('SELECT * FROM users WHERE id = ?').get(req.params.id);
  if (!u) return res.status(404).json({ error: 'not found' });
  const name = req.body?.name !== undefined ? String(req.body.name).trim().slice(0, 80) : u.name;
  const phone = req.body?.phone !== undefined ? String(req.body.phone).trim().slice(0, 20) : u.phone;
  db.prepare('UPDATE users SET name = ?, phone = ? WHERE id = ?').run(name || null, phone || null, u.id);
  res.json(db.prepare('SELECT * FROM users WHERE id = ?').get(u.id));
});

/** Ends the user's access right now. */
r.post('/users/:id/revoke', (req, res) => {
  const info = db.prepare('UPDATE subscriptions SET expires_at = ? WHERE user_id = ? AND expires_at > ?')
    .run(new Date().toISOString(), req.params.id, new Date().toISOString());
  res.json({ ok: true, revoked: info.changes });
});

r.delete('/users/:id', (req, res) => {
  const info = db.prepare('DELETE FROM users WHERE id = ?').run(req.params.id);
  info.changes ? res.json({ ok: true }) : res.status(404).json({ error: 'not found' });
});

r.post('/users/:id/grant', (req, res) => {
  try {
    const b = req.body || {};
    // { amount, unit, mode, planId?, note? } = any length; { planId } alone = that plan's length (older admin apps).
    if (b.amount !== undefined) return res.json(grantTime(Number(req.params.id), b));
    const sub = grantPlan(Number(req.params.id), b.planId, null);
    db.prepare("UPDATE subscriptions SET source = 'admin' WHERE id = (SELECT MAX(id) FROM subscriptions WHERE user_id = ?)").run(Number(req.params.id));
    res.json(sub);
  } catch (e) {
    res.status(400).json({ error: e.message });
  }
});

r.get('/payments', (req, res) => {
  const status = req.query.status;
  const rows = status
    ? db.prepare('SELECT * FROM payments WHERE status = ? ORDER BY id DESC LIMIT 500').all(status)
    : db.prepare('SELECT * FROM payments ORDER BY id DESC LIMIT 500').all();
  res.json(rows);
});

/** Manually confirm/fail a pending payment (e.g. after checking the provider portal). */
r.post('/payments/:reference/settle', (req, res) => {
  const p = settle({ reference: req.params.reference, success: !!req.body?.success, message: 'manual: ' + (req.body?.note || '') });
  p ? res.json(p) : res.status(404).json({ error: 'not found' });
});

/** Payments with the payer's name/plan, for the admin list. */
r.get('/payments-view', (req, res) => {
  const status = req.query.status ? String(req.query.status) : null;
  const rows = db.prepare(`SELECT p.*, u.name AS user_name, pl.name AS plan_name FROM payments p
                           LEFT JOIN users u ON u.id = p.user_id LEFT JOIN plans pl ON pl.id = p.plan_id
                           ${status ? 'WHERE p.status = ?' : ''} ORDER BY p.id DESC LIMIT 300`).all(...(status ? [status] : []));
  res.json(rows);
});

/** Dashboard numbers + 7-day series (days in app time zone). */
r.get('/stats', (_req, res) => {
  const now = new Date().toISOString();
  const off = `${config.tzOffset.startsWith('-') ? '-' : '+'}${parseInt(config.tzOffset.slice(1), 10)} hours`;
  const days = [];
  for (let i = 6; i >= 0; i--) {
    const shifted = new Date(Date.now() + parseInt(off, 10) * 3600000 - i * 86400000);
    days.push(shifted.toISOString().slice(0, 10));
  }
  const signupRows = db.prepare(`SELECT date(created_at, ?) d, COUNT(*) n FROM users GROUP BY d`).all(off);
  const revenueRows = db.prepare(`SELECT date(updated_at, ?) d, SUM(amount) n FROM payments WHERE status = 'success' GROUP BY d`).all(off);
  const sMap = Object.fromEntries(signupRows.map((x) => [x.d, x.n]));
  const rMap = Object.fromEntries(revenueRows.map((x) => [x.d, x.n]));
  const n = (sql, ...p) => db.prepare(sql).get(...p).n;
  const users = n('SELECT COUNT(*) n FROM users');
  const active = n('SELECT COUNT(DISTINCT user_id) n FROM subscriptions WHERE expires_at > ?', now);
  res.json({
    users,
    activeSubscribers: active,
    expiredUsers: n('SELECT COUNT(*) n FROM users u WHERE (SELECT MAX(expires_at) FROM subscriptions s WHERE s.user_id = u.id) <= ?', now),
    newUsersToday: sMap[days[6]] || 0,
    revenueTzs: n("SELECT COALESCE(SUM(amount),0) n FROM payments WHERE status = 'success'"),
    revenue30dTzs: n("SELECT COALESCE(SUM(amount),0) n FROM payments WHERE status = 'success' AND updated_at >= datetime('now','-30 days')"),
    pendingPayments: n("SELECT COUNT(*) n FROM payments WHERE status = 'pending'"),
    failedPayments: n("SELECT COUNT(*) n FROM payments WHERE status = 'failed'"),
    channels: n('SELECT COUNT(*) n FROM channels'),
    activeChannels: n('SELECT COUNT(*) n FROM channels WHERE is_active = 1'),
    liveMatches: n("SELECT COUNT(*) n FROM fixtures WHERE status = 'live'"),
    upcomingMatches: n("SELECT COUNT(*) n FROM fixtures WHERE status = 'scheduled' AND kickoff_at >= ?", now),
    notificationsSent: n('SELECT COUNT(*) n FROM notifications'),
    pushTokens: n("SELECT COUNT(*) n FROM users WHERE fcm_token IS NOT NULL AND TRIM(fcm_token) != ''"),
    pushConfigured: fcm.isConfigured(),
    magazineMode: !!appSettings.get('ui').magazineMode,
    series: days.map((d) => ({ date: d, signups: sMap[d] || 0, revenue: rMap[d] || 0 })),
  });
});

/** Matches for the admin list with league/channel names. ?scope=live|upcoming|finished|all &q= */
r.get('/matches', (req, res) => {
  const scope = String(req.query.scope || 'all');
  const q = String(req.query.q || '').trim();
  const where = [];
  const params = [];
  if (scope === 'live') where.push("f.status = 'live'");
  else if (scope === 'upcoming') where.push("f.status = 'scheduled'");
  else if (scope === 'finished') where.push("f.status = 'finished'");
  if (q) { where.push('(f.home_team LIKE ? OR f.away_team LIKE ?)'); params.push(`%${q}%`, `%${q}%`); }
  const order = scope === 'finished' ? 'f.kickoff_at DESC' : scope === 'all'
    ? "CASE f.status WHEN 'live' THEN 0 WHEN 'scheduled' THEN 1 ELSE 2 END, CASE WHEN f.status = 'finished' THEN -strftime('%s', f.kickoff_at) ELSE strftime('%s', f.kickoff_at) END"
    : 'f.kickoff_at ASC';
  const rows = db.prepare(`SELECT f.*, l.name AS league_name, c.name AS channel_name FROM fixtures f
                           LEFT JOIN leagues l ON l.id = f.league_id LEFT JOIN channels c ON c.id = f.channel_id
                           ${where.length ? 'WHERE ' + where.join(' AND ') : ''} ORDER BY ${order} LIMIT 300`).all(...params);
  res.json(rows);
});

/* ---------- Notifications (shown in the app's inbox) ---------- */
function audienceCount(audience, userId) {
  const now = new Date().toISOString();
  const total = db.prepare('SELECT COUNT(*) n FROM users').get().n;
  const active = db.prepare('SELECT COUNT(DISTINCT user_id) n FROM subscriptions WHERE expires_at > ?').get(now).n;
  if (audience === 'subscribed') return active;
  if (audience === 'free') return total - active;
  if (audience === 'user') return userId ? 1 : 0;
  return total;
}

r.get('/notifications', (_req, res) => {
  const rows = db.prepare(`SELECT n.*, c.name AS channel_name, u.name AS user_name, u.phone AS user_phone FROM notifications n
                           LEFT JOIN channels c ON c.id = n.channel_id LEFT JOIN users u ON u.id = n.user_id
                           ORDER BY n.id DESC LIMIT 200`).all();
  res.json(rows.map((n) => ({ ...n, recipients: audienceCount(n.audience, n.user_id) })));
});

r.post('/notifications', async (req, res) => {
  const title = String(req.body?.title || '').trim().slice(0, 80);
  const body = String(req.body?.body || '').trim().slice(0, 500);
  const audience = String(req.body?.audience || 'all');
  const userId = req.body?.user_id ? Number(req.body.user_id) : null;
  const channelId = req.body?.channel_id ? Number(req.body.channel_id) : null;
  if (!title || !body) return res.status(400).json({ error: 'Weka kichwa na ujumbe' });
  if (!['all', 'subscribed', 'free', 'user'].includes(audience)) return res.status(400).json({ error: 'invalid audience' });
  if (audience === 'user' && !db.prepare('SELECT 1 FROM users WHERE id = ?').get(userId)) return res.status(400).json({ error: 'Mtumiaji hajapatikana' });
  const info = db.prepare('INSERT INTO notifications (title, body, audience, user_id, channel_id) VALUES (?,?,?,?,?)')
    .run(title, body, audience, audience === 'user' ? userId : null, channelId);
  db.flush('PASSIVE');
  const push = await fcm.sendNotification({
    id: info.lastInsertRowid,
    title,
    body,
    audience,
    userId: audience === 'user' ? userId : null,
    channelId,
  });
  res.status(201).json({
    id: info.lastInsertRowid,
    recipients: audienceCount(audience, userId),
    push,
  });
});

r.delete('/notifications/:id', (req, res) => {
  const info = db.prepare('DELETE FROM notifications WHERE id = ?').run(req.params.id);
  info.changes ? res.json({ ok: true }) : res.status(404).json({ error: 'not found' });
});

/* ---------- Promotional Flash Offers (Ofa) ---------- */
const OFFER_UNITS = { hours: 8760, days: 1825, weeks: 260, months: 60 };

function validateOfferBody(body, partial = false) {
  const out = {};
  if (!partial || body.name !== undefined) {
    const name = String(body.name || '').trim().slice(0, 80);
    if (!name) throw new Error('Weka jina la ofa');
    out.name = name;
  }
  if (body.description !== undefined) {
    out.description = String(body.description || '').trim().slice(0, 240) || null;
  }
  if (!partial || body.duration_unit !== undefined || body.duration_value !== undefined) {
    const unit = String(body.duration_unit || 'days').trim().toLowerCase();
    const maxVal = OFFER_UNITS[unit];
    if (!maxVal) throw new Error('duration_unit must be hours, days, weeks or months');
    const val = Number(body.duration_value);
    if (!Number.isInteger(val) || val < 1 || val > maxVal) {
      throw new Error(`duration_value must be 1–${maxVal} ${unit}`);
    }
    out.duration_unit = unit;
    out.duration_value = val;
  }
  if (!partial || body.is_free !== undefined || body.price !== undefined) {
    const isFree = body.is_free === true || body.is_free === 1 || body.is_free === 'true';
    const price = isFree ? 0 : Math.round(Number(body.price || 0));
    if (!isFree && (!Number.isFinite(price) || price < 100 || price > 10000000)) {
      throw new Error('Weka bei sahihi (Tsh 100+) au chagua Bure');
    }
    out.is_free = isFree ? 1 : 0;
    out.price = isFree ? 0 : price;
  }
  if (body.original_price !== undefined) {
    const orig = body.original_price === null || body.original_price === '' ? null : Math.round(Number(body.original_price));
    if (orig !== null && (!Number.isFinite(orig) || orig < 0)) throw new Error('original_price invalid');
    out.original_price = orig;
  }
  if (!partial || body.max_claims !== undefined) {
    const maxClaims = Number(body.max_claims);
    if (!Number.isInteger(maxClaims) || maxClaims < 1 || maxClaims > 1000000) {
      throw new Error('Weka idadi ya watumiaji (1–1,000,000)');
    }
    out.max_claims = maxClaims;
  }
  if (!partial || body.expires_at !== undefined) {
    const dt = new Date(body.expires_at);
    if (isNaN(dt.getTime())) throw new Error('Weka muda sahihi wa ofa kuisha');
    if (!partial && dt.getTime() <= Date.now()) throw new Error('Muda wa ofa kuisha lazima uwe mbele ya sasa');
    out.expires_at = dt.toISOString();
  }
  if (body.is_active !== undefined) {
    out.is_active = body.is_active === true || body.is_active === 1 || body.is_active === 'true' ? 1 : 0;
  } else if (!partial) {
    out.is_active = 1;
  }
  return out;
}

r.get('/offers', (_req, res) => {
  const rows = db.prepare('SELECT * FROM offers ORDER BY id DESC LIMIT 100').all();
  res.json(rows.map(S.offer));
});

r.post('/offers', (req, res) => {
  let data;
  try {
    data = validateOfferBody(req.body || {}, false);
  } catch (e) {
    return res.status(400).json({ error: e.message });
  }
  const cols = Object.keys(data);
  const info = db
    .prepare(`INSERT INTO offers (${cols.join(',')}) VALUES (${cols.map(() => '?').join(',')})`)
    .run(...cols.map((k) => data[k]));
  db.flush('TRUNCATE');
  const row = db.prepare('SELECT * FROM offers WHERE id = ?').get(info.lastInsertRowid);
  res.status(201).json(S.offer(row));
});

r.patch('/offers/:id', (req, res) => {
  const existing = db.prepare('SELECT * FROM offers WHERE id = ?').get(req.params.id);
  if (!existing) return res.status(404).json({ error: 'not found' });
  let data;
  try {
    data = validateOfferBody(req.body || {}, true);
  } catch (e) {
    return res.status(400).json({ error: e.message });
  }
  const cols = Object.keys(data);
  if (!cols.length) return res.status(400).json({ error: 'empty body' });
  db.prepare(`UPDATE offers SET ${cols.map((k) => `${k} = ?`).join(',')} WHERE id = ?`)
    .run(...cols.map((k) => data[k]), req.params.id);
  db.flush('TRUNCATE');
  res.json(S.offer(db.prepare('SELECT * FROM offers WHERE id = ?').get(req.params.id)));
});

r.delete('/offers/:id', (req, res) => {
  const info = db.prepare('DELETE FROM offers WHERE id = ?').run(req.params.id);
  if (info.changes) db.flush('TRUNCATE');
  info.changes ? res.json({ ok: true }) : res.status(404).json({ error: 'not found' });
});

/* ---------- Danger zone: bulk delete ---------- */
const CLEAR = {
  finished_matches: () => db.prepare("DELETE FROM fixtures WHERE status = 'finished'").run().changes,
  all_matches: () => db.prepare('DELETE FROM fixtures').run().changes,
  notifications: () => db.prepare('DELETE FROM notifications').run().changes,
  banners: () => db.prepare('DELETE FROM banners').run().changes,
  channels: () => db.prepare('DELETE FROM channels').run().changes,
  payments_failed: () => db.prepare("DELETE FROM payments WHERE status = 'failed' AND id NOT IN (SELECT payment_id FROM subscriptions WHERE payment_id IS NOT NULL)").run().changes,
  users_without_plan: () => db.prepare(`DELETE FROM users WHERE id NOT IN (SELECT user_id FROM subscriptions WHERE expires_at > ?)`)
    .run(new Date().toISOString()).changes,
};

r.post('/danger/clear', (req, res) => {
  const fn = CLEAR[String(req.body?.target || '')];
  if (!fn) return res.status(400).json({ error: 'unknown target' });
  if (req.body?.confirm !== 'DELETE') return res.status(400).json({ error: 'confirmation required' });
  res.json({ ok: true, deleted: db.transaction(fn)() });
});

module.exports = r;
