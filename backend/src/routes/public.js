const express = require('express');
const crypto = require('crypto');
const db = require('../db');
const config = require('../config');
const S = require('../services/serializers');
const { signUser, requireUser, optionalUser } = require('../middleware/auth');
const { activeSubscription, grantOffer } = require('../services/subscription');
const { getProvider, enabledNetworks, normalizePhone } = require('../payments');
const { settle } = require('./payments');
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
  const rows = db.prepare("SELECT key, value FROM app_config WHERE key NOT IN ('player', 'payments', 'ui')").all();
  const out = {};
  for (const { key, value } of rows) {
    try { out[key] = JSON.parse(value); } catch { out[key] = value; }
  }
  // Always complete, so the app never depends on values built into it.
  out.player = appSettings.get('player');
  out.about = appSettings.get('about');
  out.ui = appSettings.get('ui');
  out.magazineMode = !!out.ui.magazineMode;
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

function statusRank(status) {
  if (status === 'live') return 0;
  if (status === 'scheduled') return 1;
  return 2;
}

function buildFixtureGroups(rows) {
  const leagues = db.prepare('SELECT * FROM leagues ORDER BY sort, name').all();
  const byLeague = new Map();
  for (const row of rows) {
    let list = byLeague.get(row.league_id);
    if (!list) {
      list = [];
      byLeague.set(row.league_id, list);
    }
    list.push(row);
  }
  const groups = [];
  for (const l of leagues) {
    const items = byLeague.get(l.id);
    if (!items || !items.length) continue;
    items.sort((a, b) => {
      const r = statusRank(a.status) - statusRank(b.status);
      if (r !== 0) return r;
      return String(a.kickoff_at).localeCompare(String(b.kickoff_at));
    });
    const hasLive = items.some((x) => x.status === 'live');
    groups.push({
      hasLive,
      sort: l.sort,
      league: leagueOut(l),
      fixtures: items.map(S.fixture),
    });
  }
  // Leagues with currently LIVE matches bubble to the top, preserving league sort order otherwise.
  groups.sort((a, b) => {
    if (a.hasLive !== b.hasLive) return a.hasLive ? -1 : 1;
    if (a.sort !== b.sort) return a.sort - b.sort;
    return a.league.name.localeCompare(b.league.name);
  });
  return groups.map(({ league, fixtures }) => ({ league, fixtures }));
}

/** Continuous date strip (yesterday + today + upcoming days) with total, live, and upcoming counts. */
r.get('/fixtures/days', (req, res) => {
  const count = Math.min(Math.max(parseInt(req.query.count || '7', 10) || 7, 3), 14);
  const includeYesterday = req.query.includeYesterday === '1' || req.query.includeYesterday === 'true';
  const now = Date.now();
  const today = localDateString(new Date(now));
  const startOffset = includeYesterday ? -1 : 0;
  const endOffset = includeYesterday ? count - 2 : count - 1;

  const days = new Map();
  for (let i = startOffset; i <= endOffset; i++) {
    const ymd = localDateString(new Date(now + i * 86400000));
    days.set(ymd, { matches: 0, live: 0, upcoming: 0 });
  }

  const firstDay = localDateString(new Date(now + startOffset * 86400000));
  const fromIso = localDayRange(firstDay)[0];
  const rows = db.prepare('SELECT kickoff_at, status FROM fixtures WHERE kickoff_at >= ? ORDER BY kickoff_at').all(fromIso);
  let liveNow = 0;
  for (const row of rows) {
    if (row.status === 'live') liveNow++;
    const ymd = localDateString(new Date(row.kickoff_at));
    const bucket = days.get(ymd);
    if (!bucket) continue;
    bucket.matches++;
    if (row.status === 'live') bucket.live++;
    else if (row.status === 'scheduled') bucket.upcoming++;
  }

  const out = [...days.entries()].map(([date, stats]) => ({
    date,
    matches: stats.matches,
    live: stats.live,
    upcoming: stats.upcoming,
  }));
  res.json({ today, liveNow, days: out, updatedAt: new Date().toISOString() });
});

/** All currently live matches right now across all leagues. */
r.get('/fixtures/live', (_req, res) => {
  const rows = db.prepare("SELECT * FROM fixtures WHERE status = 'live' ORDER BY kickoff_at").all();
  res.json({
    liveCount: rows.length,
    groups: buildFixtureGroups(rows),
    updatedAt: new Date().toISOString(),
  });
});

r.get('/fixtures', (req, res) => {
  const date = String(req.query.date || localDateString(new Date()));
  const range = localDayRange(date);
  if (!range) return res.status(400).json({ error: 'invalid date' });
  const where = ['kickoff_at >= ?', 'kickoff_at < ?'];
  const params = [...range];
  if (req.query.league) { where.push('league_id = ?'); params.push(String(req.query.league)); }
  if (req.query.status && ['live', 'scheduled', 'finished'].includes(String(req.query.status))) {
    where.push('status = ?');
    params.push(String(req.query.status));
  }
  const rows = db.prepare(`SELECT * FROM fixtures WHERE ${where.join(' AND ')} ORDER BY kickoff_at`).all(...params);
  let liveCount = 0;
  let upcomingCount = 0;
  let finishedCount = 0;
  for (const row of rows) {
    if (row.status === 'live') liveCount++;
    else if (row.status === 'scheduled') upcomingCount++;
    else finishedCount++;
  }
  res.json({
    date,
    liveCount,
    upcomingCount,
    finishedCount,
    groups: buildFixtureGroups(rows),
    updatedAt: new Date().toISOString(),
  });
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

/* ---------- Notifications (inbox) & FCM device token ---------- */
r.post('/push/token', requireUser, (req, res) => {
  const token = String(req.body?.token || '').trim();
  if (token.length < 20 || token.length > 512) return res.status(400).json({ error: 'invalid_token' });
  // One physical device token belongs to one user row (avoids duplicate pushes on reinstall/reset).
  db.prepare('UPDATE users SET fcm_token = NULL WHERE fcm_token = ? AND id != ?').run(token, req.user.id);
  db.prepare("UPDATE users SET fcm_token = ?, fcm_updated_at = datetime('now') WHERE id = ?").run(token, req.user.id);
  db.flush('PASSIVE');
  res.json({ ok: true });
});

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

/* ---------- Promotional Flash Offers (Ofa) ---------- */
/** Active, unexpired offers with remaining slots that this user has NOT yet claimed. */
r.get('/offers/active', requireUser, (req, res) => {
  const nowIso = new Date().toISOString();
  const rows = db
    .prepare(
      `SELECT o.*
         FROM offers o
        WHERE o.is_active = 1
          AND o.expires_at > ?
          AND o.claimed_count < o.max_claims
          AND NOT EXISTS (
            SELECT 1 FROM offer_claims oc
             WHERE oc.offer_id = o.id AND oc.user_id = ?
          )
        ORDER BY o.id DESC
        LIMIT 10`,
    )
    .all(nowIso, req.user.id);
  res.json(rows.map(S.offer));
});

const claimFreeTx = db.transaction((offerId, userId) => {
  const nowIso = new Date().toISOString();
  const offer = db.prepare('SELECT * FROM offers WHERE id = ?').get(offerId);
  if (!offer || !offer.is_active) throw Object.assign(new Error('Ofa hii haipatikani tena.'), { status: 404 });
  if (offer.expires_at <= nowIso) throw Object.assign(new Error('Muda wa ofa hii umeisha.'), { status: 410 });
  if (offer.claimed_count >= offer.max_claims) throw Object.assign(new Error('Ofa zote zimekwisha kuchukuliwa.'), { status: 410 });
  const existing = db.prepare('SELECT 1 FROM offer_claims WHERE offer_id = ? AND user_id = ?').get(offerId, userId);
  if (existing) throw Object.assign(new Error('Tayari umeshachukua ofa hii.'), { status: 409 });

  db.prepare('INSERT INTO offer_claims (offer_id, user_id) VALUES (?, ?)').run(offerId, userId);
  db.prepare('UPDATE offers SET claimed_count = claimed_count + 1 WHERE id = ?').run(offerId);
  const sub = grantOffer(userId, offer, null);
  const updatedOffer = db.prepare('SELECT * FROM offers WHERE id = ?').get(offerId);
  return { offer: updatedOffer, subscription: sub };
});

r.post('/offers/:id/claim', requireUser, async (req, res) => {
  const offerId = Number(req.params.id);
  if (!Number.isInteger(offerId) || offerId < 1) return res.status(400).json({ error: 'invalid offer id' });
  const offer = db.prepare('SELECT * FROM offers WHERE id = ?').get(offerId);
  const nowIso = new Date().toISOString();
  if (!offer || !offer.is_active) return res.status(404).json({ error: 'offer_unavailable', message: 'Ofa hii haipatikani tena.' });
  if (offer.expires_at <= nowIso) return res.status(410).json({ error: 'offer_expired', message: 'Muda wa ofa hii umeisha.' });
  if (offer.claimed_count >= offer.max_claims) return res.status(410).json({ error: 'offer_sold_out', message: 'Ofa zote zimekwisha kuchukuliwa.' });
  const already = db.prepare('SELECT 1 FROM offer_claims WHERE offer_id = ? AND user_id = ?').get(offerId, req.user.id);
  if (already) return res.status(409).json({ error: 'already_claimed', message: 'Tayari umeshachukua ofa hii.' });

  // Free offer: claim immediately & stack onto user's subscription.
  if (offer.is_free || offer.price <= 0) {
    try {
      const { offer: updated, subscription } = claimFreeTx(offerId, req.user.id);
      return res.json({
        claimed: true,
        paymentRequired: false,
        offer: S.offer(updated),
        subscription,
        message: `Hongera! Umepata ofa ya "${offer.name}".`,
      });
    } catch (e) {
      return res.status(e.status || 400).json({ error: 'claim_failed', message: e.message });
    }
  }

  // Paid discounted offer: start Mobile Money payment linked to this offer.
  const ps = appSettings.get('payments');
  if (!ps.enabled) return res.status(503).json({ error: 'payments_disabled', message: ps.disabledMessage });
  const { network, phone, name } = req.body || {};
  if (!enabledNetworks().includes(network)) return res.status(400).json({ error: 'invalid_network', message: 'Chagua mtandao wa malipo' });
  const msisdn = normalizePhone(phone);
  if (!msisdn) return res.status(400).json({ error: 'invalid_phone', message: 'Namba ya simu si sahihi' });
  const payerName = String(name || req.user.name || 'Mtumiaji').trim().slice(0, 80);

  let provider;
  try {
    provider = getProvider();
  } catch (e) {
    console.error('[offers-pay]', e.message);
    return res.status(503).json({ error: 'payments_unavailable', message: 'Malipo hayapatikani kwa sasa. Jaribu tena baadaye.' });
  }

  const reference = 'MXO' + Date.now().toString(36).toUpperCase() + crypto.randomBytes(3).toString('hex').toUpperCase();
  const info = db
    .prepare(
      `INSERT INTO payments (reference, user_id, plan_id, offer_id, amount, network, phone, payer_name, provider)
       VALUES (?, ?, 'offer', ?, ?, ?, ?, ?, ?)`,
    )
    .run(reference, req.user.id, offer.id, offer.price, network, msisdn, payerName, provider.name);

  db.prepare('UPDATE users SET name = COALESCE(NULLIF(?, ""), name), phone = COALESCE(phone, ?) WHERE id = ?')
    .run(payerName, msisdn, req.user.id);

  try {
    const result = await provider.initiate(
      { reference, amount: offer.price, phone: msisdn, network, payerName },
      { onResult: (r2) => settle(r2) },
    );
    db.prepare('UPDATE payments SET provider_ref = ?, message = ? WHERE id = ?')
      .run(result.providerRef || null, result.message || null, info.lastInsertRowid);
  } catch (e) {
    db.prepare(`UPDATE payments SET status = 'failed', message = ?, updated_at = datetime('now') WHERE id = ?`)
      .run(String(e.message).slice(0, 200), info.lastInsertRowid);
    return res.status(502).json({ error: 'payment_failed', message: 'Imeshindikana kuanzisha malipo. Jaribu tena.' });
  }

  const payment = db.prepare('SELECT * FROM payments WHERE id = ?').get(info.lastInsertRowid);
  res.status(201).json({
    claimed: false,
    paymentRequired: true,
    offer: S.offer(offer),
    payment: S.payment(payment),
  });
});

module.exports = r;
module.exports.localDateString = localDateString;
