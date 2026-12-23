# The Hundred

A private golf league app built around the South African Golf Digest 2026 Top 100 courses. Members map the courses, log the ones they have played, keep a wish list, score Stableford rounds and matchplay inside a league, book tee times together, post to a league photo board, and plan multi-day golf tours with an AI trip brief.

It is a static web app (one `index.html`, no build step) backed by Supabase for auth, data, storage and realtime. It installs on a phone as a home-screen app via `manifest.json`.

## Features

**Course map and list.** All 100 ranked courses on a Leaflet map with filters for province, Top 10, wish list and played. A further ~390 "Other SA" courses sit on the same map, with town-level pins where the exact location is unknown, and members can up or down vote them.

**Leagues.** Create a league or join one with an invite code or `?join=` link. The owner can regenerate the code. Each member logs their own rounds.

**Scoring.** Stableford points drive the leaderboard. Handicap is recorded but does not change rankings. A golfer needs 3 rounds (`MINR`) to be ranked. The leaderboard sorts by average, total points, wins, best round or lowest gross, and has a separate Matchplay board. Rounds are grouped by date and course. The league view updates live through Supabase Realtime, and refreshes when the app comes back to the foreground after a minute away.

**Round witnessing.** A player shares a single-use WhatsApp link (`?w=`) and another signed-in member confirms the round. Witnessed rounds get a badge and can be filtered.

**Bookings.** Members create a tee-time booking at a course and others join it from a shared `?b=` link. New bookings show an unseen dot.

**The 19th Hole.** A league feed of rounds and photos. Photos go to the `board` storage bucket.

**Player cards.** Avatar (with a "Highlands" portrait treatment), nickname, favourites, a one-line bio written by league mates, milestones, head-to-head records, and a shareable "Hundred card" image. A "Beyond the Hundred" section tracks other SA courses played.

**Course corrections.** Members suggest a pin move or name fix. App admins review suggestions, and approved pins go live for everyone. App admins are managed in the profile screen by picking members by name.

**Tour planner.** Pick up to 12 courses on the map. The planner builds a route with travel days, spare days, tee times and a per-player cost estimate from member-reported green fees. The result can be saved as PDF or shared as text, and the "Trip brief (AI)" button calls the `tour-brief` edge function for a written itinerary.

**Coin case.** Players collect the yardage coins sold at Top 100 clubs. Each coin is a row in `coins` with optional photos of both sides in the private `coins` storage bucket, visible to league mates. The case opens from a player's profile, a course page has a button to add its coin, and logging a round at a Top 100 course asks for it. Clubs without a coin can be marked so they do not count as missing. The screens stay hidden until the `coins` table exists.

**Phone alerts.** Each member can switch on push alerts per phone under Profile and settings, Settings and account. League mates then get a notification when someone pins a round on the 19th Hole, logs a match, or joins a round they are in. Tapping it opens the round or the League tab. On iPhone this only works from the Home Screen app (iOS 16.4 or later); in Safari the switch explains that.

**Smaller touches.** Course of the month (the same for everyone, worked out from the calendar month), an add-to-home-screen nudge after the first logged round, and long-form date helpers under date inputs.

## Repository layout

| Path | What it is |
| --- | --- |
| `index.html` | The whole app: CSS (about 28 KB), markup (about 17 KB), course data (`D` for the Top 100, `OTH` for other SA courses, about 44 KB) and application JavaScript (about 160 KB). |
| `config.js` | Supabase project URL and publishable (anon) key, read as `window.HUNDRED_CONFIG`. |
| `manifest.json`, `icon-*.png`, `apple-touch-icon.png` | Install-to-home-screen metadata and icons. |
| `sw.js` | Service worker for phone push alerts (no caching). |
| `supabase/functions/` | Edge functions: `tour-brief` (AI trip brief) and `push-notify` (phone alerts). |
| `supabase/migrations/` | SQL for the schema, row-level security and RPCs. See the note on missing migrations below. |

External libraries load from CDNs with subresource integrity: Leaflet 1.9.4 (unpkg) and supabase-js 2.45.4 (jsDelivr). Map tiles come from the public OpenStreetMap tile server.

## Running it locally

There is nothing to install or build. Serve the folder over HTTP (opening the file directly will break auth redirects):

```sh
python3 -m http.server 8000
# then open http://localhost:8000
```

By default this talks to the live Supabase project in `config.js`, so anything you do locally is real data. To work against a separate project, point `config.js` at it (see below) and do not commit that change. The AI trip brief will not work from `localhost`, because the function only accepts requests from the GitHub Pages address.

## Supabase

### What the app uses

**Auth.** Email and password sign-up and log-in, magic-link sign-in, six-digit email code sign-in (`verifyOtp`), and password reset. In the Supabase dashboard, under Authentication, add the deployed site URL and `http://localhost:8000` to the allowed redirect URLs.

**Tables.** `profiles`, `leagues`, `league_members`, `played`, `wishlist`, `rounds`, `matches`, `bookings`, `booking_players`, `board_photos`, `join_attempts`, `player_bios`, `other_played`, `other_wishlist`, `other_course_votes`, `course_fee_reports`, `course_suggestions`, `round_witness_tokens`, `app_admins`, `tour_brief_usage`.

**RPCs.** `create_league`, `join_league`, `regenerate_invite_code`, `create_booking`, `join_booking`, `update_booking`, `find_members`, `create_witness_link`, `peek_witness_link`, `confirm_witness`, `cast_course_vote`, `course_vote_totals`, `course_fee_summary`, `submit_course_suggestion`, `admin_course_suggestions`, `review_course_suggestion`, `approved_course_pins`, `is_app_admin`, `list_app_admins`, `add_app_admin_by_id`, `remove_app_admin`.

**Storage buckets.** `board` (league photos) and `avatars` (player portraits).

**Realtime.** A `league-<id>` channel listens for changes to `rounds`, `matches`, `bookings`, `board_photos` and `booking_players`, and refreshes the league view. Those tables must be in the `supabase_realtime` publication.

**Edge function.** `tour-brief` takes the planned tour as JSON (players, start town, per-player base cost, and a day-by-day list of travel, golf and spare days) and returns `{ text }`, a brief of at most 150 words that the app trims to 2,500 characters. It checks the caller is signed in, rejects plans over 6,000 characters, allows 5 briefs per member per day (counted in `tour_brief_usage`, on South African dates), and calls the Anthropic API with the `ANTHROPIC_API_KEY` secret. It returns 401 (not signed in), 413 (plan too large), 429 (daily limit reached) or 502 (Anthropic did not answer), and the app shows 404 if the function is not deployed. CORS only allows `https://andreaskatsouris.github.io`, so the AI brief will not work from `localhost` or any other host unless `ORIGIN` in the function is changed.

**Push alerts.** `push-notify` sends the phone alerts. A database trigger (`notify_push`, on insert into `bookings`, `matches` and `booking_players`) posts the new row to it through `pg_net`, with a shared secret read from Vault (`push_webhook_secret`); with no secret set, the trigger does nothing and never blocks an insert. The function works out the message, skips the person who did it, de-duplicates through `push_log` (so an undo and redo does not alert twice), and sends Web Push (VAPID, aes128gcm, no npm packages) to every phone in `push_subscriptions` for the other league members. Dead subscriptions (404/410) are removed. A `GET` returns the VAPID public key, which the app uses to subscribe. Phones register through the `save_push_subscription` and `remove_push_subscription` RPCs; `sw.js` shows the alert and opens the app on tap. Tests: `deno test supabase/functions/push-notify/`.

### What is and is not in the repo

All 17 migrations and both edge functions (`supabase/functions/tour-brief` and `supabase/functions/push-notify`) are in the repo, so the schema, RLS policies, RPCs, storage buckets and realtime publication can be rebuilt from here.

Some things still live only in the Supabase dashboard and are not backed up by this repo. These are the `ANTHROPIC_API_KEY`, `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` and `PUSH_WEBHOOK_SECRET` function secrets, the `push_webhook_secret` Vault secret, the auth settings (redirect URLs, email templates, which sign-in methods are on), and any edits made to the function in the dashboard after it was deployed. The function file was saved from a local copy, so if it was ever edited in the dashboard the deployed version may differ. To check, run `supabase functions download tour-brief` and compare.

### Setting up a new Supabase project

1. Create a project and note its URL and publishable key.
2. Apply the migrations: `supabase link --project-ref <ref>` then `supabase db push`. This creates the tables, RPCs, `board`, `avatars` and `coins` buckets and the realtime publication.
3. Change `ORIGIN` at the top of `supabase/functions/tour-brief/index.ts` to the new site's address.
4. Deploy the edge function and set its secret: `supabase functions deploy tour-brief` and `supabase secrets set ANTHROPIC_API_KEY=...`.
5. For phone alerts: generate VAPID keys (`npx web-push generate-vapid-keys`) and a random secret (`openssl rand -hex 32`), then `supabase secrets set VAPID_PUBLIC_KEY=... VAPID_PRIVATE_KEY=... PUSH_WEBHOOK_SECRET=...`, deploy with `supabase functions deploy push-notify --no-verify-jwt`, and in the SQL editor run `select vault.create_secret('<the same secret>', 'push_webhook_secret');`. Change the function URL in `notify_push()` (migration `20261204090000_push_alerts.sql`) and `APP` in `push-notify/notify.ts` to the new project and site.
6. Add your site URLs to Authentication redirect URLs.
7. Put the URL and key in `config.js`.

The key in `config.js` is the publishable key, which is meant to be public. Data is protected by row-level security, so every new table needs RLS enabled and policies written before it ships.

## Deployment

The live app is hosted on GitHub Pages, served from this repository. Pushing to the branch Pages deploys from (set in the repository settings under Pages) publishes the new version, with no build step. Any other static host (Netlify, Vercel, Cloudflare Pages) also works with no build command and the repository root as the output folder, because the app uses relative paths (`start_url` and `scope` in the manifest are `./`).

After deploying to a new address, add it to the Supabase redirect URLs, or magic links and password resets will fail.

The service worker (`sw.js`) only handles push alerts. It has no fetch handler and caches nothing, so phones still pick up a new version on the next load. Browsers may still cache `config.js` for a while after a change.

## Contributing

The JavaScript is written densely, often several statements to a line, so keep changes in that style or reformat a whole section at once rather than mixing the two. Any database change should ship as a new file in `supabase/migrations/` in the same commit as the code that needs it.
