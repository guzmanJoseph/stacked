# Stacked community staging and rollback

This is an unverified database and device integration. Keep it off production. The local checkout is feature/stacked-social, origin guzmanJoseph/stacked. The client is React 18, CRA, Chart.js, Supabase JS and Capacitor 8 with SwiftPM. Existing email/password, recovery, personal sessions, explicit session posts, private media, payout hook and bundle ID stacked.io remain in place. See PROGRESS.md for test status.

## 1. Prepare a disposable staging database

1. Use an isolated Supabase project with the original schema, grants, authentication triggers, storage policies and extensions. Use synthetic users and fixtures only. Disable outbound emails, production webhooks and push. No baseline definition of profiles, groups, group_members, poker_sessions or settlement tables is checked in. An empty project cannot run this chain.
2. Compare the migration history with supabase/migrations. Apply only missing December 15 migrations in numeric order after the checks in docs/social.md. The existing four are social, avatars, rich posts and rankings opt-in. Never replay already recorded migrations. Keep old users' false or missing preferences unchanged. Create a confirmed legacy test user B before the new chain and set rankings off. Create distinct C. Both need empty session histories.
3. Use a staging admin connection in STAGING_DB_URL. Check the project reference independently of any locally linked Supabase project. Snapshot staging, including auth and storage metadata. Capture schema, grants and policies before changing anything. Run the read-only preflight. Inspect its output for permissive legacy policies, recursive membership policies, exposed SECURITY DEFINER helpers, views bypassing RLS, storage paths and existing signup triggers. Verify UUID group keys, text roles supporting owner/admin/member, no duplicate memberships, an owner row for each group, date columns storing Eastern calendar dates, writable numeric P&L and compatibility with existing constraints. Check column collisions. Stop on discrepancies and adapt the migrations against the real schema. Never auto-delete duplicate records.
4. Apply the five files below only to the verified isolated staging project. The SQL loop is for a fresh rehearsal database without migration history tracking. For a managed release use the project's migration tooling and reconcile history first. Each file commits separately. Keep clients offline until the chain succeeds.

```sh
psql "$STAGING_DB_URL" -X -v ON_ERROR_STOP=1 -f supabase/tests/preflight.sql
```

```sh
for migration in supabase/migrations/20261217*.sql; do
  psql "$STAGING_DB_URL" -X -v ON_ERROR_STOP=1 -f "$migration" || exit 1
done
```

| File | Changes |
| --- | --- |
| 20261217000100_community.sql | New signup enrollment, privacy, pair uniqueness, shared date ranges, eligible aggregates and legacy ranking wrapper |
| 20261217000200_connections.sql | Guarded social identities, feed reads, verified contact matching, friendship transitions, reports, comparisons, badges |
| 20261217000300_clubs.sql | Membership boundary, invite links, group settings, member roles, chat, events and transactional RSVP capacity |
| 20261217000400_activity.sql | Session validation, private location and mode, inbox categories, award triggers, snapshots, reminders and month close |
| 20261217000500_inbox.sql | Scoped inbox, monthly report, private device registration and sandbox delivery claims |

5. Create confirmed synthetic user A through the new signup screen after migration. Use synthetic verified emails only. The SQL suite expects three fresh accounts and no earlier notifications, awards, sessions or friend relationships. Run in isolation. Run the older social suite with a different set of synthetic users and session IDs as documented in that file. Both use rollback.

```sh
psql "$STAGING_DB_URL" -X -v ON_ERROR_STOP=1 -v a="$A" -v b="$B" -v c="$C" -f supabase/tests/community.sql
psql "$STAGING_DB_URL" -X -v ON_ERROR_STOP=1 -v a="$D" -v b="$E" -v c="$F" -v a_session="$D_SESSION" -v b_session="$E_SESSION" -f supabase/tests/social_security.sql
```

6. Test simultaneous crossed friend requests, block versus send, two final-seat RSVPs, link revocation during acceptance and two concurrent joins from independent authenticated sessions. Check direct table reads and writes with anon and authenticated roles. Confirm legacy app versions cannot insert group roles or read raw sessions. Existing clients that depend on group table writes must be upgraded in coordination. Inspect all database functions and account-deletion cascades with the real schema. Confirm moderation staff have restricted access to stacked_flags and stacked_social_reports, and staff the support channel before enabling chat. Disable RPC body logging and redact invite paths in analytics and hosting logs.
7. On staging as the migration owner, run SELECT public.stacked_activity_job() with synthetic data. Once verified, schedule that call every 15 minutes with a privileged scheduler. For a project already using pg_cron, the statement is below. The first day of the month is evaluated in America/New_York. Eligible months have at least two participating players with sessions. Tied leaders share first place. First recorded winners are retained. Reminders are for Going responses within one hour. Review late edits and award corrections before enabling automated month close.

```sql
select cron.schedule('stacked-activity','*/15 * * * *','select public.stacked_activity_job()');
```

## 2. Privacy and security decisions

- A new signup with the displayed ranking_notice v1 seeds the leaderboard flags on auth insertion. Older clients without that disclosure remain excluded by default. There is no backfill. Legacy false has no provenance. Suggested existing-user notice follows.

> Rankings now include profit, win rate, hours, hourly earnings and session counts. We kept your prior visibility choice. You can change it under Settings → Privacy. Hiding your rankings also hides group standings. Posting a session and sharing your full performance with friends have separate controls.

- All logged sessions through today contribute to general rankings. A one-session aggregate can reveal that result. Groups use only sessions assigned to that group. Monday starts the Eastern calendar week. Missing duration in any included session makes hourly earnings unavailable. Board rows are limited to 100 plus the viewer. Movement compares a viewer's first sample yesterday for the identical scope, metric and calendar period. No arrow appears without a sample or with an unchanged position.
- New posts remain private unless explicitly shared. Approved follows control private feed access. Accepted mutual friends and bilateral full-stat permission are required for comparisons. Existing follow edges and any separate legacy friendships table are untouched. Unknown historical friendship schemas need a reviewed mapping before conversion. Never infer a mutual friendship from a public follow.
- The system picker shares one chosen email. No full address book access, phone lookup, client hashes or contact table. Matching requires a verified, discoverable target and is limited to 20 lookups per account per hour. Friend requests are limited to 15 per hour. Add abuse monitoring and cross-account throttling before rollout. Group pictures and avatars use the existing public avatar bucket. Review orphan cleanup and account deletion when the picture uploader leaves.
- Share links are random bearer credentials valid for seven days. Admins revoke outstanding links in group settings. Sharing again generates a new link. A legacy group UUID remains a separate reusable code. Treat it as sensitive. A removed member requires a targeted owner invitation. Delete group archives its record and ends memberships while preserving session rows. No automatic sharing, joining, financial incentives or payments.
- Update App Store Connect privacy answers based on the actual release, provider logs and retention. Review linked user identifiers, email, contacts and selected email processing, financial performance, private location and event addresses, photos, user content and messages, social graph, reports, notification tokens and usage data. Document functionality purposes and actual third-party handling. QR photos are processed locally. The system calendar editor saves only after review. Verify age rating, UGC moderation, blocking, support, retention and deletion. No App Store disclosures were submitted.

## 3. Apple, hosting and push

1. Verify control of stacked-poker.vercel.app, the existing share host, and the signed application identifier prefix. The checked-in AASA assumes 92LUQ86LY7.stacked.io from Xcode. For isolated staging substitute a controlled staging host in src/services/links.js, SceneDelegate.swift, App/Stacked.entitlements and the host's deployment. Check existing support and settlement links separately. Do not publish the production domain during testing.
2. Serve the CRA build directory with vercel.json at the project root. Serve public/.well-known/apple-app-site-association verbatim over HTTPS with status 200, JSON content type and no redirects or authentication. Keep existing association entries if hosting other apps. Test /invite/<64 lowercase hex characters>, /join/<group UUID>, /player/<user UUID>, /social/feed, /social/friends, /social/rankings and /social/groups. The App Store CTA is hidden until REACT_APP_STORE_URL contains the verified listing URL. After installing, reopen the original message. No post-install attribution is assumed.
3. Enable Associated Domains and Push Notifications for the existing App ID in the development team. Regenerate the development provisioning profile, confirm the device is registered and check signing for target App. Debug testing uses aps-environment development. Camera purpose text is in Info.plist. Check Contacts property selection, camera denial, the system share sheet and EventKit editor on both the oldest supported iOS version and a current version. No contacts database permission is requested.
4. Keep push disabled by default. For an isolated sandbox test only, create an APNs signing key for the team. Store the multiline .p8 as APNS_KEY and set APNS_KEY_ID, APNS_TEAM_ID, STACKED_TEST_USER (synthetic UUID) and a random STACKED_PUSH_WEBHOOK in the staging Edge Function secrets. Supabase provides SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY server-side. Never put these secrets into the client. Deploy supabase/functions/sandbox-push to the staging project only after reviewing the function, with gateway JWT verification enabled. The function requires an authorized server call with x-stacked-secret and JSON containing a single notice UUID in the notice field. STACKED_SANDBOX_PUSH must equal enabled on the server and REACT_APP_SANDBOX_PUSH must equal enabled at build time to offer registration. This is a manual sandbox provider for one test user. There is no production fan-out, retry queue, token rotation service or automatic trigger. Never invoke it for live users. Do not reuse the development environment for distribution.

## 4. Install and test on an iPhone

1. Complete staging and signing above. Use a dedicated development iPhone or simulator without live Stacked data. Installing the same bundle ID can replace another build. Preserve any existing installation and data. Use staging-only values for both React environment variables in the shell, overriding any local .env. Do not paste secrets into the repository.
2. From the checkout run the commands below with existing dependencies. If dependencies are missing use npm ci in a clean worktree. This checkout has an unrelated package-lock edit.

```sh
cd ~/Desktop/stacked-ios
export REACT_APP_SUPABASE_URL="$STAGING_SUPABASE_URL"
export REACT_APP_SUPABASE_ANON_KEY="$STAGING_PUBLISHABLE_KEY"
export REACT_APP_SANDBOX_PUSH=disabled
CI=true npm test -- --watchAll=false --runInBand
CI=true npm run build
npx cap sync ios
open ios/App/App.xcodeproj
```

3. In Xcode choose the App scheme, verify team and bundle ID, select your connected trusted iPhone with Developer Mode enabled and press Command-R. Verify the installed build connects to staging. Use a second staging account on another test device or browser.
4. Test an empty signup, a legacy hidden player and an explicit opt-out. Log a win, loss, tie, incomplete hours, group session and dates spanning a Monday and a month boundary. Edit and delete entries. Verify Home, Personal, Calendar and all three social metrics. Check buy-ins and settled payouts. Test long names, large values, largest text, VoiceOver, Reduce Motion and the keyboard at small and large widths.
5. Test requests both ways, cancellation, decline, removal, blocking and reporting. Use a synthetic contact only. Cancel the picker and decline camera access, then test username search. Scan a synthetic profile code, test both privacy switches and compare across matching timeframes. Share a synthetic post without P&L, then remove it. No real contact should receive anything.
6. Open synthetic links from Notes with the app open, terminated and signed out. Verify decline, expiry, revocation, invalid token, repeated acceptance and removal. Exercise member, admin and owner permissions. Send synthetic chat only in the isolated group. Test mute, events, capacity, RSVP edits, cancellation, calendar review, inbox actions, repeated badge triggers and denied push. Verify no sensitive content appears in notifications. Capture screenshots from the test device after validation.

## 5. Rollback

Disable any activity job and sandbox function. Stop new client traffic and preserve a fresh backup. Keep the newly restricted raw-session boundary. For a disposable rehearsal, restore the pre-migration snapshot into a separate isolated project and point the previous client there. For a live incident, freeze writes, export post-cutover data and privacy changes, compare the before/after schema, and reconcile into a separate recovery copy. Preserve opt-outs, archive history and all new user rows. Verify counts, ownership, grants and block enforcement before switching clients. Never restore unrestricted group writes or old aggregate functions that bypass opt-outs. Do not drop tables or overwrite a live database as rollback.
