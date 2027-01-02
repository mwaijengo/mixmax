/**
 * AzamPay MNO checkout (M-Pesa, Airtel Money, Tigo Pesa / Mixx, HaloPesa).
 * Flow: get a bearer token -> POST /azampay/mno/checkout -> customer approves the
 * USSD push -> AzamPay POSTs the result to our callback URL.
 *
 * Verify endpoint paths, field names and provider codes against your AzamPay
 * merchant docs before going live; set the callback URL in the AzamPay portal to
 *   {PUBLIC_URL}/api/payments/callback/azampay?secret={PAYMENT_CALLBACK_SECRET}
 */
const config = require('../config');

const PROVIDER_CODES = { mpesa: 'Mpesa', airtel: 'Airtel', tigo: 'Tigo', yas: 'Tigo', halopesa: 'Halopesa' };

let cachedToken = null;
let tokenExpiry = 0;

async function getToken() {
  if (cachedToken && Date.now() < tokenExpiry) return cachedToken;
  const c = config.payments.azampay;
  const res = await fetch(`${c.authUrl}/AppRegistration/GenerateToken`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ appName: c.appName, clientId: c.clientId, clientSecret: c.clientSecret }),
  });
  const body = await res.json().catch(() => ({}));
  const token = body?.data?.accessToken;
  if (!res.ok || !token) throw new Error('AzamPay auth failed: ' + (body?.message || res.status));
  cachedToken = token;
  tokenExpiry = Date.now() + 50 * 60 * 1000; // refresh before the 1h expiry
  return token;
}

module.exports = {
  name: 'azampay',

  async initiate({ reference, amount, phone, network }) {
    const c = config.payments.azampay;
    const token = await getToken();
    const providerCode = PROVIDER_CODES[network];
    if (!providerCode) throw new Error(`Unsupported AzamPay network: ${network}`);
    const res = await fetch(`${c.checkoutUrl}/azampay/mno/checkout`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
        'X-API-Key': c.apiKey,
      },
      body: JSON.stringify({
        accountNumber: phone,
        amount: String(amount),
        currency: 'TZS',
        externalId: reference,
        provider: providerCode,
      }),
    });
    const body = await res.json().catch(() => ({}));
    if (!res.ok || body.success === false) {
      throw new Error(body?.message || `AzamPay checkout failed (${res.status})`);
    }
    return { providerRef: body.transactionId || null, message: body.message || 'Thibitisha malipo kwenye simu yako' };
  },

  parseCallback(req) {
    const b = req.body || {};
    const reference = b.utilityref || b.externalreference || b.externalId;
    if (!reference) return null;
    const status = String(b.transactionstatus || b.status || '').toLowerCase();
    return {
      reference,
      success: status === 'success' || status === 'successful',
      providerRef: b.reference || b.transid || null,
      message: b.message || status,
    };
  },
};
