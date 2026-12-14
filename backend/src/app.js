const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const morgan = require('morgan');
const { rateLimit } = require('express-rate-limit');
const config = require('./config');

const app = express();
app.set('trust proxy', 1);
app.use(helmet());
app.use(cors());
// Keep the raw body for SonicPesa webhook HMAC verification.
app.use(express.json({
  limit: '1mb',
  verify: (req, _res, buf) => { req.rawBody = buf.toString('utf8'); },
}));
app.use(express.urlencoded({ extended: false }));
if (config.env !== 'test') app.use(morgan(config.isProd ? 'combined' : 'dev'));
app.use('/api', rateLimit({ windowMs: 60_000, limit: 300, standardHeaders: true, legacyHeaders: false }));

app.get('/', (_req, res) => res.json({ ok: true, service: 'mixmax-api' }));
app.get('/health', (_req, res) => res.json({ ok: true, time: new Date().toISOString() }));
app.use('/api/admin', require('./routes/admin'));
app.use('/api/payments', require('./routes/payments'));
app.use('/api', require('./routes/public'));

app.use((_req, res) => res.status(404).json({ error: 'not found' }));
// eslint-disable-next-line no-unused-vars
app.use((err, _req, res, _next) => {
  console.error(err);
  res.status(err.status || 500).json({ error: config.isProd ? 'server error' : err.message });
});

module.exports = app;
