const db = require('../db');

function activeSubscription(userId) {
  const row = db.prepare(`
    SELECT s.*, p.name AS plan_name, p.price, p.duration_days
    FROM subscriptions s JOIN plans p ON p.id = s.plan_id
    WHERE s.user_id = ? AND s.expires_at > ?
    ORDER BY s.expires_at DESC LIMIT 1`).get(userId, new Date().toISOString());
  if (!row) return null;
  return {
    planId: row.plan_id,
    planName: (row.plan_id === 'offer' && row.note) ? row.note : row.plan_name,
    price: row.price,
    startsAt: row.starts_at,
    expiresAt: row.expires_at,
    daysLeft: Math.max(0, Math.ceil((new Date(row.expires_at) - Date.now()) / 86400000)),
  };
}

/**
 * Grants a plan to a user. If they already have time left, the new period
 * is stacked on top of the current expiry so renewing early never loses days.
 */
const grantPlan = db.transaction((userId, planId, paymentId) => {
  const plan = db.prepare('SELECT * FROM plans WHERE id = ?').get(planId);
  if (!plan) throw new Error('plan not found');
  const current = db.prepare(
    'SELECT MAX(expires_at) AS exp FROM subscriptions WHERE user_id = ? AND expires_at > ?'
  ).get(userId, new Date().toISOString());
  const start = current && current.exp ? new Date(current.exp) : new Date();
  const end = new Date(start.getTime() + plan.duration_days * 86400000);
  db.prepare(`INSERT INTO subscriptions (user_id, plan_id, payment_id, starts_at, expires_at)
              VALUES (?, ?, ?, ?, ?)`).run(userId, planId, paymentId ?? null, start.toISOString(), end.toISOString());
  return activeSubscription(userId);
});

const UNITS = {
  minutes: { ms: 60000, max: 525600 },
  hours: { ms: 3600000, max: 8760 },
  days: { ms: 86400000, max: 1825 },
  weeks: { ms: 7 * 86400000, max: 260 },
  months: { max: 60 },
};

/** Adds (or with sign -1 subtracts) amount x unit to a date. Months are calendar months (Jan 31 + 1 = Feb 28/29). */
function shift(date, amount, unit, sign = 1) {
  if (unit !== 'months') return new Date(date.getTime() + sign * amount * UNITS[unit].ms);
  const d = new Date(date.getTime());
  const day = d.getUTCDate();
  d.setUTCDate(1);
  d.setUTCMonth(d.getUTCMonth() + sign * amount);
  const last = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
  d.setUTCDate(Math.min(day, last));
  return d;
}

/**
 * Admin grant of any length.
 *  mode "extend"  - added on top of the time the user has left (default)
 *  mode "replace" - current time is ended and the new period starts now
 *  mode "reduce"  - removes that much time from the end (never before now)
 * planId is the name the user sees (default the hidden "Zawadi" gift plan).
 */
const grantTime = db.transaction((userId, { amount, unit, mode = 'extend', planId = 'gift', note = '' } = {}) => {
  const u = UNITS[unit];
  if (!u) throw new Error('unit must be minutes, hours, days, weeks or months');
  const n = Number(amount);
  if (!Number.isInteger(n) || n < 1 || n > u.max) throw new Error(`amount must be a whole number from 1 to ${u.max} ${unit}`);
  if (!['extend', 'replace', 'reduce'].includes(mode)) throw new Error('mode must be extend, replace or reduce');
  if (!db.prepare('SELECT 1 FROM users WHERE id = ?').get(userId)) throw new Error('user not found');
  const plan = db.prepare('SELECT * FROM plans WHERE id = ?').get(planId || 'gift');
  if (!plan) throw new Error('plan not found');
  const cleanNote = String(note || '').trim().slice(0, 200) || null;

  const now = new Date();
  const nowIso = now.toISOString();
  const latest = db.prepare('SELECT MAX(expires_at) AS exp FROM subscriptions WHERE user_id = ? AND expires_at > ?').get(userId, nowIso)?.exp;

  if (mode === 'reduce') {
    if (!latest) throw new Error('this user has no time to remove');
    let end = shift(new Date(latest), n, unit, -1);
    if (end < now) end = now;
    const endIso = end.toISOString();
    db.prepare('UPDATE subscriptions SET starts_at = ? WHERE user_id = ? AND starts_at > ?').run(endIso, userId, endIso);
    db.prepare('UPDATE subscriptions SET expires_at = ? WHERE user_id = ? AND expires_at > ?').run(endIso, userId, endIso);
    return activeSubscription(userId);
  }

  if (mode === 'replace') {
    db.prepare('UPDATE subscriptions SET starts_at = ? WHERE user_id = ? AND starts_at > ?').run(nowIso, userId, nowIso);
    db.prepare('UPDATE subscriptions SET expires_at = ? WHERE user_id = ? AND expires_at > ?').run(nowIso, userId, nowIso);
  }
  const start = mode === 'extend' && latest ? new Date(latest) : now;
  const end = shift(start, n, unit);
  db.prepare(`INSERT INTO subscriptions (user_id, plan_id, payment_id, starts_at, expires_at, source, note)
              VALUES (?, ?, NULL, ?, ?, 'admin', ?)`).run(userId, plan.id, start.toISOString(), end.toISOString(), cleanNote);
  return activeSubscription(userId);
});

/**
 * Grants a promotional offer to a user, stacking its exact duration (hours/days/weeks/months)
 * onto the end of any existing active subscription so users never lose remaining time.
 */
const grantOffer = db.transaction((userId, offer, paymentId = null) => {
  const unit = String(offer.duration_unit || 'days').toLowerCase();
  const amount = Number(offer.duration_value);
  if (!UNITS[unit] || !Number.isInteger(amount) || amount < 1) {
    throw new Error('invalid offer duration');
  }
  const now = new Date();
  const nowIso = now.toISOString();
  const latest = db
    .prepare('SELECT MAX(expires_at) AS exp FROM subscriptions WHERE user_id = ? AND expires_at > ?')
    .get(userId, nowIso)?.exp;
  const start = latest ? new Date(latest) : now;
  const end = shift(start, amount, unit, 1);
  const note = String(offer.name || 'Ofa Maalum').trim().slice(0, 200);
  db.prepare(
    `INSERT INTO subscriptions (user_id, plan_id, payment_id, starts_at, expires_at, source, note)
     VALUES (?, 'offer', ?, ?, ?, 'offer', ?)`,
  ).run(userId, paymentId ?? null, start.toISOString(), end.toISOString(), note);
  return activeSubscription(userId);
});

module.exports = { activeSubscription, grantPlan, grantTime, grantOffer, UNITS };
