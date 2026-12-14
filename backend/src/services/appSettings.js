/**
 * Player and payment settings the app reads from the server, so playback and payment
 * problems can be fixed from the admin app without shipping a new APK.
 * Stored in app_config under the keys "player" and "payments"; anything missing falls back to DEFAULTS.
 */
const db = require('../db');
const config = require('../config');

const DEFAULTS = {
  player: {
    engine: 'exo',             // exo (ExoPlayer: quality switching, DRM) | basic (Flutter's built-in player)
    fallbackEngine: true,      // if the chosen engine fails, try the other one before showing an error
    userAgent: 'MixMax/1.0 (Android)',
    retries: 3,                // reconnect attempts per engine
    retryDelaySeconds: 2,      // grows: 2s, 4s, 6s ...
    startTimeoutSeconds: 25,   // no picture within this time counts as a failure
    liveStream: true,
    minBufferMs: 15000,
    maxBufferMs: 50000,
    bufferForPlaybackMs: 2500,
    bufferForPlaybackAfterRebufferMs: 5000,
    mediumMaxHeight: 540,      // "Wastani" picks the best variant at or below this height
    allowExternal: true,       // users may choose VLC / MX Player in Settings
    errorMessage: 'Kituo hakipatikani kwa sasa. Jaribu tena baadaye.',
    notice: '',                // optional banner shown above the video, e.g. maintenance
  },
  payments: {
    enabled: true,
    disabledMessage: 'Malipo yamesimamishwa kwa muda. Jaribu tena baadaye.',
    provider: '',              // empty = PAYMENT_PROVIDER from the server environment
    networks: [
      { id: 'mpesa', name: 'M-Pesa', enabled: true, prefixes: ['074', '075', '076', '079'] },
      { id: 'airtel', name: 'Airtel Money', enabled: true, prefixes: ['068', '069', '078'] },
      { id: 'tigo', name: 'Mixx by Yas', enabled: true, prefixes: ['065', '067', '071', '077'] },
      { id: 'halopesa', name: 'HaloPesa', enabled: true, prefixes: ['061', '062'] },
    ],
    pollSeconds: 3,
    waitSeconds: 180,          // how long the app waits for the PIN before giving up
    expireMinutes: 10,         // pending payments older than this are marked failed
    waitMessage: 'Tumetuma ombi la Tsh {amount} kwenda {network} ({phone}).\n\nWeka PIN yako kwenye simu kukamilisha malipo.',
    successMessage: 'Hongera! Kifurushi chako kimewashwa.',
    pendingMessage: 'Bado tunasubiri uthibitisho. Kifurushi kitawashwa malipo yakikamilika.',
    secureNote: 'Malipo yako ni salama na ya uhakika',
    notice: '',                // optional note shown on the payment screen
  },
};

const NUM_LIMITS = {
  player: {
    retries: [0, 10], retryDelaySeconds: [0, 30], startTimeoutSeconds: [5, 120], mediumMaxHeight: [144, 2160],
    minBufferMs: [1000, 120000], maxBufferMs: [2000, 300000], bufferForPlaybackMs: [500, 30000], bufferForPlaybackAfterRebufferMs: [500, 60000],
  },
  payments: { pollSeconds: [1, 30], waitSeconds: [30, 900], expireMinutes: [2, 120] },
};

function read(key) {
  const row = db.prepare('SELECT value FROM app_config WHERE key = ?').get(key);
  if (!row) return {};
  try {
    const v = JSON.parse(row.value);
    return v && typeof v === 'object' && !Array.isArray(v) ? v : {};
  } catch {
    return {};
  }
}

/** Stored values over defaults; unknown keys are dropped so typos never reach the app. */
function get(section) {
  const d = DEFAULTS[section];
  const saved = read(section);
  const out = {};
  for (const k of Object.keys(d)) out[k] = saved[k] === undefined || saved[k] === null ? d[k] : saved[k];
  return out;
}

/** Validates and normalises a section before saving. Throws Error with an admin-facing message. */
function clean(section, input) {
  const d = DEFAULTS[section];
  if (!d) throw new Error(`unknown settings section ${section}`);
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new Error(`${section} must be an object`);
  const out = {};
  for (const [k, v] of Object.entries(input)) {
    if (!(k in d)) continue;
    const want = d[k];
    if (typeof want === 'number') {
      const n = Number(v);
      const [lo, hi] = NUM_LIMITS[section]?.[k] || [0, 1e9];
      if (!Number.isFinite(n) || n < lo || n > hi) throw new Error(`${k} must be a number from ${lo} to ${hi}`);
      out[k] = Math.round(n);
    } else if (typeof want === 'boolean') {
      out[k] = v === true || v === 1 || v === 'true';
    } else if (Array.isArray(want)) {
      out[k] = v;
    } else {
      out[k] = v === null || v === undefined ? '' : String(v);
    }
  }
  if (section === 'player') {
    if (out.engine !== undefined && !['exo', 'basic'].includes(out.engine)) throw new Error('engine must be exo or basic');
  }
  if (section === 'payments') {
    if (out.provider !== undefined && out.provider !== '' && !require('../payments').PROVIDERS.includes(out.provider)) {
      throw new Error(`provider must be one of: ${require('../payments').PROVIDERS.join(', ')} (or empty)`);
    }
    if (out.provider === 'mock' && config.isProd) throw new Error('The mock provider is for testing and cannot be used in production');
    if (out.networks !== undefined) {
      if (!Array.isArray(out.networks) || !out.networks.length) throw new Error('networks must be a non-empty list');
      out.networks = out.networks.map((n) => {
        const id = String(n?.id || '').trim().toLowerCase();
        if (!/^[a-z0-9_-]{2,20}$/.test(id)) throw new Error(`network id "${id}" must be 2-20 lowercase letters/numbers`);
        const prefixes = (Array.isArray(n.prefixes) ? n.prefixes : String(n.prefixes || '').split(/[\s,]+/))
          .map((p) => String(p).trim()).filter(Boolean);
        for (const p of prefixes) if (!/^0\d{2}$/.test(p)) throw new Error(`prefix "${p}" for ${id} must look like 074`);
        return { id, name: String(n.name || id).trim().slice(0, 30), enabled: n.enabled !== false, prefixes };
      });
    }
  }
  return out;
}

/** Merges a partial update into the saved section. */
function save(section, input) {
  const merged = { ...read(section), ...clean(section, input) };
  db.prepare('INSERT INTO app_config (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value')
    .run(section, JSON.stringify(merged));
  return get(section);
}

function paymentProviderName() {
  return get('payments').provider || config.payments.provider;
}

module.exports = { DEFAULTS, get, save, clean, paymentProviderName };
