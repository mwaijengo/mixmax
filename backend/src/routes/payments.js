const express = require('express');
const crypto = require('crypto');
const { rateLimit } = require('express-rate-limit');
const db = require('../db');
const config = require('../config');
const S = require('../services/serializers');
const { requireUser } = require('../middleware/auth');
const { getProvider, enabledNetworks, normalizePhone } = require('../payments');
const appSettings = require('../services/appSettings');
const { grantPlan, grantOffer } = require('../services/subscription');

const r = express.Router();

/** Applies a final provider result exactly once (idempotent). */
const settle = db.transaction(({ reference, success, providerRef, message }) => {
  const p = db.prepare('SELECT * FROM payments WHERE reference = ?').get(reference);
  if (!p || p.status !== 'pending') return p;
  db.prepare(`UPDATE payments SET status = ?, provider_ref = COALESCE(?, provider_ref), message = ?,
              updated_at = datetime('now') WHERE id = ?`)
    .run(success ? 'success' : 'failed', providerRef || null, message || null, p.id);
  if (success) {
    if (p.offer_id) {
      const offer = db.prepare('SELECT * FROM offers WHERE id = ?').get(p.offer_id);
      if (offer) {
        const claim = db
          .prepare('INSERT OR IGNORE INTO offer_claims (offer_id, user_id, payment_id) VALUES (?, ?, ?)')
          .run(offer.id, p.user_id, p.id);
        if (claim.changes > 0) {
          db.prepare('UPDATE offers SET claimed_count = claimed_count + 1 WHERE id = ?').run(offer.id);
        }
        grantOffer(p.user_id, offer, p.id);
      } else {
        grantPlan(p.user_id, p.plan_id, p.id);
      }
    } else {
      grantPlan(p.user_id, p.plan_id, p.id);
    }
  }
  return db.prepare('SELECT * FROM payments WHERE id = ?').get(p.id);
});

const initiateLimiter = rateLimit({ windowMs: 60_000, limit: 5, standardHeaders: true, legacyHeaders: false });

r.post('/', requireUser, initiateLimiter, async (req, res) => {
  const { planId, network, phone, name } = req.body || {};
  const ps = appSettings.get('payments');
  if (!ps.enabled) return res.status(503).json({ error: 'payments_disabled', message: ps.disabledMessage });
  const plan = db.prepare('SELECT * FROM plans WHERE id = ? AND is_active = 1').get(planId);
  if (!plan) return res.status(400).json({ error: 'Chagua kifurushi' });
  if (!enabledNetworks().includes(network)) return res.status(400).json({ error: 'Chagua mtandao wa malipo' });
  const msisdn = normalizePhone(phone);
  if (!msisdn) return res.status(400).json({ error: 'Namba ya simu si sahihi' });
  const payerName = String(name || '').trim().slice(0, 80);
  if (!payerName) return res.status(400).json({ error: 'Andika jina lako' });

  let provider;
  try { provider = getProvider(); } catch (e) {
    console.error('[payments]', e.message);
    return res.status(503).json({ error: 'Malipo hayapatikani kwa sasa. Jaribu tena baadaye.' });
  }
  const reference = 'MX' + Date.now().toString(36).toUpperCase() + crypto.randomBytes(3).toString('hex').toUpperCase();
  const info = db.prepare(`INSERT INTO payments (reference, user_id, plan_id, amount, network, phone, payer_name, provider)
                           VALUES (?, ?, ?, ?, ?, ?, ?, ?)`)
    .run(reference, req.user.id, plan.id, plan.price, network, msisdn, payerName, provider.name);

  // Remember name/phone for next time.
  db.prepare('UPDATE users SET name = ?, phone = COALESCE(phone, ?) WHERE id = ?').run(payerName, msisdn, req.user.id);

  try {
    const result = await provider.initiate(
      { reference, amount: plan.price, phone: msisdn, network, payerName },
      { onResult: (r) => settle(r) },
    );
    db.prepare('UPDATE payments SET provider_ref = ?, message = ? WHERE id = ?')
      .run(result.providerRef || null, result.message || null, info.lastInsertRowid);
  } catch (e) {
    db.prepare(`UPDATE payments SET status = 'failed', message = ?, updated_at = datetime('now') WHERE id = ?`)
      .run(String(e.message).slice(0, 200), info.lastInsertRowid);
    console.error('[payments] initiate failed', reference, e.message);
    return res.status(502).json({ error: 'Imeshindikana kuanzisha malipo. Jaribu tena.' });
  }
  res.status(201).json(S.payment(db.prepare('SELECT * FROM payments WHERE id = ?').get(info.lastInsertRowid)));
});

r.get('/', requireUser, (req, res) => {
  const rows = db.prepare('SELECT * FROM payments WHERE user_id = ? ORDER BY id DESC LIMIT 50').all(req.user.id);
  res.json(rows.map(S.payment));
});

r.get('/:reference', requireUser, async (req, res) => {
  let row = db.prepare('SELECT * FROM payments WHERE reference = ? AND user_id = ?').get(req.params.reference, req.user.id);
  if (!row) return res.status(404).json({ error: 'not found' });

  // Ask the provider for the latest status while we wait for USSD (covers localhost, where webhooks cannot reach us).
  if (row.status === 'pending') {
    try {
      const provider = getProvider(row.provider); // the provider this payment started with
      if (typeof provider.checkStatus === 'function') {
        const result = await provider.checkStatus(row);
        if (result) {
          settle(result);
          row = db.prepare('SELECT * FROM payments WHERE id = ?').get(row.id);
        }
      }
    } catch (e) {
      console.error('[payments] status check failed', row.reference, e.message);
    }
  }

  // Pending payments older than the admin's limit (default 10 minutes) are considered abandoned.
  const expireMs = appSettings.get('payments').expireMinutes * 60_000;
  if (row.status === 'pending' && Date.now() - new Date(row.created_at + 'Z').getTime() > expireMs) {
    settle({ reference: row.reference, success: false, message: 'Muda wa malipo umeisha' });
    row = db.prepare('SELECT * FROM payments WHERE id = ?').get(row.id);
  }
  res.json(S.payment(row));
});

/** Provider webhook. AzamPay uses ?secret=; SonicPesa uses X-SonicPesa-Signature HMAC. */
r.post('/callback/:provider', (req, res) => {
  // Any known provider may call back, so payments started before a provider switch still settle.
  let provider;
  try { provider = getProvider(req.params.provider); } catch { return res.status(404).json({ error: 'unknown provider' }); }

  if (typeof provider.verifyWebhook === 'function') {
    if (!provider.verifyWebhook(req)) return res.status(401).json({ error: 'unauthorized' });
  } else {
    const secret = config.payments.callbackSecret;
    if (secret) {
      const given = Buffer.from(String(req.query.secret || ''));
      const want = Buffer.from(secret);
      if (given.length !== want.length || !crypto.timingSafeEqual(given, want)) {
        return res.status(401).json({ error: 'unauthorized' });
      }
    } else if (config.isProd) {
      return res.status(500).json({ error: 'PAYMENT_CALLBACK_SECRET not set' });
    }
  }

  const result = provider.parseCallback(req);
  if (!result) return res.status(200).json({ ok: true, ignored: true }); // pending events: acknowledge
  const p = settle(result);
  if (!p) return res.status(404).json({ error: 'unknown reference' });
  res.json({ ok: true });
});

module.exports = r;
module.exports.settle = settle;
