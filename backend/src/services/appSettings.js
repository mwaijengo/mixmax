/**
 * Player and payment settings the app reads from the server, so playback and payment
 * problems can be fixed from the admin app without shipping a new APK.
 * Stored in app_config under the keys "player" and "payments"; anything missing falls back to DEFAULTS.
 */
const db = require('../db');
const config = require('../config');

const ENGINES = ['auto', 'exo', 'webview', 'basic'];
const LINK_ICONS = ['link', 'web', 'whatsapp', 'facebook', 'instagram', 'x', 'youtube', 'tiktok', 'telegram',
  'email', 'phone', 'document', 'privacy', 'help', 'star'];

const DEFAULTS = {
  player: {
    engine: 'auto',            // auto (best for each link type) | exo (ExoPlayer) | webview (Shaka in a WebView) | basic
    fallbackEngine: true,      // if an engine fails, switch straight to the next one before showing an error
    userAgent: 'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.6723.107 Mobile Safari/537.36',
    retries: 3,                // rounds through all engines after every engine failed
    retryDelaySeconds: 2,      // grows: 2s, 4s, 6s ...
    startTimeoutSeconds: 15,   // no picture within this time counts as a failure (then the next engine)
    liveStream: true,
    minBufferMs: 15000,
    maxBufferMs: 30000,
    bufferForPlaybackMs: 1500,
    bufferForPlaybackAfterRebufferMs: 2500,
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

// "Kuhusu MixMax" page: written in the admin, shown in Settings > Kuhusu MixMax.
DEFAULTS.about = {
  tagline: 'Burudani Isiyoisha',
  intro: '',                   // main paragraph at the top
  sections: [],                // [{ title, body }]; body: paragraphs, "- " lines become bullets
  links: [],                   // [{ label, url, icon }]; url: https://, mailto:, tel:
  footer: '',                  // small text at the bottom, e.g. "© 2026 MixMax. Haki zote zimehifadhiwa."
};

// App UI mode: when magazineMode is true, users see the Wallpapers Magazine UI instead of Channels UI.
DEFAULTS.ui = {
  magazineMode: false,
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

function hasRow(key) {
  return !!db.prepare('SELECT 1 FROM app_config WHERE key = ?').get(key);
}

function legacyString(key) {
  const row = db.prepare('SELECT value FROM app_config WHERE key = ?').get(key);
  if (!row) return '';
  try { const v = JSON.parse(row.value); return typeof v === 'string' ? v : ''; } catch { return ''; }
}

/** Until the admin saves the About page, build it from the old aboutText / termsUrl / privacyUrl. */
function legacyAbout() {
  const links = [];
  const terms = legacyString('termsUrl');
  const privacy = legacyString('privacyUrl');
  if (terms) links.push({ label: 'Vigezo na Masharti', url: terms, icon: 'document' });
  if (privacy) links.push({ label: 'Sera ya Faragha', url: privacy, icon: 'privacy' });
  return { intro: legacyString('aboutText'), links };
}

/** Stored values over defaults; unknown keys are dropped so typos never reach the app. */
function get(section) {
  const d = DEFAULTS[section];
  const saved = section === 'about' && !hasRow('about') ? legacyAbout() : read(section);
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
    if (out.engine !== undefined && !ENGINES.includes(out.engine)) throw new Error(`engine must be one of ${ENGINES.join(', ')}`);
  }
  if (section === 'about') {
    if (out.sections !== undefined) {
      if (!Array.isArray(out.sections) || out.sections.length > 30) throw new Error('sections must be a list of up to 30');
      out.sections = out.sections
        .map((x) => ({ title: String(x?.title || '').trim().slice(0, 100), body: String(x?.body || '').trim().slice(0, 6000) }))
        .filter((x) => x.title || x.body);
    }
    if (out.links !== undefined) {
      if (!Array.isArray(out.links) || out.links.length > 30) throw new Error('links must be a list of up to 30');
      out.links = out.links
        .map((x) => ({ label: String(x?.label || '').trim().slice(0, 60), url: String(x?.url || '').trim(), icon: String(x?.icon || 'link') }))
        .filter((x) => x.label || x.url)
        .map((x) => {
          if (!x.label) throw new Error(`link ${x.url} needs a name`);
          if (!/^(https?:\/\/[^\s]+|mailto:[^\s]+@[^\s]+|tel:\+?[0-9 ]{6,20})$/i.test(x.url)) {
            throw new Error(`"${x.label}": link must start with https://, mailto: or tel:`);
          }
          if (!LINK_ICONS.includes(x.icon)) x.icon = 'link';
          return x;
        });
    }
    for (const k of ['tagline', 'footer']) if (out[k] !== undefined) out[k] = out[k].slice(0, 200);
    if (out.intro !== undefined) out.intro = out.intro.slice(0, 6000);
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
        const rawPrefixes = Array.isArray(n.prefixes) ? n.prefixes : String(n.prefixes || '').split(/[\s,;|]+/);
        const seen = new Set();
        const prefixes = [];
        for (const raw of rawPrefixes) {
          let p = String(raw || '').replace(/[^\d]/g, '');
          if (!p) continue;
          if (p.startsWith('00255')) p = '0' + p.slice(5);
          else if (p.startsWith('2550') && p.length >= 6) p = p.slice(3);
          else if (p.startsWith('255') && p.length >= 5) p = '0' + p.slice(3);
          else if (!p.startsWith('0') && (p.length === 2 || p.length === 3)) p = '0' + p;
          if (!/^0\d{2,3}$/.test(p)) throw new Error(`prefix "${raw}" for ${id} must be 3 or 4 digits like 074 or 0742`);
          if (!seen.has(p)) {
            seen.add(p);
            prefixes.push(p);
          }
        }
        return { id, name: String(n.name || id).trim().slice(0, 30), enabled: n.enabled !== false, prefixes };
      });
      if (!out.networks.some((n) => n.enabled)) throw new Error('At least one payment network must stay enabled');
    }
  }
  return out;
}

/** Merges a partial update into the saved section. */
function save(section, input) {
  const merged = { ...read(section), ...clean(section, input) };
  db.prepare('INSERT INTO app_config (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value')
    .run(section, JSON.stringify(merged));
  db.flush('TRUNCATE');
  return get(section);
}

function paymentProviderName() {
  return get('payments').provider || config.payments.provider;
}

module.exports = { DEFAULTS, LINK_ICONS, get, save, clean, paymentProviderName };
