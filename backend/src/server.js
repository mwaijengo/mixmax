/* eslint-disable no-console */
console.log('[boot] node', process.version, 'cwd=', process.cwd(), 'PORT=', process.env.PORT, 'DB_PATH=', process.env.DB_PATH);

process.on('uncaughtException', (err) => {
  console.error('[uncaughtException]', err && err.stack ? err.stack : err);
  process.exit(1);
});
process.on('unhandledRejection', (err) => {
  console.error('[unhandledRejection]', err && err.stack ? err.stack : err);
});

function load(label, path) {
  try {
    const mod = require(path);
    console.log('[boot] loaded', label);
    return mod;
  } catch (err) {
    console.error('[boot] FAILED loading', label, '-', err && err.stack ? err.stack : err);
    process.exit(1);
  }
}

const config = load('config', './config');
const db = load('db', './db');
const app = load('app', './app');

try {
  // Never auto-delete or overwrite admin-created channels on startup.
  // Only ensure baseline default app_config entries exist on a brand-new database.
  load('seed', './seed').ensureDefaults();
} catch (err) {
  console.error('[boot] defaults check failed:', err && err.stack ? err.stack : err);
  process.exit(1);
}

const port = Number(config.port) || Number(process.env.PORT) || 4000;
const server = app.listen(port, '0.0.0.0', () => {
  console.log(`MixMax API on :${port} (${config.env}, payments=${config.payments.provider}, db=${db.dbPath})`);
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

let shuttingDown = false;
function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  console.log(`[shutdown] received ${signal}, flushing SQLite WAL...`);
  server.close(() => {
    try {
      db.flush('TRUNCATE');
      db.close();
      console.log('[shutdown] SQLite closed cleanly');
    } catch (err) {
      console.error('[shutdown] DB close error:', err.message);
    }
    process.exit(0);
  });
  setTimeout(() => {
    try {
      db.flush('TRUNCATE');
      db.close();
    } catch { /* ignore */ }
    process.exit(0);
  }, 4000).unref();
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
