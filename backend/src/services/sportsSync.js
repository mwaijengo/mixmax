/**
 * Keeps the fixtures table in sync with real football data (TheSportsDB):
 *  - live scores, minute and status, refreshed every minute
 *  - upcoming / recent fixtures, refreshed every 30 minutes
 *  - real club badges and league logos (served as URLs, the app caches the images)
 *
 * Manually set values are respected: `channel_id` is never overwritten once set,
 * so you can still link a match to a channel from the admin API.
 */
const db = require('../db');
const config = require('../config');

const BASE = `https://www.thesportsdb.com/api/v1/json/${config.sports.apiKey}`;
const SOURCE = 'sportsdb';

// id = internal league id used by the app, ext = TheSportsDB league id.
// Leagues without a known `ext` are looked up by name (`match`) in the provider's league list;
// if the provider does not carry a competition it is simply skipped.
const LEAGUES = [
  { id: 'tpl', match: /^(?!.*(women|youth|u-?\d\d)).*tanzania/i, name: 'NBC Premier League', country: 'Tanzania', sort: 1 },
  { id: 'caf-cl', match: /^(?!.*women)(caf champions league|african champions league)/i, name: 'CAF Champions League', country: 'Afrika', sort: 2 },
  { id: 'caf-cc', match: /^(?!.*women)caf confederation cup/i, name: 'CAF Confederation Cup', country: 'Afrika', sort: 3 },
  { id: 'caf-sc', ext: '5945', name: 'CAF Super Cup', country: 'Afrika', sort: 4 },
  { id: 'afcon', match: /^(?!.*(women|qualif|u-?\d\d))(caf )?(africa|african) cup of nations/i, name: 'Africa Cup of Nations', country: 'Afrika', sort: 5 },
  { id: 'epl', ext: '4328', name: 'Premier League', country: 'Uingereza', sort: 6 },
  { id: 'ucl', ext: '4480', name: 'UEFA Champions League', country: null, sort: 7 },
  { id: 'laliga', ext: '4335', name: 'La Liga', country: 'Hispania', sort: 8 },
  { id: 'seriea', ext: '4332', name: 'Serie A', country: 'Italia', sort: 9 },
  { id: 'bundesliga', ext: '4331', name: 'Bundesliga', country: 'Ujerumani', sort: 10 },
  { id: 'ligue1', ext: '4334', name: 'Ligue 1', country: 'Ufaransa', sort: 11 },
  { id: 'uel', ext: '4481', name: 'UEFA Europa League', country: null, sort: 12 },
];
// Reuse ids resolved on a previous run.
for (const row of db.prepare('SELECT id, ext_id FROM leagues WHERE ext_id IS NOT NULL').all()) {
  const l = LEAGUES.find((x) => x.id === row.id);
  if (l && !l.ext) l.ext = row.ext_id;
}
const byExt = new Map();
const reindex = () => { byExt.clear(); LEAGUES.filter((l) => l.ext).forEach((l) => byExt.set(String(l.ext), l)); };
reindex();

const LIVE = new Set(['1H', '2H', 'HT', 'ET', 'BT', 'P', 'LIVE', 'INT', 'SUSP']);
const FINISHED = new Set(['FT', 'AET', 'PEN', 'AOT', 'AWD', 'WO', 'MATCH FINISHED', 'FINISHED']);
const DROPPED = new Set(['PST', 'CANC', 'ABD', 'POSTPONED', 'CANCELLED', 'CANCELED']);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const log = (...a) => console.log('[sports]', ...a);

async function getJson(path) {
  const res = await fetch(`${BASE}/${path}`, { signal: AbortSignal.timeout(20000), headers: { Accept: 'application/json' } });
  const text = await res.text();
  if (!res.ok) {
    throw Object.assign(new Error(`HTTP ${res.status}`), {
      status: res.status,
      retryAfterMs: (parseInt(res.headers.get('retry-after') || '45', 10) + 3) * 1000,
    });
  }
  try { return JSON.parse(text); } catch { throw new Error(`bad response (${text.slice(0, 60)})`); }
}

function mapStatus(raw) {
  const s = String(raw || '').trim().toUpperCase();
  if (LIVE.has(s)) return 'live';
  if (FINISHED.has(s)) return 'finished';
  if (DROPPED.has(s)) return 'dropped';
  return 'scheduled';
}

function minuteLabel(rawStatus, progress, status) {
  if (status !== 'live') return null;
  if (String(rawStatus).toUpperCase() === 'HT') return 'HT';
  const p = String(progress ?? '').trim();
  if (!p) return null;
  return p.endsWith("'") ? p : `${p}'`;
}

const num = (v) => (v === null || v === undefined || v === '' ? null : Number.isFinite(+v) ? +v : null);

/** Provider timestamps are UTC without a zone suffix. */
function toIso(ev) {
  const ts = ev.strTimestamp || (ev.dateEvent ? `${ev.dateEvent}T${ev.strTime || ev.strEventTime || '00:00:00'}` : null);
  if (!ts) return null;
  const d = new Date(/[zZ]|[+-]\d\d:?\d\d$/.test(ts) ? ts : `${ts}Z`);
  return isNaN(d) ? null : d.toISOString();
}

function normalize(ev) {
  const league = byExt.get(String(ev.idLeague));
  const kickoff = toIso(ev);
  if (!league || !kickoff || !ev.idEvent || !ev.strHomeTeam || !ev.strAwayTeam) return null;
  const status = mapStatus(ev.strStatus);
  return {
    ext: String(ev.idEvent),
    leagueId: league.id,
    home: ev.strHomeTeam,
    away: ev.strAwayTeam,
    homeLogo: ev.strHomeTeamBadge || null,
    awayLogo: ev.strAwayTeamBadge || null,
    kickoff,
    status,
    homeScore: status === 'scheduled' ? null : num(ev.intHomeScore),
    awayScore: status === 'scheduled' ? null : num(ev.intAwayScore),
    minute: minuteLabel(ev.strStatus, ev.strProgress, status),
  };
}

function defaultChannelId() {
  if (!config.sports.defaultChannelSlug) return null;
  return db.prepare('SELECT id FROM channels WHERE slug = ?').get(config.sports.defaultChannelSlug)?.id ?? null;
}

const stmts = {
  find: db.prepare('SELECT id FROM fixtures WHERE ext_id = ?'),
  insert: db.prepare(`INSERT INTO fixtures (ext_id, source, league_id, home_team, home_logo, away_team, away_logo, kickoff_at,
                      channel_id, status, home_score, away_score, minute) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)`),
  update: db.prepare(`UPDATE fixtures SET kickoff_at = ?, status = ?, home_score = ?, away_score = ?, minute = ?,
                      home_logo = COALESCE(?, home_logo), away_logo = COALESCE(?, away_logo)
                      WHERE ext_id = ? AND source = '${SOURCE}'`), // manual edits by an admin are never overwritten
  hidden: db.prepare('SELECT 1 FROM hidden_fixtures WHERE ext_id = ?'),
  remove: db.prepare('DELETE FROM fixtures WHERE ext_id = ?'),
};

/** Picks up leagues known only by name (Tanzania, CAF) the first time their matches appear in a feed. */
function learn(ev) {
  const id = String(ev.idLeague || '');
  if (!id || byExt.has(id)) return;
  const l = LEAGUES.find((x) => !x.ext && x.match && x.match.test(ev.strLeague || ''));
  if (!l) return;
  l.ext = id;
  reindex();
  ensureLeagues();
  log(`found ${l.name} ("${ev.strLeague}", #${id})`);
}

function upsert(ev) {
  learn(ev);
  const f = normalize(ev);
  if (!f) return null;
  if (stmts.hidden.get(f.ext)) return null; // deleted by an admin
  const exists = stmts.find.get(f.ext);
  if (f.status === 'dropped') {
    if (exists) stmts.remove.run(f.ext);
    return null;
  }
  if (exists) {
    stmts.update.run(f.kickoff, f.status, f.homeScore, f.awayScore, f.minute, f.homeLogo, f.awayLogo, f.ext);
  } else {
    stmts.insert.run(f.ext, SOURCE, f.leagueId, f.home, f.homeLogo, f.away, f.awayLogo, f.kickoff,
      defaultChannelId(), f.status, f.homeScore, f.awayScore, f.minute);
  }
  return f;
}

function ensureLeagues() {
  const ins = db.prepare(`INSERT INTO leagues (id, name, country, sort, ext_id) VALUES (?,?,?,?,?)
                          ON CONFLICT(id) DO UPDATE SET sort = excluded.sort, ext_id = COALESCE(excluded.ext_id, leagues.ext_id)`);
  db.transaction(() => LEAGUES.forEach((l) => ins.run(l.id, l.name, l.country, l.sort, l.ext ?? null)))();
}

/** Finds provider ids for leagues we only know by name (Tanzania, CAF). One request, result is stored. */
async function resolveLeagues() {
  const missing = LEAGUES.filter((l) => !l.ext && l.match);
  if (!missing.length) return;
  const data = await getJson('all_leagues.php');
  const all = (data?.leagues || data?.countries || []).filter((x) => x.strSport === 'Soccer');
  for (const l of missing) {
    const hit = all.find((x) => l.match.test(x.strLeague || '') || l.match.test(x.strLeagueAlternate || ''));
    if (hit) {
      l.ext = String(hit.idLeague);
      log(`found ${l.name}: "${hit.strLeague}" (#${l.ext})`);
    } else {
      log(`${l.name}: not in the provider's league list; it is added automatically once its matches appear in the live/fixture feed`);
    }
  }
  reindex();
  ensureLeagues();
}

/* ---------- Live scores (1 request) ---------- */
async function syncLive() {
  const data = await getJson('livescore.php?s=Soccer');
  const rows = Array.isArray(data?.livescore) ? data.livescore : [];
  const seen = new Set();
  db.transaction(() => {
    for (const ev of rows) {
      const f = upsert(ev);
      if (f) seen.add(f.ext);
    }
    // A match we think is live but the feed no longer lists, and that kicked off long ago, has ended.
    const cutoff = new Date(Date.now() - 115 * 60000).toISOString();
    const stale = db.prepare(`SELECT ext_id FROM fixtures WHERE source = ? AND status = 'live' AND kickoff_at < ?`).all(SOURCE, cutoff);
    for (const { ext_id } of stale) {
      if (!seen.has(ext_id)) db.prepare(`UPDATE fixtures SET status = 'finished', minute = NULL WHERE ext_id = ?`).run(ext_id);
    }
  })();
  return seen.size;
}

/* ---------- Schedule, results and league logos (throttled, free key allows ~30 req/min) ---------- */
async function syncSchedule() {
  let count = 0;
  const call = async (path, pick) => {
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        const data = await getJson(path);
        const list = pick(data);
        if (Array.isArray(list)) db.transaction(() => list.forEach((ev) => { if (upsert(ev)) count++; }))();
        await sleep(3200); // free key allows ~30 requests/minute, shared with the live poll
        return data;
      } catch (e) {
        if (e.status === 429 && attempt < 2) { await sleep(e.retryAfterMs); continue; } // rate limited: wait as told, retry
        log(`${path.split('?')[0]} failed: ${e.message}`);
        break;
      }
    }
    await sleep(3200);
    return null;
  };

  // Tanzania / CAF competitions are found by name the first time (waits out rate limits like any other call)
  if (LEAGUES.some((l) => !l.ext && l.match)) {
    for (let attempt = 0; attempt < 3; attempt++) {
      try { await resolveLeagues(); break; } catch (e) {
        if (e.status === 429 && attempt < 2) { await sleep(e.retryAfterMs); continue; }
        log(`league lookup failed: ${e.message}`);
        break;
      }
    }
    await sleep(3200);
  }

  // League logos
  for (const l of LEAGUES.filter((x) => x.ext)) {
    const data = await call(`lookupleague.php?id=${l.ext}`, () => null);
    const badge = data?.leagues?.[0]?.strBadge;
    if (badge) db.prepare('UPDATE leagues SET logo_url = ? WHERE id = ?').run(badge, l.id);
  }
  // Upcoming and recent results per league
  for (const l of LEAGUES.filter((x) => x.ext)) {
    await call(`eventsnextleague.php?id=${l.ext}`, (d) => d?.events);
    await call(`eventspastleague.php?id=${l.ext}`, (d) => d?.events);
  }
  // Everything scheduled over the next days (richer with a paid key)
  for (let i = 0; i < 6; i++) {
    const date = new Date(Date.now() + i * 86400000).toISOString().slice(0, 10);
    await call(`eventsday.php?d=${date}&s=Soccer`, (d) => d?.events);
  }
  // Housekeeping: drop old results
  db.prepare(`DELETE FROM fixtures WHERE source = ? AND status = 'finished' AND kickoff_at < ?`)
    .run(SOURCE, new Date(Date.now() - 14 * 86400000).toISOString());
  return count;
}

function start() {
  if (!config.sports.enabled) return log('disabled (SPORTS_SYNC=off)');
  ensureLeagues();
  // Demo rows are only useful when there is no real data feed.
  db.prepare("DELETE FROM fixtures WHERE source = 'demo'").run();
  log(`sync on (key ${config.sports.apiKey === '123' ? 'free test key: schedules are limited' : 'custom'})`);

  let liveBusy = false;
  let liveBlockedUntil = 0; // set when the provider rate-limits us; every request while blocked extends the block
  const liveTick = async () => {
    if (liveBusy || Date.now() < liveBlockedUntil) return;
    liveBusy = true;
    try {
      const n = await syncLive();
      if (n) log(`live: ${n} matches in our leagues`);
    } catch (e) {
      if (e.status === 429) {
        liveBlockedUntil = Date.now() + (e.retryAfterMs || 60000) + 10000;
        log(`live rate-limited, pausing ${Math.round((liveBlockedUntil - Date.now()) / 1000)}s`);
      } else {
        log('live failed:', e.message);
      }
    } finally { liveBusy = false; }
  };
  let schedBusy = false;
  const schedTick = async () => {
    if (schedBusy) return;
    schedBusy = true;
    try { log(`schedule: ${await syncSchedule()} fixtures upserted`); } catch (e) { log('schedule failed:', e.message); } finally { schedBusy = false; }
  };

  liveTick();
  setTimeout(schedTick, 5000);
  setInterval(liveTick, Math.max(30, config.sports.liveIntervalSec) * 1000);
  setInterval(schedTick, Math.max(10, config.sports.scheduleIntervalMin) * 60000);
}

module.exports = { start, syncLive, syncSchedule, LEAGUES };
