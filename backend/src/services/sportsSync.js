/**
 * Keeps the fixtures table in sync with real-time football data:
 *  1. Primary: ESPN public soccer scoreboard header API (free, no key, real-time live
 *     scores, exact minutes, full daily schedules, real team & league logos).
 *  2. Supplemental: TheSportsDB (adds Tanzania NBC Premier League & CAF when available).
 *
 * Manually set values are respected: `channel_id` is never overwritten once set,
 * and manual fixtures (`source = 'manual'`) are never touched by sync.
 */
const db = require('../db');
const config = require('../config');

const ESPN_HEADER = 'https://site.api.espn.com/apis/v2/scoreboard/header?sport=soccer';
const SPORTSDB_BASE = `https://www.thesportsdb.com/api/v1/json/${config.sports.apiKey}`;
const SOURCE_ESPN = 'espn';
const SOURCE_SPORTSDB = 'sportsdb';

/**
 * Curated league metadata (priority sort order + Swahili country labels + clean names).
 * Any additional league returned by ESPN is also supported automatically with sort >= 50.
 */
const KNOWN_LEAGUES = {
  'tza.1': { id: 'tpl', name: 'NBC Premier League', country: 'Tanzania', sort: 1 },
  'caf.champions': { id: 'caf-cl', name: 'CAF Champions League', country: 'Afrika', sort: 2 },
  'caf.confed': { id: 'caf-cc', name: 'CAF Confederation Cup', country: 'Afrika', sort: 3 },
  'caf.nations': { id: 'afcon', name: 'Africa Cup of Nations', country: 'Afrika', sort: 4 },
  'eng.1': { id: 'epl', name: 'Premier League', country: 'Uingereza', sort: 5 },
  'uefa.champions': { id: 'ucl', name: 'UEFA Champions League', country: 'Ulaya', sort: 6 },
  'uefa.europa': { id: 'uel', name: 'UEFA Europa League', country: 'Ulaya', sort: 7 },
  'uefa.europa.conf': { id: 'uecl', name: 'UEFA Conference League', country: 'Ulaya', sort: 8 },
  'esp.1': { id: 'laliga', name: 'La Liga', country: 'Hispania', sort: 9 },
  'ita.1': { id: 'seriea', name: 'Serie A', country: 'Italia', sort: 10 },
  'ger.1': { id: 'bundesliga', name: 'Bundesliga', country: 'Ujerumani', sort: 11 },
  'fra.1': { id: 'ligue1', name: 'Ligue 1', country: 'Ufaransa', sort: 12 },
  'eng.fa': { id: 'facup', name: 'FA Cup', country: 'Uingereza', sort: 13 },
  'eng.league_cup': { id: 'carabao', name: 'Carabao Cup', country: 'Uingereza', sort: 14 },
  'esp.copa_del_rey': { id: 'copadelrey', name: 'Copa del Rey', country: 'Hispania', sort: 15 },
  'ita.coppa_italia': { id: 'coppaitalia', name: 'Coppa Italia', country: 'Italia', sort: 16 },
  'ger.dfb_pokal': { id: 'dfbpokal', name: 'DFB-Pokal', country: 'Ujerumani', sort: 17 },
  'fra.coupe_de_france': { id: 'coupedefrance', name: 'Coupe de France', country: 'Ufaransa', sort: 18 },
  'fifa.world': { id: 'worldcup', name: 'FIFA World Cup', country: 'Kimataifa', sort: 19 },
  'fifa.intercontinental_cup': { id: 'fifa-ic', name: 'FIFA Intercontinental Cup', country: 'Kimataifa', sort: 20 },
  'fifa.friendly': { id: 'intl-friendly', name: 'Mechi za Kirafiki', country: 'Kimataifa', sort: 21 },
  'ksa.1': { id: 'spl', name: 'Saudi Pro League', country: 'Saudi Arabia', sort: 22 },
  'eng.2': { id: 'championship', name: 'EFL Championship', country: 'Uingereza', sort: 23 },
  'ned.1': { id: 'eredivisie', name: 'Eredivisie', country: 'Uholanzi', sort: 24 },
  'ned.cup': { id: 'knvb', name: 'KNVB Beker', country: 'Uholanzi', sort: 25 },
  'por.1': { id: 'primeira', name: 'Primeira Liga', country: 'Ureno', sort: 26 },
  'por.taca.portugal': { id: 'taca-por', name: 'Taça de Portugal', country: 'Ureno', sort: 27 },
  'tur.1': { id: 'superlig', name: 'Süper Lig', country: 'Uturuki', sort: 28 },
  'usa.1': { id: 'mls', name: 'MLS', country: 'Marekani', sort: 29 },
  'uefa.wchampions': { id: 'uwcl', name: "UEFA Women's Champions League", country: 'Ulaya', sort: 30 },
};

// Supplemental TheSportsDB leagues (specifically for Tanzania NBC Premier League & CAF)
const SPORTSDB_LEAGUES = [
  { id: 'tpl', match: /^(?!.*(women|youth|u-?\d\d)).*tanzania/i, name: 'NBC Premier League', country: 'Tanzania', sort: 1 },
  { id: 'caf-cl', match: /^(?!.*women)(caf champions league|african champions league)/i, name: 'CAF Champions League', country: 'Afrika', sort: 2 },
  { id: 'caf-cc', match: /^(?!.*women)caf confederation cup/i, name: 'CAF Confederation Cup', country: 'Afrika', sort: 3 },
  { id: 'caf-sc', ext: '5945', name: 'CAF Super Cup', country: 'Afrika', sort: 4 },
  { id: 'afcon', match: /^(?!.*(women|qualif|u-?\d\d))(caf )?(africa|african) cup of nations/i, name: 'Africa Cup of Nations', country: 'Afrika', sort: 5 },
];

for (const row of db.prepare('SELECT id, ext_id FROM leagues WHERE ext_id IS NOT NULL').all()) {
  const l = SPORTSDB_LEAGUES.find((x) => x.id === row.id);
  if (l && !l.ext) l.ext = row.ext_id;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const log = (...a) => console.log('[sports]', ...a);
const num = (v) => (v === null || v === undefined || v === '' ? null : Number.isFinite(+v) ? +v : null);

function defaultChannelId() {
  if (!config.sports.defaultChannelSlug) return null;
  return db.prepare('SELECT id FROM channels WHERE slug = ?').get(config.sports.defaultChannelSlug)?.id ?? null;
}

const stmts = {
  upsertLeague: db.prepare(`
    INSERT INTO leagues (id, name, country, logo_url, sort, ext_id)
    VALUES (?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      name = excluded.name,
      country = COALESCE(excluded.country, leagues.country),
      logo_url = COALESCE(excluded.logo_url, leagues.logo_url),
      sort = CASE WHEN excluded.sort < leagues.sort THEN excluded.sort ELSE leagues.sort END,
      ext_id = COALESCE(excluded.ext_id, leagues.ext_id)
  `),
  findFixture: db.prepare('SELECT id, source FROM fixtures WHERE ext_id = ?'),
  insertFixture: db.prepare(`
    INSERT INTO fixtures (ext_id, source, league_id, home_team, home_short, home_logo, away_team, away_short, away_logo,
                          kickoff_at, channel_id, status, home_score, away_score, minute)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `),
  updateFixture: db.prepare(`
    UPDATE fixtures
       SET league_id = ?,
           home_team = ?,
           home_short = COALESCE(?, home_short),
           home_logo = COALESCE(?, home_logo),
           away_team = ?,
           away_short = COALESCE(?, away_short),
           away_logo = COALESCE(?, away_logo),
           kickoff_at = ?,
           status = ?,
           home_score = ?,
           away_score = ?,
           minute = ?
     WHERE ext_id = ? AND source != 'manual'
  `),
  hidden: db.prepare('SELECT 1 FROM hidden_fixtures WHERE ext_id = ?'),
  remove: db.prepare('DELETE FROM fixtures WHERE ext_id = ?'),
};

function ensureKnownLeagues() {
  db.transaction(() => {
    for (const [slug, meta] of Object.entries(KNOWN_LEAGUES)) {
      stmts.upsertLeague.run(meta.id, meta.name, meta.country, null, meta.sort, slug);
    }
    for (const l of SPORTSDB_LEAGUES) {
      stmts.upsertLeague.run(l.id, l.name, l.country, null, l.sort, l.ext ?? null);
    }
  })();
}

function leagueIdFromSlug(slug) {
  if (KNOWN_LEAGUES[slug]) return KNOWN_LEAGUES[slug].id;
  return `espn-${String(slug || 'other').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '')}`;
}

function mapEspnEvent(league, ev) {
  const comps = Array.isArray(ev.competitors) ? ev.competitors : [];
  const home = comps.find((c) => c.homeAway === 'home') || comps[0];
  const away = comps.find((c) => c.homeAway === 'away') || comps[1];
  if (!home || !away || !ev.id || !ev.date) return null;

  const kickoffDate = new Date(ev.date);
  if (isNaN(kickoffDate)) return null;

  const typeName = String(ev.fullStatus?.type?.name || '').toUpperCase();
  if (
    typeName.includes('POSTPONED') ||
    typeName.includes('CANCELED') ||
    typeName.includes('CANCELLED') ||
    typeName.includes('ABANDONED')
  ) {
    return { ext: `espn:${ev.id}`, dropped: true };
  }

  const state = String(ev.status || ev.fullStatus?.type?.state || 'pre').toLowerCase();
  const status = state === 'in' ? 'live' : state === 'post' ? 'finished' : 'scheduled';

  let minute = null;
  if (status === 'live') {
    if (typeName.includes('HALFTIME') || String(ev.summary || '').toUpperCase() === 'HT') {
      minute = 'HT';
    } else {
      const rawClock = String(ev.fullStatus?.type?.shortDetail || ev.clock || ev.summary || '').trim();
      minute = rawClock && rawClock.length <= 12 ? rawClock : 'LIVE';
    }
  } else if (status === 'finished') {
    const shortDetail = String(ev.fullStatus?.type?.shortDetail || '').trim().toUpperCase();
    if (shortDetail === 'AET' || shortDetail === 'PEN' || shortDetail === 'FT-P') {
      minute = shortDetail;
    }
  }

  const slug = String(league.slug || '').trim().toLowerCase();
  const meta = KNOWN_LEAGUES[slug];
  const leagueId = leagueIdFromSlug(slug);
  const leagueName = meta?.name || String(league.name || league.shortName || slug || 'Football').trim();
  const leagueCountry = meta?.country ?? null;
  const leagueSort = meta?.sort ?? 50;
  const leagueLogo = league.id ? `https://a.espncdn.com/i/leaguelogos/soccer/500/${league.id}.png` : null;

  return {
    ext: `espn:${ev.id}`,
    dropped: false,
    league: { id: leagueId, slug, name: leagueName, country: leagueCountry, logo: leagueLogo, sort: leagueSort },
    home: String(home.displayName || home.name || '').trim(),
    homeShort: home.abbreviation ? String(home.abbreviation).trim().slice(0, 6) : null,
    homeLogo: home.logo || null,
    away: String(away.displayName || away.name || '').trim(),
    awayShort: away.abbreviation ? String(away.abbreviation).trim().slice(0, 6) : null,
    awayLogo: away.logo || null,
    kickoff: kickoffDate.toISOString(),
    status,
    homeScore: status === 'scheduled' ? null : num(home.score),
    awayScore: status === 'scheduled' ? null : num(away.score),
    minute,
  };
}

function upsertNormalized(f, source) {
  if (!f || stmts.hidden.get(f.ext)) return false;
  const existing = stmts.findFixture.get(f.ext);
  if (f.dropped) {
    if (existing && existing.source !== 'manual') stmts.remove.run(f.ext);
    return false;
  }
  if (f.league) {
    stmts.upsertLeague.run(
      f.league.id,
      f.league.name,
      f.league.country,
      f.league.logo,
      f.league.sort,
      f.league.slug || null,
    );
  }
  if (existing) {
    if (existing.source === 'manual') return false;
    stmts.updateFixture.run(
      f.league.id,
      f.home,
      f.homeShort,
      f.homeLogo,
      f.away,
      f.awayShort,
      f.awayLogo,
      f.kickoff,
      f.status,
      f.homeScore,
      f.awayScore,
      f.minute,
      f.ext,
    );
  } else {
    stmts.insertFixture.run(
      f.ext,
      source,
      f.league.id,
      f.home,
      f.homeShort,
      f.homeLogo,
      f.away,
      f.awayShort,
      f.awayLogo,
      f.kickoff,
      defaultChannelId(),
      f.status,
      f.homeScore,
      f.awayScore,
      f.minute,
    );
  }
  return true;
}

function ymdCompact(offsetDays) {
  const sign = config.tzOffset.startsWith('-') ? -1 : 1;
  const [h, m] = config.tzOffset.slice(1).split(':').map(Number);
  const shifted = new Date(Date.now() + sign * (h * 60 + m) * 60000 + offsetDays * 86400000);
  return shifted.toISOString().slice(0, 10).replace(/-/g, '');
}

async function fetchEspnDay(compactYmd) {
  const res = await fetch(`${ESPN_HEADER}&dates=${compactYmd}`, {
    signal: AbortSignal.timeout(15000),
    headers: { Accept: 'application/json', 'User-Agent': 'MixMax/1.0' },
  });
  if (!res.ok) throw new Error(`ESPN HTTP ${res.status}`);
  const data = await res.json();
  const leagues = data?.sports?.[0]?.leagues;
  return Array.isArray(leagues) ? leagues : [];
}

async function syncEspnDays(offsets) {
  let upserted = 0;
  let liveCount = 0;
  const seenLive = new Set();

  for (const offset of offsets) {
    const compact = ymdCompact(offset);
    try {
      const leagues = await fetchEspnDay(compact);
      db.transaction(() => {
        for (const league of leagues) {
          const events = Array.isArray(league.events) ? league.events : [];
          for (const ev of events) {
            const norm = mapEspnEvent(league, ev);
            if (!norm) continue;
            if (upsertNormalized(norm, SOURCE_ESPN)) {
              upserted++;
              if (norm.status === 'live') {
                liveCount++;
                seenLive.add(norm.ext);
              }
            }
          }
        }
      })();
    } catch (e) {
      log(`espn ${compact} failed: ${e.message}`);
    }
  }

  return { upserted, liveCount, seenLive };
}

/* ---------- Live sync (fast: yesterday + today + tomorrow to cover UTC/EAT boundary) ---------- */
async function syncLive() {
  const { upserted, liveCount, seenLive } = await syncEspnDays([-1, 0, 1]);

  // Mark stale ESPN live fixtures that kicked off > 150 min ago and are no longer live.
  const cutoff = new Date(Date.now() - 150 * 60000).toISOString();
  db.transaction(() => {
    const stale = db
      .prepare(`SELECT ext_id FROM fixtures WHERE source = ? AND status = 'live' AND kickoff_at < ?`)
      .all(SOURCE_ESPN, cutoff);
    for (const { ext_id } of stale) {
      if (!seenLive.has(ext_id)) {
        db.prepare(`UPDATE fixtures SET status = 'finished', minute = NULL WHERE ext_id = ?`).run(ext_id);
      }
    }
  })();

  return { upserted, liveCount };
}

/* ---------- Full multi-day schedule sync (yesterday + today + next 7 days) ---------- */
async function syncSchedule() {
  const { upserted, liveCount } = await syncEspnDays([-1, 0, 1, 2, 3, 4, 5, 6, 7]);

  // Best-effort supplemental sync for Tanzania NBC Premier League from TheSportsDB
  let sdbCount = 0;
  try {
    sdbCount = await syncSportsDbSupplemental();
  } catch (e) {
    log(`sportsdb supplemental skipped: ${e.message}`);
  }

  // Housekeeping: drop old finished matches (> 7 days old) and stale old sportsdb demo rows
  const oldCutoff = new Date(Date.now() - 7 * 86400000).toISOString();
  db.prepare(`DELETE FROM fixtures WHERE source IN (?, ?) AND status = 'finished' AND kickoff_at < ?`)
    .run(SOURCE_ESPN, SOURCE_SPORTSDB, oldCutoff);

  return upserted + sdbCount + (liveCount ? 0 : 0);
}

async function syncSportsDbSupplemental() {
  const LIVE = new Set(['1H', '2H', 'HT', 'ET', 'BT', 'P', 'LIVE', 'INT', 'SUSP']);
  const FINISHED = new Set(['FT', 'AET', 'PEN', 'AOT', 'AWD', 'WO', 'MATCH FINISHED', 'FINISHED']);
  let count = 0;

  // Only look up Tanzania Premier League if not yet resolved
  const tpl = SPORTSDB_LEAGUES.find((l) => l.id === 'tpl');
  if (tpl && !tpl.ext) {
    const res = await fetch(`${SPORTSDB_BASE}/all_leagues.php`, { signal: AbortSignal.timeout(12000) });
    if (res.ok) {
      const data = await res.json();
      const all = (data?.leagues || data?.countries || []).filter((x) => x.strSport === 'Soccer');
      for (const l of SPORTSDB_LEAGUES.filter((x) => !x.ext && x.match)) {
        const hit = all.find((x) => l.match.test(x.strLeague || '') || l.match.test(x.strLeagueAlternate || ''));
        if (hit) {
          l.ext = String(hit.idLeague);
          stmts.upsertLeague.run(l.id, l.name, l.country, null, l.sort, l.ext);
        }
      }
    }
    await sleep(2000);
  }

  for (const l of SPORTSDB_LEAGUES.filter((x) => x.ext)) {
    const res = await fetch(`${SPORTSDB_BASE}/eventsnextleague.php?id=${l.ext}`, { signal: AbortSignal.timeout(12000) });
    if (!res.ok) continue;
    const data = await res.json();
    const list = Array.isArray(data?.events) ? data.events : [];
    db.transaction(() => {
      for (const ev of list) {
        const ts = ev.strTimestamp || (ev.dateEvent ? `${ev.dateEvent}T${ev.strTime || '00:00:00'}` : null);
        if (!ts || !ev.idEvent || !ev.strHomeTeam || !ev.strAwayTeam) continue;
        const d = new Date(/[zZ]|[+-]\d\d:?\d\d$/.test(ts) ? ts : `${ts}Z`);
        if (isNaN(d)) continue;
        const rawSt = String(ev.strStatus || '').trim().toUpperCase();
        const status = LIVE.has(rawSt) ? 'live' : FINISHED.has(rawSt) ? 'finished' : 'scheduled';
        const ok = upsertNormalized(
          {
            ext: `sdb:${ev.idEvent}`,
            dropped: false,
            league: { id: l.id, slug: l.ext, name: l.name, country: l.country, logo: null, sort: l.sort },
            home: ev.strHomeTeam,
            homeShort: null,
            homeLogo: ev.strHomeTeamBadge || null,
            away: ev.strAwayTeam,
            awayShort: null,
            awayLogo: ev.strAwayTeamBadge || null,
            kickoff: d.toISOString(),
            status,
            homeScore: status === 'scheduled' ? null : num(ev.intHomeScore),
            awayScore: status === 'scheduled' ? null : num(ev.intAwayScore),
            minute: status === 'live' ? (rawSt === 'HT' ? 'HT' : ev.strProgress ? `${ev.strProgress}'` : 'LIVE') : null,
          },
          SOURCE_SPORTSDB,
        );
        if (ok) count++;
      }
    })();
    await sleep(2000);
  }
  return count;
}

function start() {
  if (!config.sports.enabled) return log('disabled (SPORTS_SYNC=off)');
  ensureKnownLeagues();
  db.prepare("DELETE FROM fixtures WHERE source = 'demo'").run();
  log('sync on (ESPN live scoreboard + TheSportsDB supplemental)');

  let liveBusy = false;
  const liveTick = async () => {
    if (liveBusy) return;
    liveBusy = true;
    try {
      const { upserted, liveCount } = await syncLive();
      log(`live tick: ${upserted} synced, ${liveCount} live now`);
    } catch (e) {
      log('live failed:', e.message);
    } finally {
      liveBusy = false;
    }
  };

  let schedBusy = false;
  const schedTick = async () => {
    if (schedBusy) return;
    schedBusy = true;
    try {
      const n = await syncSchedule();
      log(`schedule tick: ${n} fixtures synced across 9 days`);
    } catch (e) {
      log('schedule failed:', e.message);
    } finally {
      schedBusy = false;
    }
  };

  liveTick();
  setTimeout(schedTick, 2500);
  const liveEverySec = Math.max(20, Math.min(config.sports.liveIntervalSec || 30, 45));
  setInterval(liveTick, liveEverySec * 1000);
  setInterval(schedTick, Math.max(10, config.sports.scheduleIntervalMin || 20) * 60000);
}

module.exports = { start, syncLive, syncSchedule, KNOWN_LEAGUES };
