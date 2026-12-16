/**
 * Seeds demo content matching the app design. Run: npm run seed (wipes content tables, keeps users/payments).
 * Stream URLs below are PUBLIC TEST STREAMS for development only — replace them
 * (via the admin API) with streams you are licensed to distribute.
 */
const db = require('./db');
const config = require('./config');

const TEST_HLS_2 = 'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8';
// One multi-quality (master) playlist per channel; the player offers its HD/SD variants.
const STREAM_URL = TEST_HLS_2;

const categories = [
  ['tanzania', 'Tanzania', 1], ['sports', 'Sports', 2], ['movies', 'Movies', 3], ['news', 'News', 4],
];

// [slug, name, category, featured, free]
const channels = [
  ['itv', 'ITV', 'tanzania', 1, 1], ['tbc1', 'TBC 1', 'tanzania', 1, 1], ['ayo-tv', 'Ayo TV', 'tanzania', 1, 0],
  ['wasafi-tv', 'Wasafi TV', 'tanzania', 1, 0], ['eatv', 'EATV', 'tanzania', 0, 0], ['ten-tv', 'TEN TV', 'tanzania', 0, 0],
  ['global-tv', 'Global TV', 'tanzania', 0, 0], ['wasafi-fm-tv', 'Wasafi FM TV', 'tanzania', 0, 0],
  ['jambo-tv', 'Jambo TV', 'tanzania', 0, 0], ['channel-10', 'Channel 10', 'tanzania', 0, 0],
  ['kilimanjaro-tv', 'Kilimanjaro TV', 'tanzania', 0, 0], ['bongo5-tv', 'Bongo5 TV', 'tanzania', 0, 0],
  ['millard-ayo-tv', 'Millard Ayo TV', 'tanzania', 0, 0], ['kf-tv', 'KF TV', 'tanzania', 0, 0],
  ['tbc2', 'TBC 2', 'tanzania', 0, 0], ['clouds-tv', 'Clouds TV', 'tanzania', 0, 0],
  ['azam-tv', 'Azam TV', 'tanzania', 0, 0], ['star-tv', 'Star TV', 'tanzania', 0, 0],
  ['sports-1', 'Sports 1', 'sports', 0, 0], ['bein-sports', 'BeIN Sports', 'sports', 0, 0],
  ['bbc-news', 'BBC News', 'news', 0, 0], ['cnn', 'CNN', 'news', 0, 0], ['dw', 'DW', 'news', 0, 0],
  ['al-jazeera', 'Al Jazeera', 'news', 0, 0], ['nta', 'NTA', 'news', 0, 0], ['kbc', 'KBC', 'news', 0, 0],
  ['channel-1', 'Channel 1', 'movies', 0, 0], ['times-fm', 'Times FM', 'tanzania', 0, 0],
];

const leagues = [
  ['epl', 'Premier League', 'Uingereza', 1], ['ucl', 'UEFA Champions League', null, 2],
  ['laliga', 'La Liga', 'Hispania', 3], ['seriea', 'Serie A', 'Italia', 4], ['bundesliga', 'Bundesliga', 'Ujerumani', 5],
];

const plans = [
  ['week1', 'Wiki 1', 3000, 7, 1, 1], ['month1', 'Mwezi 1', 5000, 30, 0, 2],
  ['month3', 'Miezi 3', 10000, 90, 0, 3], ['month6', 'Miezi 6', 25000, 180, 0, 4],
];

const appConfig = {
  whatsappNumber: '255700000000',
  supportPhone: '+255700000000',
  supportSms: '+255700000000',
  latestVersion: '1.0.0',
  minVersion: '1.0.0',
  updateUrl: 'https://example.com/mixmax.apk',
  updateNotes: 'Maboresho ya utendaji na marekebisho ya hitilafu.',
  moreChannelsTitle: 'Zaidi ya Vituo 100+',
  moreChannelsSubtitle: 'Burudani zaidi, katika MixMax',
  aboutText: 'MixMax ni huduma ya kutazama televisheni live, mpira na burudani popote ulipo.',
  termsUrl: 'https://example.com/terms',
  privacyUrl: 'https://example.com/privacy',
  companyName: 'MixMax',
};

/** Returns ISO UTC for a Dar es Salaam local time `daysFromToday` days out. */
function eat(daysFromToday, hhmm) {
  const now = new Date(Date.now() + 3 * 3600000);
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + daysFromToday));
  const [h, m] = hhmm.split(':').map(Number);
  return new Date(d.getTime() + (h * 60 + m - 180) * 60000).toISOString();
}

/** Ensures baseline config keys exist without ever deleting or overwriting channels or admin data. */
function ensureDefaults() {
  const tx = db.transaction(() => {
    const insC = db.prepare('INSERT INTO app_config (key, value) VALUES (?, ?) ON CONFLICT(key) DO NOTHING');
    for (const [k, v] of Object.entries(appConfig)) insC.run(k, JSON.stringify(v));
  });
  tx();
}

function seed({ reset = false } = {}) {
  const tx = db.transaction(() => {
    if (reset) {
      for (const t of ['fixtures', 'banners', 'leagues', 'channels', 'categories']) db.exec(`DELETE FROM ${t}`);
    }

    const insCat = db.prepare('INSERT OR IGNORE INTO categories (id, name, sort) VALUES (?, ?, ?)');
    categories.forEach((c) => insCat.run(...c));

    const insCh = db.prepare(`INSERT OR IGNORE INTO channels (slug, name, category_id, is_featured, is_free, stream_url, sort)
                              VALUES (?, ?, ?, ?, ?, ?, ?)`);
    const ids = {};
    channels.forEach(([slug, name, cat, f, free], i) => {
      const info = insCh.run(slug, name, cat, f, free, STREAM_URL, i);
      ids[slug] = info.changes ? info.lastInsertRowid : db.prepare('SELECT id FROM channels WHERE slug = ?').get(slug)?.id;
    });

    if (reset || db.prepare('SELECT COUNT(*) n FROM banners').get().n === 0) {
      const insBanner = db.prepare(`INSERT INTO banners (title, subtitle, image_url, channel_id, sort) VALUES (?, ?, ?, ?, ?)`);
      insBanner.run('MixMax', 'Tazama Televisheni Live\nWakati Wowote, Wapi Wowote', null, ids['itv'], 1);
      insBanner.run('Mpira Live', 'Ligi kubwa duniani\nkwenye simu yako', null, ids['bein-sports'], 2);
      insBanner.run('Habari', 'Habari za dunia\nmuda wote', null, ids['bbc-news'], 3);
      insBanner.run('Burudani', 'Tamthilia na muziki\nbila kikomo', null, ids['wasafi-tv'], 4);
    }

    const insL = db.prepare('INSERT OR IGNORE INTO leagues (id, name, country, sort) VALUES (?, ?, ?, ?)');
    leagues.forEach((l) => insL.run(...l));

    const insF = db.prepare(`INSERT INTO fixtures (league_id, home_team, home_short, away_team, away_short, kickoff_at,
                             channel_id, status, home_score, away_score, minute, source) VALUES (?,?,?,?,?,?,?,?,?,?,?,'demo')`);
    // Demo fixtures are only for running without the live sports feed (SPORTS_SYNC=off).
    if (!config.sports.enabled && (reset || db.prepare('SELECT COUNT(*) n FROM fixtures').get().n === 0)) {
      const bein = ids['bein-sports'];
      const live = new Date(Date.now() - 35 * 60000).toISOString();
      insF.run('epl', 'Arsenal', 'ARS', 'Chelsea', 'CHE', eat(0, '16:30'), bein, 'scheduled', null, null, null);
      insF.run('epl', 'Man City', 'MCI', 'Man United', 'MUN', eat(0, '19:00'), bein, 'scheduled', null, null, null);
      insF.run('ucl', 'Real Madrid', 'RMA', 'Manchester City', 'MCI', live, bein, 'live', 1, 0, "34'");
      insF.run('laliga', 'Barcelona', 'BAR', 'Atletico Madrid', 'ATM', eat(0, '23:00'), ids['sports-1'], 'scheduled', null, null, null);
      insF.run('seriea', 'Inter Milan', 'INT', 'Juventus', 'JUV', eat(1, '19:45'), ids['sports-1'], 'scheduled', null, null, null);
      insF.run('bundesliga', 'Bayern Munich', 'BAY', 'RB Leipzig', 'RBL', eat(1, '21:30'), ids['sports-1'], 'scheduled', null, null, null);
      insF.run('epl', 'Liverpool', 'LIV', 'Tottenham', 'TOT', eat(2, '18:00'), bein, 'scheduled', null, null, null);
      insF.run('ucl', 'Bayern Munich', 'BAY', 'PSG', 'PSG', eat(3, '23:00'), bein, 'scheduled', null, null, null);
      insF.run('laliga', 'Sevilla', 'SEV', 'Valencia', 'VAL', eat(4, '22:00'), ids['sports-1'], 'scheduled', null, null, null);
    }

    const insP = db.prepare(`INSERT INTO plans (id, name, price, duration_days, is_popular, sort) VALUES (?,?,?,?,?,?)
                             ON CONFLICT(id) DO UPDATE SET name=excluded.name, price=excluded.price,
                             duration_days=excluded.duration_days, is_popular=excluded.is_popular, sort=excluded.sort`);
    plans.forEach((p) => insP.run(...p));

    const insC = db.prepare('INSERT INTO app_config (key, value) VALUES (?, ?) ON CONFLICT(key) DO NOTHING');
    for (const [k, v] of Object.entries(appConfig)) insC.run(k, JSON.stringify(v));
  });
  tx();
  console.log('[seed] done');
}

if (require.main === module) seed({ reset: process.argv.includes('--reset') });
module.exports = { seed, ensureDefaults };
