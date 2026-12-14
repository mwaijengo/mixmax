const fs = require('fs');
const path = require('path');

// Local .env only. On Railway, variables come from the dashboard — there is no .env file.
const envPath = path.join(process.cwd(), '.env');
if (fs.existsSync(envPath)) {
  require('dotenv').config({ path: envPath, quiet: true });
}

const env = process.env.NODE_ENV || 'development';
const isProd = env === 'production';

function secret(name, fallback) {
  const v = process.env[name];
  if (v) return v;
  if (isProd) {
    console.warn(`[config] ${name} is not set — using a temporary default. Set it in Railway Variables.`);
  }
  return fallback;
}

module.exports = {
  env,
  isProd,
  port: parseInt(process.env.PORT || '4000', 10),
  publicUrl: process.env.PUBLIC_URL || 'http://localhost:4000',
  dbPath: process.env.DB_PATH || './data/mixmax.db',
  // Must be set in production for real security; missing values no longer crash the process
  // (that was leaving Railway on x-railway-fallback 404 and freezing the APK splash).
  jwtSecret: secret('JWT_SECRET', isProd ? 'mixmax-prod-jwt-change-me' : 'dev-secret-change-me'),
  adminApiKey: secret(
    'ADMIN_API_KEY',
    process.env.ADMIN_PASSWORD || (isProd ? 'mixmax-admin-change-me' : 'dev-admin-key'),
  ),
  // Password typed in the admin app. Falls back to ADMIN_API_KEY.
  adminPassword:
    process.env.ADMIN_PASSWORD ||
    process.env.ADMIN_API_KEY ||
    (isProd ? 'mixmax-admin-change-me' : 'dev-admin-key'),
  tzOffset: process.env.APP_TZ_OFFSET || '+03:00', // Africa/Dar_es_Salaam, no DST
  sports: {
    // Live scores, fixtures and real club badges from TheSportsDB.
    // "123" is their free test key (live scores work, schedules are very limited);
    // a paid key gives full schedules. Set SPORTS_SYNC=off to disable.
    enabled: (process.env.SPORTS_SYNC || 'on').toLowerCase() !== 'off',
    apiKey: process.env.SPORTS_API_KEY || '123',
    // Slug of the channel new fixtures are linked to (so tapping a match opens a stream). Optional.
    defaultChannelSlug: process.env.SPORTS_DEFAULT_CHANNEL || '',
    liveIntervalSec: parseInt(process.env.SPORTS_LIVE_INTERVAL_SEC || '60', 10),
    scheduleIntervalMin: parseInt(process.env.SPORTS_SCHEDULE_INTERVAL_MIN || '30', 10),
  },
  payments: {
    provider: process.env.PAYMENT_PROVIDER || 'mock', // mock | azampay | sonicpesa
    callbackSecret: process.env.PAYMENT_CALLBACK_SECRET || '',
    sonicpesa: {
      // X-API-KEY (dashboard "API key" / sk_live_…) and X-API-SECRET
      apiKey: process.env.SONICPESA_API_KEY || '',
      apiSecret: process.env.SONICPESA_API_SECRET || '',
    },
    azampay: {
      appName: process.env.AZAMPAY_APP_NAME || '',
      clientId: process.env.AZAMPAY_CLIENT_ID || '',
      clientSecret: process.env.AZAMPAY_CLIENT_SECRET || '',
      apiKey: process.env.AZAMPAY_API_KEY || '',
      authUrl: process.env.AZAMPAY_AUTH_URL || 'https://authenticator-sandbox.azampay.co.tz',
      checkoutUrl: process.env.AZAMPAY_CHECKOUT_URL || 'https://sandbox.azampay.co.tz',
    },
  },
};
