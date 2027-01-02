/**
 * Firebase Cloud Messaging (FCM) HTTP v1 sender using built-in Node crypto + fetch.
 * Zero extra npm packages required.
 *
 * Credentials are loaded from (in order):
 *   1. FIREBASE_SERVICE_ACCOUNT_BASE64 (base64-encoded service account JSON — recommended on Railway)
 *   2. FIREBASE_SERVICE_ACCOUNT_JSON   (raw JSON string)
 *   3. FIREBASE_SERVICE_ACCOUNT_PATH   (path to local JSON file)
 */
const crypto = require('crypto');
const fs = require('fs');
const db = require('../db');

const FCM_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
const DEFAULT_TOKEN_URI = 'https://oauth2.googleapis.com/token';
const CHANNEL_ID = 'mixmax_alerts';
const ALL_USERS_TOPIC = 'all_users';

let cachedCreds = undefined;
let cachedAccessToken = null;
let accessTokenExpiry = 0;

function parseServiceAccount(raw) {
  if (!raw) return null;
  const obj = typeof raw === 'string' ? JSON.parse(raw) : raw;
  if (!obj || !obj.project_id || !obj.client_email || !obj.private_key) return null;
  return {
    project_id: String(obj.project_id).trim(),
    client_email: String(obj.client_email).trim(),
    private_key: String(obj.private_key).replace(/\\n/g, '\n'),
    token_uri: String(obj.token_uri || DEFAULT_TOKEN_URI).trim(),
  };
}

function loadCredentials() {
  if (cachedCreds !== undefined) return cachedCreds;
  try {
    if (process.env.FIREBASE_SERVICE_ACCOUNT_BASE64) {
      const decoded = Buffer.from(process.env.FIREBASE_SERVICE_ACCOUNT_BASE64.trim(), 'base64').toString('utf8');
      cachedCreds = parseServiceAccount(decoded);
      if (cachedCreds) return cachedCreds;
    }
    if (process.env.FIREBASE_SERVICE_ACCOUNT_JSON) {
      cachedCreds = parseServiceAccount(process.env.FIREBASE_SERVICE_ACCOUNT_JSON.trim());
      if (cachedCreds) return cachedCreds;
    }
    if (process.env.FIREBASE_SERVICE_ACCOUNT_PATH && fs.existsSync(process.env.FIREBASE_SERVICE_ACCOUNT_PATH)) {
      cachedCreds = parseServiceAccount(fs.readFileSync(process.env.FIREBASE_SERVICE_ACCOUNT_PATH, 'utf8'));
      if (cachedCreds) return cachedCreds;
    }
  } catch (err) {
    console.error('[fcm] failed to parse Firebase service account credentials:', err.message);
  }
  cachedCreds = null;
  return null;
}

function isConfigured() {
  return !!loadCredentials();
}

function b64url(input) {
  return Buffer.from(input)
    .toString('base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');
}

async function getAccessToken(creds) {
  if (cachedAccessToken && Date.now() < accessTokenExpiry) return cachedAccessToken;
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = b64url(
    JSON.stringify({
      iss: creds.client_email,
      scope: FCM_SCOPE,
      aud: creds.token_uri,
      iat: now,
      exp: now + 3600,
    }),
  );
  const unsigned = `${header}.${claim}`;
  const sign = crypto.createSign('RSA-SHA256');
  sign.update(unsigned);
  sign.end();
  const signature = sign
    .sign(creds.private_key, 'base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');
  const assertion = `${unsigned}.${signature}`;

  const res = await fetch(creds.token_uri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }).toString(),
    signal: AbortSignal.timeout(15000),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok || !body.access_token) {
    throw new Error(`Firebase OAuth failed (${res.status}): ${body.error_description || body.error || 'unknown'}`);
  }
  cachedAccessToken = body.access_token;
  accessTokenExpiry = Date.now() + Math.max(60, (Number(body.expires_in) || 3600) - 300) * 1000;
  return cachedAccessToken;
}

function buildMessage({ target, title, body, data }) {
  const stringData = {};
  for (const [k, v] of Object.entries(data || {})) {
    if (v !== undefined && v !== null) stringData[k] = String(v);
  }
  stringData.title = String(title || '');
  stringData.body = String(body || '');
  return {
    message: {
      ...target,
      notification: { title: String(title || ''), body: String(body || '') },
      data: stringData,
      android: {
        priority: 'HIGH',
        notification: {
          channel_id: CHANNEL_ID,
          sound: 'default',
          default_vibrate_timings: true,
          click_action: 'FLUTTER_NOTIFICATION_CLICK',
        },
      },
    },
  };
}

function isInvalidTokenError(status, errBody) {
  const fcmCode = errBody?.error?.details?.find?.((d) => d.errorCode)?.errorCode;
  const msg = String(errBody?.error?.message || '').toUpperCase();
  if (fcmCode === 'UNREGISTERED' || fcmCode === 'SENDER_ID_MISMATCH') return true;
  if (status === 404 || msg.includes('UNREGISTERED') || msg.includes('NOT A VALID FCM REGISTRATION TOKEN')) return true;
  return false;
}

async function sendOne(creds, accessToken, payload) {
  const res = await fetch(`https://fcm.googleapis.com/v1/projects/${creds.project_id}/messages:send`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${accessToken}`,
    },
    body: JSON.stringify(payload),
    signal: AbortSignal.timeout(15000),
  });
  if (res.ok) return { ok: true };
  const errBody = await res.json().catch(() => ({}));
  return {
    ok: false,
    status: res.status,
    invalidToken: isInvalidTokenError(res.status, errBody),
    error: errBody?.error?.message || `HTTP ${res.status}`,
  };
}

/** Resolves registered FCM tokens for the selected audience. */
function targetTokens(audience, userId) {
  const now = new Date().toISOString();
  let rows = [];
  if (audience === 'user' && userId) {
    rows = db.prepare("SELECT fcm_token FROM users WHERE id = ? AND fcm_token IS NOT NULL AND TRIM(fcm_token) != ''").all(userId);
  } else if (audience === 'subscribed') {
    rows = db
      .prepare(
        `SELECT DISTINCT u.fcm_token FROM users u
         WHERE u.fcm_token IS NOT NULL AND TRIM(u.fcm_token) != ''
           AND EXISTS (SELECT 1 FROM subscriptions s WHERE s.user_id = u.id AND s.expires_at > ?)`,
      )
      .all(now);
  } else if (audience === 'free') {
    rows = db
      .prepare(
        `SELECT DISTINCT u.fcm_token FROM users u
         WHERE u.fcm_token IS NOT NULL AND TRIM(u.fcm_token) != ''
           AND NOT EXISTS (SELECT 1 FROM subscriptions s WHERE s.user_id = u.id AND s.expires_at > ?)`,
      )
      .all(now);
  } else {
    rows = db.prepare("SELECT DISTINCT fcm_token FROM users WHERE fcm_token IS NOT NULL AND TRIM(fcm_token) != ''").all();
  }
  return rows.map((r) => String(r.fcm_token).trim()).filter(Boolean);
}

/**
 * Dispatches an admin notification to Firebase Cloud Messaging.
 * Never throws: returns a summary object so the HTTP response stays clean.
 */
async function sendNotification({ id, title, body, audience = 'all', userId = null, channelId = null }) {
  const creds = loadCredentials();
  if (!creds) {
    console.warn('[fcm] Firebase service account is not configured; notification saved to DB only.');
    return { configured: false, sent: 0, failed: 0, mode: 'none', error: 'Firebase credentials not configured on server' };
  }

  let accessToken;
  try {
    accessToken = await getAccessToken(creds);
  } catch (err) {
    console.error('[fcm] auth error:', err.message);
    return { configured: true, sent: 0, failed: 0, mode: 'error', error: err.message };
  }

  const data = {
    notificationId: id ? String(id) : '',
    channelId: channelId ? String(channelId) : '',
    audience: String(audience),
  };

  const tokens = targetTokens(audience, userId);

  // For huge "all" broadcasts (>500 registered tokens) or when 0 tokens are in DB yet,
  // send directly to the "all_users" topic so every installed app subscribed to it receives it.
  if (audience === 'all' && (tokens.length === 0 || tokens.length > 500)) {
    const r = await sendOne(creds, accessToken, buildMessage({ target: { topic: ALL_USERS_TOPIC }, title, body, data }));
    const sent = r.ok ? Math.max(tokens.length, 1) : 0;
    const failed = r.ok ? 0 : 1;
    if (id) {
      db.prepare('UPDATE notifications SET push_sent = ?, push_failed = ? WHERE id = ?').run(sent, failed, id);
      db.flush('PASSIVE');
    }
    if (!r.ok) console.error('[fcm] topic send failed:', r.error);
    return { configured: true, sent, failed, mode: 'topic', error: r.ok ? undefined : r.error };
  }

  if (tokens.length === 0) {
    return { configured: true, sent: 0, failed: 0, mode: 'tokens' };
  }

  let sent = 0;
  let failed = 0;
  const stale = [];
  const BATCH = 20;
  for (let i = 0; i < tokens.length; i += BATCH) {
    const chunk = tokens.slice(i, i + BATCH);
    const results = await Promise.all(
      chunk.map((token) => sendOne(creds, accessToken, buildMessage({ target: { token }, title, body, data }))),
    );
    results.forEach((r, idx) => {
      if (r.ok) {
        sent++;
      } else {
        failed++;
        if (r.invalidToken) stale.push(chunk[idx]);
        else console.warn('[fcm] token send failed:', r.error);
      }
    });
  }

  if (stale.length) {
    const clearStmt = db.prepare('UPDATE users SET fcm_token = NULL WHERE fcm_token = ?');
    for (const tok of stale) clearStmt.run(tok);
  }
  if (id) {
    db.prepare('UPDATE notifications SET push_sent = ?, push_failed = ? WHERE id = ?').run(sent, failed, id);
    db.flush('PASSIVE');
  }
  return { configured: true, sent, failed, staleRemoved: stale.length, mode: 'tokens' };
}

module.exports = { isConfigured, sendNotification, parseServiceAccount, CHANNEL_ID, ALL_USERS_TOPIC };
