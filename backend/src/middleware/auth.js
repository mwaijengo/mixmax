const jwt = require('jsonwebtoken');
const crypto = require('crypto');
const config = require('../config');
const db = require('../db');

function signUser(user) {
  return jwt.sign({ uid: user.id }, config.jwtSecret, { expiresIn: '365d' });
}

function requireUser(req, res, next) {
  const header = req.headers.authorization || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : null;
  if (!token) return res.status(401).json({ error: 'unauthorized' });
  try {
    const payload = jwt.verify(token, config.jwtSecret);
    const user = db.prepare('SELECT * FROM users WHERE id = ?').get(payload.uid);
    if (!user) return res.status(401).json({ error: 'unauthorized' });
    req.user = user;
    next();
  } catch {
    return res.status(401).json({ error: 'unauthorized' });
  }
}

/** Attaches req.user if a valid token is present, never rejects. */
function optionalUser(req, _res, next) {
  const header = req.headers.authorization || '';
  if (header.startsWith('Bearer ')) {
    try {
      const payload = jwt.verify(header.slice(7), config.jwtSecret);
      req.user = db.prepare('SELECT * FROM users WHERE id = ?').get(payload.uid) || null;
    } catch { /* ignore */ }
  }
  next();
}

function safeEqual(x, y) {
  const a = Buffer.from(String(x));
  const b = Buffer.from(String(y));
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

/** Admin session token issued by POST /api/admin/login. */
function signAdmin() {
  return jwt.sign({ role: 'admin' }, config.jwtSecret, { expiresIn: '12h' });
}

/** Accepts either the admin app's bearer token or the raw X-Admin-Key header (curl / scripts). */
function requireAdmin(req, res, next) {
  const header = req.headers.authorization || '';
  if (header.startsWith('Bearer ')) {
    try {
      if (jwt.verify(header.slice(7), config.jwtSecret).role === 'admin') return next();
    } catch { /* fall through */ }
  }
  const key = req.headers['x-admin-key'];
  if (key && safeEqual(key, config.adminApiKey)) return next();
  return res.status(401).json({ error: 'unauthorized' });
}

module.exports = { signUser, requireUser, optionalUser, requireAdmin, signAdmin, safeEqual };
