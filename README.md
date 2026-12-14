# MixMax — Live TV, Mpira na Burudani

Flutter (Dart) app + Node.js backend.

```
mixmax/
├── app/       Flutter app (Android + iOS)
└── backend/   Node.js API (Express + SQLite)
```

## What's included

**App screens** (all wired to the backend)
- **Home**: auto-sliding banner carousel with "Tazama Sasa", *Chaneli za Bure* (featured) and *Vituo Vyote* grids, pull to refresh.
- **Channels**: search (debounced, server side), category chips (Zote / Tanzania / Sports / Movies / News), the "Zaidi ya Vituo 100+" banner.
- **Ratiba**: day tabs (Leo, Kesho, Jumatatu…), fixtures grouped by league, live scores that refresh every 60 s, *Tazama Zote* per league. Tap a match to open its channel.
- **Malipo**: 4 plans (Wiki 1 / Mwezi 1 / Miezi 3 / Miezi 6) with a Popular ribbon, M-Pesa / Airtel / Tigo (Mixx) / HaloPesa selection (guessed from the number prefix), name and phone fields, then *Lipa Sasa* → USSD push → a waiting dialog that polls until the payment succeeds or fails.
- **Settings**: Set Player (built-in or external VLC/MX), membership card + *Onyesha Maelezo* (details and payment history), WhatsApp-only customer support, change payment number, Refresh App, Update App (with forced-update support), Kuhusu MixMax, Funga Programu.
- **Player**: HLS playback, LIVE badge, screen lock, live score overlay (from the backend), pause, progress bar (match clock out of 90:00 for live matches, otherwise seekable), fullscreen landscape with auto-hiding controls, −10s / +10s, Quality picker, auto-reconnect and fallback to the next quality, keeps the screen awake, and a *Vituo Vingine* strip for switching channels.
- **Paywall**: paid channels need an active plan. Channels marked `is_free` play without one.

**Backend**
- Device-based login (JWT, no passwords).
- Channels, categories, banners, leagues, fixtures, plans, remote app config.
- Stream URLs are only released to subscribers (`/channels/:id/stream` → 402 otherwise).
- Payments: `mock` for development, `sonicpesa` (default for live) or `azampay` for real mobile money. Callbacks are idempotent, and renewing early adds the new days on top of the old ones.
- Admin REST API (CRUD for all content, live score updates, grant plans, settle payments, stats).

---

## 1. Run the backend

```bash
cd backend
npm install
cp .env.example .env      # for local dev you can leave secrets empty and set NODE_ENV=development, PAYMENT_PROVIDER=mock
npm run dev               # http://localhost:4000 — seeds demo data on first start
```

### Live scores and club badges
The backend syncs real football data from [TheSportsDB](https://www.thesportsdb.com/): live scores every minute, fixtures and results every 30 minutes, with real club badges and league logos (Premier League, Champions League, La Liga, Serie A, Bundesliga, Ligue 1, Europa League). Set `SPORTS_API_KEY` to a paid key for full schedules (the free test key `123` gives live scores but few upcoming fixtures), `SPORTS_DEFAULT_CHANNEL` to the channel new matches should open, and `SPORTS_SYNC=off` to disable it. A match's channel can still be changed per fixture from the admin API.

`npm run seed` re-seeds the content tables. Users and payments are kept.

### Production
```bash
docker build -t mixmax-api backend
docker run -d --name mixmax -p 4000:4000 --env-file backend/.env -v mixmax-data:/app/data mixmax-api
```
Put it behind HTTPS (Nginx/Caddy/Cloudflare). Set `JWT_SECRET`, `ADMIN_API_KEY` and `PAYMENT_CALLBACK_SECRET` to long random values. The server refuses to start in production without the first two. Back up `data/mixmax.db`.

### SonicPesa
1. In `backend/.env` set `PAYMENT_PROVIDER=sonicpesa`, `SONICPESA_API_KEY` and `SONICPESA_API_SECRET` from the SonicPesa merchant dashboard (https://sonicpesa.com).
2. Set webhook URL in the SonicPesa API settings to  
   `{PUBLIC_URL}/api/payments/callback/sonicpesa`  
   (example: `https://api.yourdomain.co.tz/api/payments/callback/sonicpesa`).
3. The app also polls order status while waiting for USSD, so payments still settle on localhost even without a public webhook.
4. Never commit live keys. Keep them in `.env` only.

### AzamPay (optional)
1. Fill in the `AZAMPAY_*` values and set `PAYMENT_PROVIDER=azampay`.
2. In the AzamPay portal, set the callback URL to
   `https://api.yourdomain.co.tz/api/payments/callback/azampay?secret=<PAYMENT_CALLBACK_SECRET>`
3. Test with sandbox numbers, then switch the URLs to live.

With `mock`, every payment succeeds after 4 s, except numbers ending in `000`, which fail.

---

## 2. Run the app

Requires Flutter 3.24+.

```bash
cd app
./setup.sh                     # creates android/ios folders, pub get, launcher icons
flutter run --dart-define=API_URL=http://10.0.2.2:4000/api        # Android emulator
flutter run --dart-define=API_URL=http://192.168.1.20:4000/api    # real phone on same Wi-Fi
```

### Release build (Android)
1. Create a keystore:
   `keytool -genkey -v -keystore ~/mixmax.jks -keyalg RSA -keysize 2048 -validity 10000 -alias mixmax`
2. Create `app/android/key.properties`:
   ```
   storePassword=...
   keyPassword=...
   keyAlias=mixmax
   storeFile=/home/you/mixmax.jks
   ```
3. In `app/android/app/build.gradle.kts`, add above `android {`:
   ```kotlin
   val keystoreProperties = java.util.Properties().apply {
       val f = rootProject.file("key.properties"); if (f.exists()) load(java.io.FileInputStream(f))
   }
   ```
   and inside `android { ... }`:
   ```kotlin
   signingConfigs {
       create("release") {
           keyAlias = keystoreProperties["keyAlias"] as String
           keyPassword = keystoreProperties["keyPassword"] as String
           storeFile = file(keystoreProperties["storeFile"] as String)
           storePassword = keystoreProperties["storePassword"] as String
       }
   }
   buildTypes { release { signingConfig = signingConfigs.getByName("release") } }
   ```
4. Build:
   ```bash
   flutter build apk --release --split-per-abi --dart-define=API_URL=https://api.yourdomain.co.tz/api
   flutter build appbundle --release --dart-define=API_URL=https://api.yourdomain.co.tz/api   # Play Store
   ```
5. Before each release, bump `version:` in `pubspec.yaml`, then set `latestVersion` (and `minVersion` to force an update) through the admin config.

---

## 3. Managing content (Admin API)

Every request needs the header `X-Admin-Key: <ADMIN_API_KEY>`. Field names are the DB column names.

```bash
API=https://api.yourdomain.co.tz/api/admin; H="X-Admin-Key: $ADMIN_API_KEY"

# Add a channel with real streams and a logo
curl -XPOST $API/channels -H "$H" -H 'content-type: application/json' -d '{
  "slug":"my-channel","name":"My Channel","category_id":"tanzania","logo_url":"https://cdn.../logo.png",
  "is_featured":true,"is_free":false,
  "streams":[{"label":"HD","url":"https://.../hd.m3u8"},{"label":"SD","url":"https://.../sd.m3u8"}]}'

# Replace a channel's streams
curl -XPATCH $API/channels/5 -H "$H" -H 'content-type: application/json' -d '{"streams":[{"label":"Auto","url":"https://.../master.m3u8"}]}'

# Fixture (kickoff in UTC; 19:00 EAT = 16:00Z) on channel 20
curl -XPOST $API/fixtures -H "$H" -H 'content-type: application/json' -d '{
  "league_id":"epl","home_team":"Arsenal","home_short":"ARS","away_team":"Chelsea","away_short":"CHE",
  "kickoff_at":"2026-12-20T16:00:00Z","channel_id":20}'

# Live score update (shows in Ratiba and on the player overlay)
curl -XPATCH $API/fixtures/3 -H "$H" -H 'content-type: application/json' -d '{"status":"live","home_score":2,"away_score":1,"minute":"67"}'

# Banners, leagues, plans, categories: same pattern (/banners, /leagues, /plans, /categories)

# App config: support contacts, versions, texts
curl -XPUT $API/config -H "$H" -H 'content-type: application/json' -d '{
  "whatsappNumber":"2557XXXXXXXX","supportPhone":"+2557XXXXXXXX","latestVersion":"1.0.1",
  "minVersion":"1.0.0","updateUrl":"https://play.google.com/store/apps/details?id=com.mixmax.mixmax"}'

# Support tools
curl $API/stats -H "$H"
curl "$API/users?q=0754" -H "$H"
curl -XPOST $API/users/12/grant -H "$H" -H 'content-type: application/json' -d '{"planId":"month1"}'
curl -XPOST $API/payments/MXABC123/settle -H "$H" -H 'content-type: application/json' -d '{"success":true,"note":"confirmed in portal"}'
```

---

## Before you go live

- **Content rights.** The seed data uses public *test* streams and text-only placeholder logos. Only add streams and channel logos you are licensed to redistribute. Google Play removes IPTV apps that carry unlicensed channels (beIN, CNN, Azam, etc.) or use their logos without permission. Mobile-money aggregators and TCRA content-service licensing will also ask about this.
- Replace `example.com` URLs in the config (terms, privacy, update URL). Play Store requires a privacy policy.
- The payment network tiles are styled text, not the official M-Pesa/Airtel/Tigo/HaloPesa logos. Use the official assets your payment aggregator gives you.
- If every stream and the API are HTTPS, turn off cleartext in `android/app/src/main/res/xml/network_security_config.xml`.

## API reference (public)

| Method | Path | Notes |
|---|---|---|
| POST | `/api/auth/device` | `{deviceId}` → `{token,user}` |
| GET/PATCH | `/api/me` | user + active subscription / update name, phone |
| GET | `/api/home` | banners, featured, channels |
| GET | `/api/categories` | |
| GET | `/api/channels?category=&q=&featured=1` | |
| GET | `/api/channels/:id/stream` | auth; 402 if not subscribed |
| GET | `/api/channels/:id/live-match` | live fixture for overlay or `null` |
| GET | `/api/fixtures/days` | day tabs |
| GET | `/api/fixtures?date=YYYY-MM-DD` | grouped by league |
| GET | `/api/leagues/:id/fixtures` | upcoming for one league |
| GET | `/api/plans` | |
| GET | `/api/config` | remote config |
| POST | `/api/payments` | `{planId, network, phone, name}` |
| GET | `/api/payments/:reference` | poll status |
| GET | `/api/payments` | history |
| POST | `/api/payments/callback/:provider?secret=` | provider webhook |
