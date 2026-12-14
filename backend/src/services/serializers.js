function parseStreams(raw) {
  try { return JSON.parse(raw || '[]'); } catch { return []; }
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
    qualities: parseStreams(row.streams).map((s) => s.label),
  };
  if (withStreams) out.streams = parseStreams(row.streams);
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

module.exports = { channel, banner, fixture, plan, payment, parseStreams };
