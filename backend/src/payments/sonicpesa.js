/**
 * SonicPesa Push USSD (M-Pesa, Airtel, Tigo/Mixx, HaloPesa).
 * Docs: https://docs.sonicpesa.com/ and https://sonicpesa.com/docs/
 *
 * Flow: POST /payment/create_order → customer approves USSD → webhook or we poll
 * /payment/order_status. Webhook URL in the SonicPesa dashboard should be:
 *   {PUBLIC_URL}/api/payments/callback/sonicpesa
 *
 * SonicPesa identifies the payment by their order_id. We store that as
 * provider_ref and map webhook/poll results back to our MixMax reference.
 */
const crypto = require('crypto');
const config = require('../config');
const db = require('../db');

const BASE = 'https://api.sonicpesa.com/api/v1';

function headers() {
  const c = config.payments.sonicpesa;
  return {
    'Content-Type': 'application/json',
    Accept: 'application/json',
    'X-API-KEY': c.apiKey,
    'X-API-SECRET': c.apiSecret,
  };
}

function isSuccess(status) {
  const s = String(status || '').toUpperCase();
  return s === 'SUCCESS' || s === 'SUCCESSFUL' || s === 'COMPLETED';
}

function isFailed(status) {
  const s = String(status || '').toUpperCase();
  return ['CANCELLED', 'USERCANCELLED', 'REJECTED', 'FAILED', 'FAIL'].includes(s);
}

function mapResult(row, data) {
  const status = data.payment_status || data.status;
  if (isSuccess(status)) {
    return {
      reference: row.reference,
      success: true,
      providerRef: data.order_id || row.provider_ref,
      message: 'Malipo yamekamilika',
    };
  }
  if (isFailed(status)) {
    return {
      reference: row.reference,
      success: false,
      providerRef: data.order_id || row.provider_ref,
      message: `Malipo yameshindikana (${status})`,
    };
  }
  return null; // still pending
}

module.exports = {
  name: 'sonicpesa',

  async initiate({ amount, phone, payerName, reference }) {
    const emailLocal = String(reference || phone).toLowerCase().replace(/[^a-z0-9]/g, '');
    const res = await fetch(`${BASE}/payment/create_order`, {
      method: 'POST',
      headers: headers(),
      body: JSON.stringify({
        buyer_email: `${emailLocal || 'customer'}@mixmax.local`,
        buyer_name: payerName || 'MixMax Customer',
        buyer_phone: phone,
        amount: Number(amount),
        currency: 'TZS',
      }),
      signal: AbortSignal.timeout(30000),
    });
    const body = await res.json().catch(() => ({}));
    if (!res.ok || body.status !== 'success' || !body.data?.order_id) {
      throw new Error(body?.message || `SonicPesa checkout failed (${res.status})`);
    }
    return {
      providerRef: body.data.order_id,
      message: body.message || 'Thibitisha malipo kwenye simu yako',
    };
  },

  /** Used when the app polls GET /payments/:reference while waiting for USSD. */
  async checkStatus(row) {
    if (!row?.provider_ref) return null;
    const res = await fetch(`${BASE}/payment/order_status`, {
      method: 'POST',
      headers: headers(),
      body: JSON.stringify({ order_id: row.provider_ref }),
      signal: AbortSignal.timeout(20000),
    });
    const body = await res.json().catch(() => ({}));
    if (!res.ok || body.status !== 'success') return null;
    return mapResult(row, body.data || {});
  },

  /** HMAC of the raw body with the API secret (header X-SonicPesa-Signature). */
  verifyWebhook(req) {
    const secret = config.payments.sonicpesa.apiSecret;
    if (!secret) return !config.isProd;
    const given = String(req.headers['x-sonicpesa-signature'] || '');
    if (!given) return !config.isProd; // allow unsigned in development
    const raw = req.rawBody != null ? String(req.rawBody) : JSON.stringify(req.body || {});
    const want = crypto.createHmac('sha256', secret).update(raw).digest('hex');
    try {
      return crypto.timingSafeEqual(Buffer.from(given), Buffer.from(want));
    } catch {
      return false;
    }
  },

  parseCallback(req) {
    const b = req.body || {};
    const orderId = b.order_id || b.data?.order_id;
    if (!orderId) return null;
    const row = db.prepare('SELECT * FROM payments WHERE provider_ref = ?').get(orderId);
    if (!row) return null;
    const status = b.status || b.payment_status || b.data?.payment_status || b.data?.status;
    const event = String(b.event || '').toLowerCase();
    if (event === 'payment.pending') return null;
    if (isSuccess(status) || event === 'payment.completed' || event === 'payment.success') {
      return {
        reference: row.reference,
        success: true,
        providerRef: b.transid || orderId,
        message: 'Malipo yamekamilika',
      };
    }
    if (isFailed(status) || event === 'payment.failed' || event === 'payment.cancelled') {
      return {
        reference: row.reference,
        success: false,
        providerRef: b.transid || orderId,
        message: b.message || `Malipo yameshindikana (${status || event})`,
      };
    }
    return mapResult(row, { ...b, order_id: orderId, payment_status: status });
  },
};
