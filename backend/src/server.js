const config = require('./config');
const db = require('./db');
const app = require('./app');

// Seed an empty database on first boot so the app has content immediately.
const empty = db.prepare('SELECT COUNT(*) n FROM plans').get().n === 0;
if (empty) require('./seed').seed();

app.listen(config.port, () => {
  console.log(`MixMax API on :${config.port} (${config.env}, payments=${config.payments.provider})`);
  require('./services/sportsSync').start();
});
