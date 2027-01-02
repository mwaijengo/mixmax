/**
 * Payment provider registry. Every provider implements:
 *   initiate({ reference, amount, phone, network, payerName }) -> { providerRef?, message? }
 *   parseCallback(req) -> { reference, success, providerRef?, message? } | null
 * Mobile money is asynchronous: initiate() sends a USSD push to the customer's
 * phone, and the provider later calls our callback with the final result.
 */

const providers = {
  mock: require('./mock'),
  azampay: require('./azampay'),
  sonicpesa: require('./sonicpesa'),
};

const PROVIDERS = Object.keys(providers);

/** The provider for new payments: admin setting first, then PAYMENT_PROVIDER. Pass a name to get a specific one. */
function getProvider(name) {
  const key = name || require('../services/appSettings').paymentProviderName();
  const p = providers[key];
  if (!p) throw new Error(`Unknown payment provider: ${key}`);
  return p;
}

/** Network ids users can pay with right now (admin can switch them on/off). */
function enabledNetworks() {
  return require('../services/appSettings').get('payments').networks.filter((n) => n.enabled).map((n) => n.id);
}

/** Normalises Tanzanian numbers to 255XXXXXXXXX. Returns null if invalid. */
function normalizePhone(input) {
  let p = String(input || '').replace(/[^\d]/g, '');
  if (p.startsWith('00255') && p.length === 14) p = p.slice(2);
  else if (p.startsWith('2550') && p.length === 13) p = '255' + p.slice(4);
  else if (p.startsWith('0') && p.length === 10) p = '255' + p.slice(1);
  else if (p.length === 9) p = '255' + p;
  if (!/^255\d{9}$/.test(p)) return null;
  if (/^255[67]\d{8}$/.test(p)) return p;
  // Also accept any 10-digit local number whose prefix is configured on an enabled payment network.
  const local = '0' + p.slice(3);
  const nets = require('../services/appSettings').get('payments').networks || [];
  const matchesConfigured = nets.some(
    (n) => n.enabled !== false && Array.isArray(n.prefixes) && n.prefixes.some((pre) => pre && local.startsWith(String(pre))),
  );
  return matchesConfigured ? p : null;
}

module.exports = { getProvider, PROVIDERS, enabledNetworks, normalizePhone };
