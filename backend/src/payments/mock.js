/**
 * Development provider: no money moves. The payment is marked successful a few
 * seconds after initiation so the full app flow (USSD wait -> polling ->
 * subscription active) can be tested end to end. Numbers ending in 000 fail.
 * Refuses to run in production.
 */
const config = require('../config');

module.exports = {
  name: 'mock',
  async initiate({ reference, phone }, { onResult }) {
    if (config.isProd) throw new Error('Mock payments are disabled in production');
    const fail = phone.endsWith('000');
    setTimeout(() => {
      onResult({
        reference,
        success: !fail,
        providerRef: 'MOCK-' + reference,
        message: fail ? 'Malipo yameshindikana (mock)' : 'Malipo yamekamilika (mock)',
      });
    }, 4000);
    return { providerRef: 'MOCK-' + reference, message: 'Thibitisha malipo kwenye simu yako' };
  },
  parseCallback() { return null; },
};
