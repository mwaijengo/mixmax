# MixMax Admin

Flutter admin app for MixMax. Password-only login, solid orange accent, full control of the user app.

## What you can manage

- **Dashboard** — users, subscribers, revenue, live matches, 7-day charts, quick actions
- **Users** — search, filter (subscribed / expired / none), grant or revoke plans, edit, delete
- **Matches** — add live or upcoming matches by hand, edit scores/minute, delete (synced matches stay deleted)
- **Channels** — add / edit / hide channels, streams (HLS), free / featured flags, categories
- **Notifications** — send to everyone, subscribers or free users, with optional channel deep-link
- **Payments** — list and manually settle pending payments
- **Banners** — home carousel images
- **Plans** — prices and durations
- **App settings** — WhatsApp number, versions, about / terms / privacy
- **Data** — typed-confirm bulk deletes (matches, banners, channels, unsubscribed users…)

## Run

Backend must be running first (`cd ../backend && npm run dev`).

```bash
flutter pub get
flutter run -d windows
# or Android emulator:
flutter run -d emulator-5554
```

Login asks for the password only. It is `ADMIN_PASSWORD` in `../backend/.env` (falls back to `ADMIN_API_KEY`).

On a real phone on the same Wi-Fi, open the ethernet icon on the login screen and set  
`http://<your-pc-ip>:4000/api`.

## Layout

- **Phone:** bottom bar — Home · Users · Matches · Channels · More
- **Tablet / desktop (≥ 800 px):** side rail with every section
