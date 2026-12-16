function parseStreams(raw) {
  try { return JSON.parse(raw || '[]'); } catch { return []; }
}

/** The single stream link (falls back to the first link of the old multi-link list). */
function streamUrl(row) {
  const u = String(row.stream_url || '').trim();
  if (u) return u;
  return parseStreams(row.streams)[0]?.url || null;
}

/**
 * Everything the player needs for one channel. Only ever sent to users allowed to watch it.
 * drm.keys are ClearKey pairs as hex { kid, key }.
 */
function stream(row) {
  const url = streamUrl(row);
  if (!url) return null;
  const drmType = ['clearkey', 'widevine'].includes(row.drm_type) ? row.drm_type : 'none';
  const keys = String(row.drm_keys || '').split(/\s+/).filter(Boolean).map((p) => {
    const [kid, key] = p.split(':');
    return { kid, key };
  });
  const headers = {};
  const setHeader = (k, v) => {
    const key = String(k || '').trim();
    const val = String(v || '').trim();
    if (!key || !val) return;
    for (const existing of Object.keys(headers)) {
      if (existing.toLowerCase() === key.toLowerCase()) delete headers[existing];
    }
    headers[key] = val;
  };
  for (const line of String(row.extra_headers || '').split('\n')) {
    const i = line.indexOf(':');
    if (i > 0) setHeader(line.slice(0, i), line.slice(i + 1));
  }
  if (row.referer) setHeader('Referer', row.referer);
  if (row.origin) setHeader('Origin', row.origin);
  if (row.user_agent) setHeader('User-Agent', row.user_agent);
  return {
    url,
    format: ['hls', 'dash', 'other'].includes(row.stream_format) ? row.stream_format : 'auto',
    drm: drmType === 'none' ? null : { type: drmType, licenseUrl: row.drm_license_url || null, keys },
    headers,
  };
}

/** Global player settings with this channel's engine choice applied. */
// Player settings sent with a stream. New apps use defaultEngine + channelEngine and pick the order
// themselves; `engine` stays exo/basic for apps from before the web player and auto existed.
function playerFor(row, settings) {
  const channelEngine = ['exo', 'webview', 'basic'].includes(row.player_engine) ? row.player_engine : null;
  const chosen = channelEngine || settings.engine;
  return { ...settings, defaultEngine: settings.engine, channelEngine, engine: chosen === 'basic' ? 'basic' : 'exo' };
}

function channel(row, { withStreams = false } = {}) {
  // text = styled channel name, url = logo_url image, emoji = logo_url holds the emoji character(s)
  let thumbStyle = String(row.thumb_style || '').toLowerCase();
  if (!['text', 'url', 'emoji'].includes(thumbStyle)) {
    thumbStyle = row.logo_url ? 'url' : 'text';
  }
  const out = {
    id: row.id,
    slug: row.slug,
    name: row.name,
    thumbStyle,
    logoUrl: row.logo_url || null,
    category: row.category_id || null,
    isFeatured: !!row.is_featured,
    isFree: !!row.is_free,
    isLive: !!row.is_live,
    hasDrm: ['clearkey', 'widevine'].includes(row.drm_type),
  };
  if (withStreams) out.stream = stream(row);
  return out;
}

function banner(row) {
  return {
    id: row.id,
    title: row.title,
    subtitle: row.subtitle,
    imageUrl: row.image_url,
    ctaLabel: row.cta_label,
    channelId: row.channel_id,
  };
}

function fixture(row) {
  return {
    id: row.id,
    leagueId: row.league_id,
    home: { name: row.home_team, short: row.home_short, logoUrl: row.home_logo },
    away: { name: row.away_team, short: row.away_short, logoUrl: row.away_logo },
    kickoffAt: row.kickoff_at,
    channelId: row.channel_id,
    status: row.status,
    homeScore: row.home_score,
    awayScore: row.away_score,
    minute: row.minute,
  };
}

function plan(row) {
  return {
    id: row.id,
    name: row.name,
    price: row.price,
    currency: 'TZS',
    durationDays: row.duration_days,
    isPopular: !!row.is_popular,
  };
}

function payment(row) {
  return {
    reference: row.reference,
    planId: row.plan_id,
    amount: row.amount,
    network: row.network,
    phone: row.phone,
    status: row.status,
    message: row.message,
    createdAt: row.created_at,
  };
}

function offer(row) {
  const maxClaims = Number(row.max_claims) || 0;
  const claimedCount = Number(row.claimed_count) || 0;
  const remaining = Math.max(0, maxClaims - claimedCount);
  const expired = new Date(row.expires_at).getTime() <= Date.now();
  const status = !row.is_active ? 'paused' : expired ? 'expired' : remaining <= 0 ? 'sold_out' : 'active';
  return {
    id: row.id,
    name: row.name,
    description: row.description || '',
    durationValue: Number(row.duration_value),
    durationUnit: row.duration_unit,
    isFree: !!row.is_free,
    price: Number(row.price) || 0,
    originalPrice: row.original_price != null ? Number(row.original_price) : null,
    maxClaims,
    claimedCount,
    remaining,
    expiresAt: row.expires_at,
    isActive: !!row.is_active,
    status,
    createdAt: row.created_at ? `${String(row.created_at).replace(' ', 'T')}Z` : null,
  };
}

module.exports = { channel, stream, playerFor, banner, fixture, plan, payment, offer, parseStreams };
