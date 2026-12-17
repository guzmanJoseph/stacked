> Historical 20261215 handoff. For the current client, follow [Community staging and rollback](community.md). The enrollment, membership and ranking rules below describe the prior release.

# Stacked social feature — staging handoff

This branch implements opt-in social posts using the existing React (JavaScript), Supabase and Capacitor app. No production migration or deployment has been performed.

## Database preflight (required)

The repository did not contain the existing production schema or RLS migrations. The new migration assumes:
- public.profiles has uuid id, username, display_name, email; id is unique.
- public.poker_sessions has id, uuid user_id, date, numeric-compatible pnl/hours, group_id.
- public.group_members has group_id and uuid user_id.
- PostgreSQL migration owner can read the listed public tables and auth.users, and bypass RLS.
- The existing profiles username index has no conflicting case-insensitive names. Check with:
  SELECT lower(username), count(*) FROM public.profiles WHERE username IS NOT NULL GROUP BY lower(username) HAVING count(*) > 1;
  Resolve conflicts with affected users, never silently rename accounts.

Export the staging schema (including grants, existing policies, views, functions, triggers and storage policies), review dependent clients and existing SECURITY DEFINER functions/views that could bypass session restrictions, then run the migration on staging only. The migration adds a restrictive owner-only raw-session policy; legacy global and group rankings must move to the new aggregate RPC at the same release. Older native clients may show only their own raw rows in rankings until updated. Coordinate with the mobile release; do not restore broad raw-table access.

The legacy friendships table is not migrated: accepted/pending rows have unspecified semantics and must not be converted to followers without reviewing the real schema and user consent. Social profiles are opt-in and initially private. Existing profile identities are reused; user can choose their existing handle. The new follows table supports directed follows, rather than overloading legacy two-way requests.

## Release steps

1. Check out feature/stacked-social; install dependencies with npm ci; run CI=true npm test -- --watchAll=false --runInBand and npm run build.
2. Create an isolated staging Supabase project with the actual baseline schema; confirm no production credentials are in the staging environment. Review the migration and back up staging first.
3. Run the versioned migration in staging (e.g. supabase db push with the CLI explicitly linked to staging after checking the project ref). The Supabase CLI link metadata is local and ignored by Git. Explicitly link the intended staging project and verify its ref before pushing. Confirm function grants and policies using the SQL checks below.
4. Execute the multi-account staging test script in supabase/tests/social_security.sql using disposable accounts A, B, C and their disposable poker session IDs. The script rolls back. Run it with psql using a staging admin connection and the required -v variables.
5. Test web in a staging environment and run npx cap sync ios after the web build. Open ios/App/App.xcworkspace or the existing Xcode project as applicable, select a simulator and test the native build with the staging backend. Verify keyboard, scrolling, safe areas, share sheet, and modal layout.
6. Verify old functionality, review reports workflow and update privacy policy/app store disclosures. Merge and deploy only after approval and a coordinated database/client rollout.

## Expected behavior and choices

- Feed includes your posts and accepted follows; public social profiles can be viewed by signed-in users, private profiles require approval. Search exposes only opted-in account identity and public profile photo.
- Session sharing and result sharing are separate, off by default. Private notes, buy-in and cash-out never appear in social RPCs. A shared post references an owned session; edits update the visible date/duration/result, and deleting the session removes the post. Deleting the post leaves the source session unchanged.
- Profile statistics and global/friends ranks use only explicitly shared results, plus an opt-in statistics flag. Periods are calendar week (Monday), month, year, and all time in America/New_York. Existing group rankings are limited to group members and return aggregates only; existing membership-based sharing remains the boundary. Personal rankings continue to show one's own non-group sessions.
- Blocking removes follow edges and suppresses social content/interactions across both users. Unblocking does not restore follow edges; previous interactions may become visible again.
- Profile photos now use the browser/iOS file picker and the public stacked-avatars Storage bucket. Apply migration 20261215000200_stacked_avatars.sql. Files are limited to 5 MiB JPG/PNG/WebP. Owners can insert/delete only in their own folder; photos are public, including private accounts. Updating/removing a photo attempts to delete the previous owned object. Failed or abandoned uploads may need administrator cleanup. Deploy the updated delete-account Edge Function to staging and test cleanup before production. Older external photo URLs remain visible until replaced.
- Reports are recorded for administrator review. No moderation console is included; restrict admin access to the reports table, establish response/contact workflow, and review App Store UGC requirements before release. Notifications are in-app, not push. Feed/profile posts paginate 50 at a time; discovery and lists have initial bounded results.
- Session saving and optional publication are two separate operations; if publishing fails, the saved session remains private and can be explicitly shared from Friends. Existing sessions are never automatically published.
- No live schema verification, staging DB execution, browser/device testing or build result was available when authored via the GitHub connector. The added CI workflow is build/test only; inspect its actual result before merging.

## Regression / privacy checklist

- Create private A, public B, unrelated C; test discover, follow pending, accept, decline, remove follower, unfollow, block both directions and unblock.
- Log a private session and confirm no social post; explicitly share a session without financial result and confirm no P&L. Opt into result and stats, check rankings, then revoke visibility and check private access again.
- Confirm direct authenticated SELECT on another user's poker_sessions returns zero rows, even if you know the session ID or share a group. Verify no direct social-table access and no helper-RPC execution as anon/authenticated.
- Verify likes are unique, comments/delete permissions, report storage, hide, notifications unread/read, and notification filtering after block.
- Confirm group ranking membership restrictions, group creation/join, personal stats, calendar, payouts, session edit/delete, sign-out/sign-in data isolation, existing profile usernames, account deletion cascade, and app navigation at small widths.
- Review remaining legacy Supabase views/functions and group membership policies for alternate access paths. Treat the staging security audit as a deployment gate.

## Rich feed posts
Apply `20261215000300_stacked_rich_posts.sql` after the social migration. The private `stacked-post-media` bucket accepts up to 10 MiB per JPEG/PNG/WebP image; each post permits five. Signed URLs last 120 seconds and are refreshed while mounted; a previously issued link can remain usable until expiry. Post photos are only available to their author or an authorized viewer of a referencing post. Standalone posts do not count toward poker stats. Editing retains the post ID, likes, comments and created timestamp. Removed media is deleted on a best-effort basis; failed uploads or deleted linked sessions may leave private orphan objects. Review storage cleanup and deploy the revised account-deletion function before production. Test private/public accounts, blocked viewers, non-owner edit denial, duplicate session posts, photo removal and caption-only posts in staging. No live DB or native device tests were run for this change.

## Rankings refresh
Apply migration 20261215000400_stacked_rankings_opt_in.sql on staging. The new leaderboard_opt_in flag defaults false independently of share_stats (which remains limited to posted financial results on profiles). Opt-in authorizes all logged-session aggregate totals, hours and counts. Public accounts appear in Everyone; accepted follows can appear in Friends, including private accounts. Own results appear privately even without consent. Group rankings retain existing membership rules. Verify opted-out users, private accounts, block behavior, group membership, time filters and opt-out. Existing users must consent; do not backfill the flag. No live validation was performed.
