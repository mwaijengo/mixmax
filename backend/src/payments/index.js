/**
 * Payment provider registry. Every provider implements:
 *   initiate({ reference, amount, phone, network, payerName }) -> { providerRef?, message? }
 *   parseCallback(req) -> { reference, success, providerRef?, message? } | null
 * Mobile money is asynchronous: initiate() sends a USSD push to the customer's
 * phone, and the provider later calls our callback with the final result.
 */
const config = require('../config');

const providers = {
  mock: require('./mock'),
  azampay: require('./azampay'),
  sonicpesa: require('./sonicpesa'),
};

function getProvider() {
  const p = providers[config.payments.provider];
  if (!p) throw new Error(`Unknown PAYMENT_PROVIDER: ${config.payments.provider}`);
  return p;
}

const NETWORKS = ['mpesa', 'airtel', 'tigo', 'halopesa'];

/** Normalises Tanzanian numbers to 255XXXXXXXXX. Returns null if invalid. */
function normalizePhone(input) {
  let p = String(input || '').replace(/[^\d]/g, '');
  if (p.startsWith('0') && p.length === 10) p = '255' + p.slice(1);
  else if (p.length === 9) p = '255' + p;
  if (!/^255[67]\d{8}$/.test(p)) return null;
  return p;
}

module.exports = { getProvider, NETWORKS, normalizePhone };
