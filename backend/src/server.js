process.on('uncaughtException', (err) => {
  console.error('[uncaughtException]', err && err.stack ? err.stack : err);
  process.exit(1);
});
process.on('unhandledRejection', (err) => {
  console.error('[unhandledRejection]', err && err.stack ? err.stack : err);
});

try {
  const config = require('./config');
  const db = require('./db');
  const app = require('./app');

  // Seed an empty database on first boot so the app has content immediately.
  const empty = db.prepare('SELECT COUNT(*) n FROM plans').get().n === 0;
  if (empty) require('./seed').seed();

  const server = app.listen(config.port, '0.0.0.0', () => {
    console.log(`MixMax API on :${config.port} (${config.env}, payments=${config.payments.provider})`);
    try {
      require('./services/sportsSync').start();
    } catch (err) {
      console.error('[sports] failed to start (API still up):', err && err.stack ? err.stack : err);
    }
  });
  server.on('error', (err) => {
    console.error('[listen] failed:', err && err.stack ? err.stack : err);
    process.exit(1);
  });
} catch (err) {
  // Surface the real boot error in Railway logs (missing env, DB path, etc.)
  console.error('[boot] failed:', err && err.stack ? err.stack : err);
  process.exit(1);
}
