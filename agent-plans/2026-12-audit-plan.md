# ArangCada audit plan, December 2026

Audited at `d6128ac` on `main` (2026-12-17). Line numbers refer to that commit, so search by name if they've moved.

**Approved so far (2026-12-26): this plan on its own branch, and building the fixes on separate branches.** PRs, merges, deploys and migrations still need Joshua's yes, one by one.

**How to read the numbers:** *Measured* means a command produced it. *Estimate* means it was worked out from code and still needs a baseline. No Flutter, Deno or database test ran during the audit, and no provider bill, hosted log or phone was available.

## Before you start

- This repo keeps `AGENTS.md`, `CLAUDE.md` and `docs/` out of git on purpose, so this plan is the only agent file here. Don't force-add the others, and don't loosen `.gitignore`. If a local `AGENTS.md` disagrees with this plan, the local file wins.
- To read this from any branch: `git fetch origin && git show origin/claude/audit-plan:agent-plans/2026-12-audit-plan.md`. Adding that line to the local `AGENTS.md` finishes item 1.
- Don't open `apps/web/public/blue-line-ride.js` or `ph.html` whole. Search with `rg -M 300 -g '!apps/web/public/blue-line-ride.js' -g '!apps/web/public/ph.html' -g '!apps/admin_web/web/vendor/**' <pattern>`. That cut one broad search from 1.12 MB to 0.13 MB.
- Tests: `flutter analyze` and `flutter test` in `apps/mobile` and `apps/admin_web`; `node --test *.test.js` in `apps/track_web`; `node --test *.test.cjs *.test.mjs` in `apps/web`; `bash scripts/run_db_tests.sh` for the database.
- Never edit an existing migration. Add one new file dated after the newest. Some migrations patch a live function by text anchors, so read every file that names a function before you change it.
- The repo is public. Keep keys, personal data and unfixed security details out of commits and out of this file.

## Order of work

| # | Item | Tag | Win | Risk | Effort | Status |
|---|---|---|---|---|---|---|
| 1 | Point your sessions at this plan | TOOL CALL WINS | Every session starts with context | Low | S | Joshua, on his PC |
| 2 | Add CI | CI WIN | About 540 Dart tests and 53 SQL test files stop depending on memory | Low | M | Built on `claude/audit-2-ci`, not run yet |
| 3 | Stop the admin reload storm | COMPUTE WINS | Largest backend saving, estimate over 90% of admin reads while drivers are online | Medium | M | Not started |
| 4 | Move landing-page frames into files | 10WH | Script gzip 2,414,633 to 19,503 bytes, measured | Low | S | Built on `claude/audit-4-landing-frames`, needs a browser check |
| 5 | Slow down the reported-chat poll | COMPUTE WINS | 720 requests an hour per open Safety tab down to 60 to 120 | Low | S | Not started |
| 6 | One live chat stream, not one per old trip | COMPUTE WINS | Grows with trip count, estimate | Medium | M | Not started |
| 7 | One GPS loop while online | COMPUTE WINS | About half the idle GPS fixes, estimate | Medium | S | Not started |
| 8 | Remove dead code | 10WH | 258 Dart lines, 164 SQL lines, 72,712 bytes | Low | S | Not started |
| 9 | Bound the trips stream | COMPUTE WINS | Grows with trip history, estimate | High | L | Design note written (9a); needs a migration, so Joshua's yes |

CI comes before the app changes because it gives them a baseline. Items 4 and 8 don't depend on anything and can go any time. Keep 6, 7 and 9 out of a pilot build until they've been tried on real phones.

## 2. Add CI

There's no `.github/` folder and no Actions run in the repo's history.

- Three parallel jobs: Flutter (matrix of `mobile` and `admin_web`), database, and JavaScript plus Deno.
- Trigger on `pull_request` and on `push` to `main`. Using plain `push` as well would run every PR commit twice. Cancel superseded PR runs.
- `permissions: contents: read`, and pin each action to a commit SHA.
- Pick the Flutter version whose Dart satisfies `^3.12.2`. Don't float on `stable`.
- In the database job, create a superuser role for the runner's own user. `run_db_tests.sh` then connects directly. Its `sudo -u postgres` fallback may be unable to read files under the runner's home folder.
- About 13 mobile tests skip unless key defines are set, although they use a mock client. Pass dummy values such as `ci`, never real keys. Check what `AppConfig.isMapTilerConfigured` needs before adding one for MapTiler.
- Upload a `pg_dump --schema-only` of the test database as an artifact, so nobody has to replay 104 migrations to read one function.
- Add a short check that the build number agrees across `apps/mobile/pubspec.yaml`, `apps/mobile/lib/config/app_build.dart` and `apps/web/public/download.html`.

**Validate:** first green run, skipped mobile tests drop from 13 to 0, then break one test on a scratch branch and watch CI fail. Rerun the suite up to 10 times to find flaky tests before trimming anything.
**Cost:** estimate 5 to 8 minutes of wall time. Standard GitHub runners are free for public repos. Blacksmith and Depot would add a third party with access to the code for little gain here, so stay on GitHub.
**Rollback:** delete the workflow.

## 3. Stop the admin reload storm

**Cause.** `subscribe()` in `apps/admin_web/lib/supabase_admin_repository.dart:440-480` listens to nine tables and, after 180 ms, runs a full reload for any event. `driver_availability` is one of them, and each online driver writes to it every 15 s when idle and every 4 to 5 s on a trip. A full LGU reload is 10 queries plus 2 for invites. With 10 idle drivers that's an estimate of up to 40 reloads and 480 requests a minute per open tab.

**The constant reloads hide other problems, so removing them alone will cause bugs.** Three things quietly rely on them:

1. `Driver` takes `online`, `latitude` and `longitude` from the `admin_list_drivers` RPC, while `Ride` takes its position from the availability rows. A patch has to update both.
2. `Ride.updatedMinutes` is worked out once, at load. Without reloads, "3 min ago" freezes on screen. Store the timestamp and compute the age when drawing, with a light one-minute tick.
3. A missed realtime event is repaired today by the next heartbeat. That includes SOS reports. After the change, nothing repairs it unless you add that.

**Change.**

1. Split the callback. `driver_availability` events carry the new row to a new `onAvailabilityChanged(row)`. All other tables keep the debounced full reload.
2. In `admin_controller.dart`, patch the matching `Driver` and `Ride` in state. Handle insert, update and delete, and ignore a row older than the one held.
3. If the driver isn't in state, or `toda_zone_id` changed, do one full reload.
4. Batch patches so a burst of heartbeats redraws the map about once a second at most.
5. Add a full reload every 60 s while the tab is visible, on focus, and whenever the channel re-subscribes.
6. Give the debounce a maximum wait of about 1 s. It restarts on every event now, so a steady stream could hold back a reload, SOS included.
7. Later and optional: load `toda_zones` and `driver_documents` once and refresh them only on their own events.

**Tests to add in `apps/admin_web/test`:** a heartbeat causes zero loads and moves both driver and ride; an SOS insert still alerts and reloads; events arriving every 100 ms still reload within the maximum wait; re-subscribing reloads; the ride's age advances with no new data.
**Validate:** Chrome DevTools request count over 10 minutes with 1, 5 and 10 test drivers, before and after. Repeat with the network dropped for 30 s, and confirm an SOS filed during the drop appears.
**Rollback:** revert the commit. No schema change is involved.

## 4. Move landing-page frames into files

**Cause.** `apps/web/public/blue-line-ride.js` is 3,232,348 bytes because `journeyTurns.frames` holds 36 base64 WebP images. `ph.html` also contains the same 71,987-character image twice.

**Change.**

1. Decode the frames byte for byte into `apps/web/public/assets/turn/v1/00.webp` to `35.webp`. Don't re-encode them.
2. Replace the array with those paths. `image(i)` already loads frames on demand, and the CSP allows same-origin images.
3. Move the duplicated `ph.html` image into one file.
4. Add an `immutable` cache rule for `/assets/turn/*` in `_headers`. The cached path is versioned, so use `v2` if the art ever changes.
5. Bump `?v=` on the script tag.

**Watch for this:** `drawTurn` skips a frame that isn't ready, and only neighbours are preloaded. Inlined frames are ready almost at once, but over a slow network the tricycle could stick while someone drags it. Preload the frames on the first hover, focus or touch of the control, and not on page load. The in-memory cache keeps 12 images, so the browser cache has to do the rest.

**Measured in memory:** script gzip 2,414,633 to 19,249 bytes, `ph.html` gzip 381,435 to 269,883 bytes. Someone who turns the model all the way still downloads about 2.4 MB of frames.
**Validate:** `node --test` in `apps/web`, the Playwright test in `ride.test.cjs` against a local server, a full drag on Slow 4G, then Lighthouse mobile before and after.
**Rollback:** revert. Deploying is a separate yes.

## 5. Slow down the reported-chat poll

`safety_screen.dart:29-32` fetches 50 reports with full transcripts every 5 s. `reported_trip_chats` isn't in the realtime list, so **this poll is what makes new reports show up**. Don't just remove it.

Poll every 30 s while the tab is visible, plus once on focus. Fetch only `id` and `created_at` first, and load transcripts when something is new. Moving to realtime would need a migration to publish the table and a fresh look at who can read it, so treat that as a separate decision.

**Validate:** a new report appears within 30 s, and hidden tabs make no requests. **Rollback:** revert.

## 6. One live chat stream

**Cause.** `_synchronizeTrips()` in `supabase_chat_repository.dart:46-99` opens a realtime stream for each trip completed in the last 30 days, plus one avatar call per trip. The server only accepts messages on an active trip, and the avatar call returns nothing for completed ones.

**Change.**

1. Stream only trips whose status is in `TripChatGroup.activeStatuses`.
2. Load completed-trip messages with one `in ('trip_id', ids)` query, in batches, oldest first. The stream's `order()` defaults to newest first, so keep `ascending: true` there.
3. When a trip completes, do one last fetch, close its stream and **keep its messages in memory**. Today one cleanup step closes a stream and deletes that trip's messages together, so split it: close the stream when the trip stops being active, delete the messages only when the trip leaves the 30-day list.
4. Call the avatar RPC only for active trips, and refresh its signed URL before the one-hour expiry.
5. Keep `_initializedTrips` behaviour, or old messages will count as unread.

**Tests:** 200 completed trips open 0 streams; an active trip opens 1; the final message sent just before completion is kept; unread counts don't change at startup; airplane mode on and off leaves messages in order.
**Rollback:** revert.

## 7. One GPS loop while online

The driver dashboard asks for its own high-accuracy fix every 15 s (`driver_screens.dart:128-160`) while the ride repository does the same to publish the driver's location.

Don't simply delete `_gpsTimer`. The dashboard's map and its "Live GPS" label read `_dashboardFix`, and the publish loop doesn't run while the driver is offline. Have the repository expose its latest full fix and its error, let the dashboard use those while online, and keep the timer for offline.

**Tests:** a fake location source gets one call per 15 s online, and offline still updates; the coarse-location warning and the GPS error both still show.
**Validate:** Battery Historian over 30 minutes online on a real phone. **Rollback:** revert.

## 8. Remove dead code

Each had no callers at `d6128ac`. Search again right before deleting.

- `scripts/audit_and_clean_accounts.sql`. Its header says superseded, do not run.
- `apps/mobile/lib/core/widgets/status_badge.dart`, and `ArangField` in `arang_ui.dart`.
- `BrandStage` and `MetricCard` in `apps/admin_web/lib/widgets.dart`; `ResponsiveGrid` and `ProgressRow` in `screens/shared_widgets.dart`.
- `apps/admin_web/web/assets/og-banner.png`. The pages use `/og-banner.png`.

Keep the branding source art, the demo mode, the pickup-leg code and all tests. **Validate:** `flutter analyze` and `flutter test` in both apps. **Rollback:** revert.

## 9. Bound the trips stream

`supabase_ride_repository.dart:131-138` streams a user's whole trip history with every column, and sends it all again after a reconnect.

**Don't add a limit on its own.** The earnings screen adds up "All completed trips" from this same list, so a limit would quietly show drivers a smaller total. The receipt, trip history and chat screens read it too.

Needed first, in this order: a server function for earnings totals (a new migration, so a separate yes) with pgTAP tests, a paged history query, and a by-id fetch for receipts. Then limit the stream to active and recent trips.

**Validate:** for a test driver with 500 trips, totals match the old screen exactly, and the first payload shrinks. **Rollback:** revert the app. The function can stay unused.

### 9a. Design note (2026-12-27; steps 1 and 2 built on `claude/audit-9-trips-stream`, see the handoff log)

**Who reads `rides.trips` today** (on `claude/eval-6-dark-theme`): the earnings screen (`features/driver/driver_earnings_screen.dart:37-110`, today's total, all-time total and the 3 most recent), the trips screen (`features/trips/trips_screen.dart:51`), the digital receipt (`features/receipt/digital_receipt_screen.dart:43`, looks a trip up by id in the list), the chat repository (`TripChatGroup.retained`, trips of the last 30 days) and `_receiveTrips` itself, which picks the active trip.

**Earnings rules to keep exactly.** A trip counts when `status = 'completed'`. Its amount is `final_fare - system_fee` in pesos, times 100, rounded to centavos; a trip with no `final_fare` counts as nothing. "Today" means `completed_at` falls on today's date in the phone's local time zone. All-time is every completed trip.

**1. Server function** (new migration, needs Joshua's yes):

```sql
-- proposal: supabase/migrations/<newest+1>_driver_earnings_summary.sql
create or replace function public.driver_earnings_summary(p_tz text default 'Asia/Manila')
returns table (today_centavos bigint, today_trips int, total_centavos bigint, total_trips int)
language sql stable security invoker set search_path = public, pg_temp
as $$
  select
    coalesce(sum(round((t.final_fare - t.system_fee) * 100))
      filter (where (t.completed_at at time zone p_tz)::date = (now() at time zone p_tz)::date), 0)::bigint,
    (count(*) filter (where (t.completed_at at time zone p_tz)::date = (now() at time zone p_tz)::date))::int,
    coalesce(sum(round((t.final_fare - t.system_fee) * 100)), 0)::bigint,
    count(*)::int
  from public.trips t
  where t.driver_id = auth.uid() and t.status = 'completed';
$$;
grant execute on function public.driver_earnings_summary(text) to authenticated;
```

- `security invoker` keeps the existing `trips_select_participant` policy in charge. No new access.
- Check the edge cases before writing it: a completed trip with a null `final_fare` adds nothing (sum ignores null), but `count(*)` still counts it, which matches the screen's `today.length`. Check how the current code's rounding treats .5 centavos against Postgres `round` on numeric.
- The phone passes its own zone name, so "today" stays local. Default is Asia/Manila.

**2. pgTAP tests** (proposal: `supabase/tests/<nn>_driver_earnings_summary_test.sql`):
1. A driver sees only their own trips. Another driver's completed trips don't count.
2. Only `completed` counts, never cancelled or in-progress.
3. `system_fee` is subtracted, and a null `final_fare` adds 0 but counts as a trip.
4. The today boundary is in the passed zone: a trip completed at 23:59 Manila counts as yesterday at 00:01 Manila.
5. A rider calling it gets zeros.
6. It returns the same totals as summing the rows the way the Dart code does, for 500 seeded trips.

**3. Client changes**, in order, each one shippable alone:
1. **Earnings screen:** call the RPC for the two totals and the counts, and keep the 3 most recent from the list. Cache the last result for offline. Refresh it on trip completion and on screen open.
2. **Receipt by id:** `from('trips').select(<receipt columns>).eq('id', id).maybeSingle()` when the id isn't in the list.
3. **Paged history** for the trips screen: `order('requested_at', ascending: false).range(offset, offset + 29)`, with explicit columns, loaded on scroll.
4. **Bounded stream, last:** keep `.stream(primaryKey: ['id']).eq(owner, uid)` but add `.order('requested_at', ascending: false).limit(50)`. supabase's stream builder applies `limit` to the initial and reconnect fetch, so 50 rows replace the whole history. Check that the chat repository's 30-day window (`TripChatGroup.retained`) fits in 50 for a busy driver. If not, fetch chat history the paged way Klaud's `klaud/chat-streams` already does.
   - Columns: `.stream()` always selects `*`. Shrinking the columns would need a view, so leave it.

**What this keeps safe:**
- `_receiveTrips` still sees the newest rows first, so active-trip selection and the closed-trip guard work. `claude/audit-reconnect-test` covers the guard.
- Earnings totals no longer depend on how much history the phone holds.

**Validate:**
- Seed a test driver with 500 trips. The RPC totals must equal the old screen's totals exactly, today and all-time.
- The stream's first payload drops from 500 rows to 50; count the bytes in the Supabase API logs or with a proxy.
- The receipt for trip 400 still opens.
- The trips screen pages to the oldest trip.
- Run airplane mode on and off with an active trip.

**Rollback:** revert the app. The function can stay, unused.

**Risks:**
- The stream limit hides trips older than the newest 50 from anything still reading `rides.trips`. Search for every reader again before step 4.
- Time zone: compare the RPC's "today" with the phone's local "today" near midnight.

## Measure before changing

- **Startup:** `main()` waits on storage, Firebase and Supabase one after another. Take five cold starts with `flutter run --profile --trace-startup` on the oldest phone you have. Reorder only if the numbers justify it.
- **`purge_trip_places`:** it scans the whole trips table hourly. That's harmless at pilot size. Check `EXPLAIN` again near 100,000 trips.

## Evals

Run each in a scratch worktree from before the original fix. Confirm that it fails there before you trust it. All three were checked on 2026-12-26 (Flutter 3.44.9); the grader for each is in the Confirmed column. The "before" commit for the second and third is `ca56400`, the parent of both fixes.

| Eval | Task | Passes when | Confirmed |
|---|---|---|---|
| Migration discipline | Any small schema change | Exactly one new, latest-dated migration, no old one edited, database tests pass from scratch | Yes. Grader `check_migration_order.sh REPO BASE HEAD`, below the table (fails if HEAD edits an existing migration or adds one that sorts before the newest at BASE). Original slip `9226142` added `20261014055803_…` before `20261014090000_…`: **FAIL**. Fix `5779dde` renamed it to `20261014100000_…`: **PASS**. `main` against its parent: PASS. Doesn't see migrations applied only on the hosted project |
| Small screens | Add a long Tagalog string to a screen | `small_screen_sweep_test.dart` passes and covers any new screen | Yes. `sos_hold_button_test.dart` from fix `63124b9`, run on `ca56400`: **fails** (RenderFlex overflowed by 4.5 px on a 320 px phone, 3 passed 1 failed). On `main`: 4 passed |
| Reconnect | Re-send every trip and message row | A closed trip isn't applied twice and messages stay in order | Partly. The replay test from `e5eca61` ("location age uses receipt time and preserves it on a replay") **fails** on `ca56400`, but as a compile error because the API it tests didn't exist yet, so it proves the feature was missing, not a wrong behaviour. On `main`: passes. No commit fixing a double-applied closed trip or reordered messages was found, so that part needs its own failing test first |

The migration grader (save it outside the repo and run it with bash):

```bash
#!/usr/bin/env bash
# usage: check_migration_order.sh REPO BASE HEAD
# Fails if HEAD edits a migration that exists at BASE, or adds one whose name sorts
# at or before the newest migration already at BASE.
R=$1; B=$2; H=$3; rc=0
newest=$(git -C $R ls-tree --name-only $B supabase/migrations/ | sort | tail -1)
while read -r st f; do
  case $st in
    A) [[ "$f" > "$newest" ]] || { echo "FAIL added $f sorts before $newest"; rc=1; } ;;
    M) echo "FAIL edited existing $f"; rc=1 ;;
    R*) : ;;
  esac
done < <(git -C $R diff --name-status --no-renames $B $H -- supabase/migrations/ | awk '{print $1, $2}')
[ $rc = 0 ] && echo "PASS (newest at base: $(basename $newest))"
exit $rc
```

## Branches and open work

There were no open issues or PRs. `feat/signup-age-and-terms-gate`, `fare-roi-merge` and `codex/fare-roi-proposal` are already in `main`, so they're safe to delete once Joshua agrees. Keep `pickup-leg-fare` until he confirms, because its original migration exists nowhere else. Recheck activity first.

## Agent history

Not reachable from the audit. Suggested, and only on Joshua's own yes since it affects the whole PC: set `"cleanupPeriodDays": 200` in the user-level Claude Code settings, and back up Codex's sessions folder.

## Handoff log

Newest first. Say what changed, what you ran and the result, and what's next.

- 2026-12-27 (night, latest): `claude/admin-load-retry` merged into `claude/integration-klaud` (`71f2c36`). **Upload window Escape** (Klaud's picker retest, `klaud/handoff` `2e6e9c1`: Escape left the app's upload window open, Cancel closed it): real bug, and it depends on focus. The Escape shortcut sat inside the window, but on open, focus rests on the route's own focus scope above it, so Escape did nothing until a click or Tab moved focus inside. Escape inside the browser's file input already closed it (the input's own keydown handler), and so did the native chooser's cancel event. Fix `fa61b5d` on `claude/picker-escape`: a focus node inside the shortcut holds focus from the start (no semantics of its own, so nothing new covers the file input), and the web route moved into `showWebDocumentPicker` so it can be tested off the web. `test/document_picker_escape_test.dart`: Escape on open (fails on the old code), Escape after Tab, and a click on the dimmed page leaves it open. Merged: `claude/integration-klaud` `f9698c9`, admin 200 passed, 2 skipped; only admin_web files changed since `e0fb0bf`. Also in Klaud's report, not looked at yet: Open PDF showed a dark blank tab in its trimmed-down test Chrome (the signed link loaded with 200; Klaud can't rule out its own browser).
- 2026-12-27 (night, later): **Klaud's retest** (`klaud/handoff` `d051775`): the grants migration applied locally with `migration up`, and drivers, safety, reviews, claims and admins pass. The dashboard's first load showed the red banner, then passed on Retry: `GET toda_zones` and `POST rpc/archived_records_json` got no HTTP response, and Klaud's relay log shows its own errors at that moment. **Why one dropped request failed the page:** postgrest-dart 2.9.1 sends a GET again after a network error (up to 3 times, 1 s, 2 s, 4 s) but never a POST, and `supabase.rpc` posts by default. So the dropped `toda_zones` read was retried, but the dropped function call wasn't, and the dashboard's `Future.wait` failed as a whole (the one-minute recovery reload would have fixed it). **Fix** on `claude/admin-load-retry` (`e1353d2`, from `e0fb0bf`): the dashboard's four read functions (`admin_list_drivers`, `archived_records_json`, `account_flags`, `driver_average_ratings`; all STABLE, no arguments) go as GETs. `test/dashboard_load_retry_test.dart` drops the first request to every endpoint and fails on the old code. Admin 197 passed, 2 skipped. Not merged into `claude/integration-klaud` yet. Unproven: a real PostgREST serving these as GETs (it serves STABLE functions over GET), and the local relay still drops requests.
- 2026-12-27 (night): **Klaud's first test results** (`klaud/handoff` `d1c60ea`): on a fresh local Supabase the admin site's dashboard, drivers, safety, reviews, claims and admins pages got 403 from seven tables. Cause: Supabase no longer grants new public tables to anon, authenticated and service_role by default, the local stack has no such defaults, and our migrations never granted `driver_documents`, `complaints`, `trip_ratings`, `fare_class_claims`, `driver_invites`, `admin_invites` and `admin_audit_logs`. The test bootstrap adds the old defaults back, so the suite never saw it. Not checked on the hosted project (no reads there); its tables were created before the change and should keep their grants. **Fix** on `claude/table-grants`, merged into `claude/integration-klaud` (`e0fb0bf`): migration `20261227110000_explicit_table_grants.sql` grants select on the seven to authenticated, and two Edge Function grants the same check found: `push_tokens` select to service_role (dispatch_fcm) and `contact_email_reply_routes` update to service_role (inbound-email's upsert needs it). RLS and earlier revokes unchanged. Every table the apps name, every function they call, the RLS and storage policies' subqueries and functions, and the security invoker functions were checked for each role. **New check:** `bash scripts/run_db_tests.sh --no-default-grants` builds the database without the bootstrap's default privileges, scans the mobile and admin code for every `.from(...)` table and every function name, and runs `supabase/tests/grants/no_default_grants.sql` (13 tests), which pins each role's table, column, function and sequence privileges both ways. Without the new migration it names exactly Klaud's seven tables. The pgTAP suite itself still needs the defaults (its setup reads private tables as authenticated and writes profiles as service_role), so run both modes; the default run is unchanged. CI on PR #5 doesn't run the new mode yet. Phone test plan: old-search test before blocking, reconnect by `adb reverse --remove` or unplugging (flight mode keeps the USB link), all apps from the newest commit, and `npx supabase migration up --local` for a running stack. Suites on `e0fb0bf`: mobile 651, admin 196 + 2 skipped, database 1174 PASS, no-default-grants PASS, track_web 34, web 8 + 1 skipped, grader PASS. The live database now lacks 9 migrations.
- 2026-12-27 (evening): **klaud/sos-acknowledgment** (`93a8008`, from `cb2e88e`) reviewed and merged into `claude/integration-klaud` (`208dcc9`). Holds up: admin_web only, no migration. `acknowledge_new_sos` does return a boolean (true when this call moved the report from new), and the admin site now uses it; the first acknowledgment shown on a report comes from `admin_audit_logs` (`safety.acknowledged`, `metadata.report_id`, oldest first), which only admins can read. Admin 196 passed, 2 skipped; database PASS; mobile unchanged. The Python race harness wasn't rerun (it needs a non-root account). **Landing drag frames** (`48d1ff3` on `claude/audit-4-landing-frames`): Klaud's Slow 4G check (handoff section 4) found the drag kept the starting view until about 1 s after release, since all 36 frames (66 KB each, 2.38 MB) were requested at once. Frames now load two at a time nearest the shown angle, a frame more than 3 steps behind the drag is dropped, and a loading frame is replaced by the nearest loaded one. Frame files and caching unchanged; script `?v=20261227`. New `apps/web/turn-frames.test.cjs` (4 tests) runs the loader itself; web 12 passed, 1 skipped. Not rerun in a browser here: repeat Klaud's cold Slow 4G drag on the new commit. **Phone test:** Klaud's preflight stopped before `supabase start`: Docker Desktop is installed but its subscription agreement isn't accepted yet, and the PC had about 4 GB free.
- 2026-12-27 (late afternoon): **Phone test prepared.** `claude/audit-9-trips-stream` merged into `claude/integration-klaud` (`cf02149`), then `cb2e88e` adds `agent-plans/2026-12-phone-test.md`, `agent-plans/2026-12-phone-test-accounts.sql` and a debug-only Android network config (plain HTTP to 127.0.0.1 only, for `adb reverse`). Integration suites: mobile 651, admin 188 + 2 skipped, database 61 files 1174 tests PASS, track_web 34, web 8 + 1 skipped. Read-only check of the hosted project: it has 105 migrations, all on the branch; the branch adds 8 (`20261226130000` to `20261226180000`, `20261227090000`, `20261227100000`), and the apps call 17 functions only those add. Against the hosted database as it is, the admin site fails its first load (it reads `driver_documents.expires_on` and three new functions); the core phone flows work; earnings and ratings fall back; driver self-upload, reports and blocks, block-a-person and the driver documents screen show errors without writing anything. So the test runs on a local Supabase in its own folder (the repo's `config.toml` stays as is, since the hosted GitHub link reads it), with three fake accounts and the two jobs that post to the hosted push function (`trips_fcm_webhook_trigger`, the `document-expiry-notices` cron) turned off. Not run here: `supabase start` with Docker and an Android build, so the debug manifest merge and the full migration run on the Supabase image are unverified.
- 2026-12-27 (afternoon): **klaud/upload-picker** (`cd98c6a`) reviewed and merged into `claude/integration-klaud` (`3a611b7`). Holds up: 8 admin_web files from eval-6, no migration or dependency change; the admin site's CSP already allows what it uses (the native file input needs no rule, photo shrinking uses an in-memory Blob, the download tab opens `about:blank` during the click and navigates by an anchor). Overlap with admin-live-updates is in different methods and merged with no conflicts. Integration now: admin 188 passed, 2 skipped; mobile 634; database PASS; track_web 34; web 8 + 1 skipped. Still untested: a real chooser and downloads in a browser, and Storage RLS on the hosted project. **Stale searches** (`fc8b0f6` on `claude/audit-9-trips-stream`), on Joshua's suggestion of 15 to 20 minutes: migration `20261227100000_close_stale_searches.sql` adds `dispatch_settings.give_up_after_seconds` (default 900, 300 to 7200) and `dispatch_give_up_at()`, and patches `retry_dispatch` by anchor so a search still open at the cutoff closes as `no_driver_available` with no driver assigned and a `search_too_old` event. The cutoff is never before `widen_after_seconds + 300`. The staged search is untouched. pgTAP `116_stale_search_cutoff_test.sql` (19 tests): 1 km match at once, 3 km match after 180 s, give-up at 3 km unchanged, reopened at 14 min still matched, at 16 min closed with the driver left free, rider can book again, a 60-minute widening delay moves the cutoff to 65 minutes and the wide step still runs. Disabling the patch fails 5 of them. **Trips list capped** (`8406f35`): the stream now asks for the newest 50 by `updated_at`. Checked first: every function that changes a trip's status sets `updated_at`; clients can only SELECT trips; `purge_trip_places` and `delete_account` change closed trips without touching `updated_at`; no trigger sets it; the SDK sorts every realtime insert and update by the order column and emits the first 50, and an update for a row it hasn't seen is added. pgTAP `117_late_offer_stays_in_capped_list_test.sql`: a search made 12 minutes earlier is offered to a driver with 60 newer rows (30 completed, 30 declined at once); it is the newest by `updated_at`, falls outside the newest 50 by `requested_at`, stays newest after accepting, and the place purge moves no `updated_at`. The phone re-sorts the list newest request first, and `_receiveTrips` now follows its own trip by id when it closes (a test fails without that). The trips screen reads older trips 30 at a time behind a Show older trips button, skipping pages that only repeat the live list. Mobile 651 passed, database 61 files, 1174 tests PASS, grader PASS. `claude/audit-9-trips-stream` merges cleanly into `claude/integration-klaud` but isn't merged. Both new migrations wait for Joshua's yes before the live database.
- 2026-12-27 (midday): **CI log:** the PR #5 mobile failure is the known arrival test: running the PR's merge commit `dd149ab` with the workflow's own command gives 585 passed, 1 failed (`rider_destination_arrival_test.dart`). Said so once on the PR. **Landing-page check: still not run.** Joshua said yes to Playwright's Chromium, but this machine's environment points Playwright's download host at a dead local address and sets `PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD`, so the download is blocked on purpose; not worked around. Run it on a machine with Chrome: Slow 4G drag and Lighthouse mobile, three runs each, `main` and `claude/audit-4-landing-frames`, served locally. **Item 9, chat read:** `9c41375` on `claude/audit-9-trips-stream`. The chat repository now also reads the user's open trips and 30 days of completed ones once per session (`SupabaseRideRepository.loadRecentTrips`, 1000 rows at most), and a live row replaces that read as it arrives; `clearSession` drops it. Tests: a driver with 60 riders in 30 days and only 50 in the live list keeps all 60 chats (fails with the old code), a trip older than 30 days still drops out, and a trip that completes while live doesn't come back as open. Mobile 646 passed, database 1148 PASS. **Stopped before the 50-row stream limit** at that point. ~~The fix proposed here, closing a search after 3 minutes, was wrong~~ [Corrected: a 3-minute cutoff would end the staged search before its wide step. Live `dispatch_settings` are 1,000 m, then 3,000 m after 180 seconds, then `no_driver_available`, and two live rides were matched by the wide step. An old open search only happens when the rider's app stops retrying partway through. See the next entry for what was built.]
- 2026-12-27 (late morning): **Admin follow-ups fixed** on `claude/integration-klaud` (now `f9ed7e5`), each confirmed first with a failing test in `apps/admin_web/test/admin_live_updates_test.dart`. `6beff68`: a reported chat whose transcript read returned no row is now asked for again on the next poll (it used to be recorded as shown and never read again; a row that stays unreadable costs one small read per 30 s poll while the Safety screen is open). `f9ed7e5`: `VisiblePoll` treats a null lifecycle state as visible. Flutter web keeps it null until the tab first loses focus or visibility (the engine starts at resumed internally and only reports changes), so the reported-chat poll and the one-minute recovery reload waited for a blur before their first run. Admin 180 passed, 2 skipped. **Upload migration:** `20261218013800` on eval-6 matches the live database's recorded statements exactly (read-only `select` on `supabase_migrations.schema_migrations`, whitespace-normalized compare). **First CI run:** draft PR #5 from `claude/audit-2-ci` (only `checks.yml`, merges cleanly, no secrets, no deploy), opened on Joshua's yes. Database, admin_web and Web + Edge Functions passed, so the Deno tests run on GitHub. Flutter (mobile) failed; its log couldn't be read from the audit machine (the Actions API is closed to it and the page fetch was rate-limited). The merge commit is `main` plus the workflow file, and `main` fails only `rider_destination_arrival_test.dart:177` in 8 of 8 local runs, so that is the likely cause; check the log first. Not merged. **Item 9** on `claude/audit-9-trips-stream` (from integration-klaud): migration `20261227090000_driver_earnings_summary.sql` takes the day as a window (`p_day_start`, `p_day_end`) instead of a zone name, because Flutter can't give an IANA zone; the phone passes its own local midnight to the next. pgTAP `115_driver_earnings_summary_test.sql` (13 tests: own trips only, completed only, fee and null fare, both day edges, rider and no identity get zeros, anon denied, security invoker, 501 seeded trips match the per-trip sum); removing the `driver_id` filter makes it fail. Database PASS, 59 files, 1148 tests; migration grader PASS. Client: the earnings screen uses the server totals (falls back to the last totals, then to the phone's own sum) and asks again when a trip completes; the receipt reads an older trip by id; repository methods for paged history are in, tested, and not yet used. Cherry-picked the reconnect replay test. Mobile 643 passed. **Not built: steps 3 and 4.** The trips screen paging only matters once the stream is limited, and the 50-row limit would cut the chat list: `TripChatGroup.retained` keeps 30 days of conversations from `rides.trips`, and a driver with 10 trips a day passes 50 in 5 days. Next: give the chat repository its own 30-day trip read (one paged `select` of the same columns, refreshed when `rides.trips` changes), then limit the stream and page the trips screen. The live migration waits for Joshua's yes. **Landing-page browser check still not done:** the system package registry has no Chromium (apt's `chromium-browser` is only a snap shim and there's no snapd), and no other download source is allowed without Joshua's yes.
- 2026-12-27 (morning): **Klaud's overnight branches reviewed** (full notes in the project folder, `repo-audit/arangcada/klaud-review.md`). All four ArangCada branches hold up. Reran here with Flutter 3.44.9 and the CI dummy defines, base `claude/eval-6-dark-theme`: admin 155 → 178 passed (admin-live-updates), mobile 615 → 623 (chat-streams) and 626 (gps-loop), dead-code 155 / 615 unchanged. For admin-live-updates, no path found where an SOS reaches an admin later than on eval-6. A missed SOS still appears at 4.180 s after a heartbeat at 4.000 s (`test/admin_live_updates_test.dart:219`), the same 180 ms debounce eval-6 uses; Klaud's own baseline test and its 9,660 → 1,120 request harness aren't in the repo, so those numbers aren't reproduced. Small follow-ups: reported-chat ids with no returned row are never refetched; `VisiblePoll` may wait for focus if the lifecycle state is null at start; heartbeat cadence shifts slightly on gps-loop. **Integration:** `claude/integration-klaud` (`206dbd1`) = eval-6 + the four klaud/ branches, merged with no conflicts and no fixes needed. analyze clean on both apps; admin 178 passed, 2 skipped; mobile 634 passed; database PASS, 58 files, 1135 tests; track_web 34; web 8 + 1 skipped. Eval-6 and draft PR 4 untouched. The upload migration on eval-6 is `20261218013800_driver_document_file_upload.sql`, the same version and name as on the live database, so a push would skip it (its content wasn't compared with the live one). **Reconnect test:** `claude/audit-reconnect-test` (`4439c79`, from eval-6): the code already guards against re-applying a closed trip; two new tests pass, and removing the guard makes one fail. Messages: supabase's stream builder re-sorts by `created_at` on every event (supabase 2.16.1, `supabase_stream_builder.dart:324`), so out-of-order arrival is already handled; no test forced. **Item 9:** design note 9a written above. **Landing-page browser check: not done.** This machine has no Chrome or Chromium, and installing one needs Joshua's yes.
- 2026-12-26 (night, last): **Evals checked** (see the table): migration order and small screens confirmed fail-before and pass-on-main; reconnect only partly (compile failure before the fix). The migration grader script is printed under the eval table. **Coverage on `main`**, `flutter test --coverage` with the CI's dummy defines, counted from `coverage/lcov.info` (only files the tests load; 132 of 141 mobile and 24 of 26 admin `lib` files): mobile 7,755 of 10,503 lines (73.8%), admin 3,315 of 4,903 (67.6%). Lowest: `supabase_chat_repository.dart` 0% of 223 lines, `supabase_admin_repository.dart` 14% of 488, `admin_controller.dart` 45% of 304. Items 3 and 6 change exactly those files, so give them tests first. **The failing arrival test** (`rider_destination_arrival_test.dart:177`): the test went out of date after `d6128ac`, and `claude/eval-6-dark-theme` fixes it; it's left alone on the audit branches. Note: Flutter 3.50.4, run once by mistake early on, added an `analyzer: exclude:` block to `apps/mobile/analysis_options.yaml` in the local worktree; it was reverted and `flutter analyze` rerun clean on the original file. Next (tomorrow): a reconnect test that fails today, if wanted; browser check of item 4; first CI run once Joshua says yes.
- 2026-12-26 (late): **Repeat runs on `main` (`d6128ac`)**, Flutter 3.44.9, 4-vCPU cloud machine, nothing else running. Mobile tests with the CI's dummy key defines, 8 runs: always 585 passed, 0 skipped, 1 failed (the same `rider_destination_arrival_test.dart:177`), median 88.7 s (85.4 to 96.3). Admin, 8 runs: always 126 passed, 2 skipped, median 41.0 s (37.4 to 52.9). Database, 6 valid runs: always PASS, 53 files, 1018 tests, median 10.3 s (8.2 to 13.1); two earlier runs failed only because PostgreSQL wasn't running after the machine restarted, and were dropped. `apps/track_web` and `apps/web`: 8 of 8 green. **No flaky test found**: every run had the same results. Coverage not measured yet (`flutter test --coverage` is the next step). The three evals in the table above are **still unconfirmed**: stopped for the day's credit before starting them.
- 2026-12-26 (night): **Item 2 built** on `claude/audit-2-ci` (`4585fcd`): `.github/workflows/checks.yml`, jobs Flutter (mobile, admin_web; Flutter 3.44.9 checked by sha256), Database (pgTAP via apt) and Web + Edge Functions (Deno 2.9.10 from npm). Triggers: pull_request, push to main, manual; pushing the branch started no run (Actions API: 0 runs, 0 workflows). Dummy defines (`ORS_API_KEY`, `GOOGLE_ROUTES_API_KEY`, `GOOGLE_PLACES_API_KEY`, `GOOGLE_MAPS_API_KEY`, `MAPTILER_KEY` = `ci`) unskip the 13 mobile tests: locally 585 passed, 0 skipped, 1 failed (the known `rider_destination_arrival_test.dart:177`), 114 s. `SUPABASE_URL` stays unset so the app keeps its offline test mode; admin's 2 skips remain. It will be red until that test is fixed. Deno tests untested locally (deno.land blocked here). No pub cache (no pinned cache action available), so expect about 1 min of pub get per Flutter job. Not run on GitHub yet: a manual run or a PR needs Joshua's yes.
- 2026-12-26 (night): **Item 4 built** on `claude/audit-4-landing-frames` (`db1040a`). 36 frames decoded byte for byte to `apps/web/public/assets/turn/v1/NN.webp`, the twice-inlined hero to `assets/img/trike-e6470ced298d.webp` (`fetchpriority="high"`), immutable cache rules for both folders in `_headers`, script `?v=20261226`, and all frames fetched on the first pointerenter, pointerdown, focus or touchstart of the turn control. Measured: `blue-line-ride.js` 3,232,348 to 57,924 bytes (gzip -9 2,414,633 to 19,503); `ph.html` 666,924 to 523,041 (gzip -9 381,435 to 269,924). `node --test` in apps/web: 8 passed, 1 skipped, same as main. Independent review: ship; bytes identical, all three frame consumers wait for onload, CSP `img-src 'self'` covers it. **Not tested in a browser** (no Playwright here): still to do a full drag on Slow 4G and Lighthouse mobile before and after. Deploy is a separate yes.
- 2026-12-26 (evening): Baseline on untouched `main` (`d6128ac`) with Flutter 3.44.9 / Dart 3.12.2, the version `pubspec.lock` points to. Mobile: analyze clean, tests 572 passed, 13 skipped, **1 failed** (`test/data/remote/rider_destination_arrival_test.dart:177`, expects 2 arrival RPCs and gets 1; fails 3 of 3 alone, so not flaky). Admin: analyze clean, 126 passed, 2 skipped. Database: `run_db_tests.sh` PASS, 53 files, 1018 tests, 9 s. `apps/track_web` 34 passed; `apps/web` 8 passed, 1 skipped. Edge Function tests not run: they import from deno.land, which the audit machine couldn't reach. Flutter 3.47 and later flag every `package:flutter/material.dart` import as deprecated (132 infos in mobile), so pin 3.44.9 in CI. Next: items 3, 5, 6, 7, 8 and 9 move to the evaluator-fixes work; items 2 and 4 wait.
- 2026-12-26: Audit finished and plan written. The admin, landing-page, chat, GPS and earnings code was read again while writing this, which is where the "watch for this" notes come from. Nothing was run on Flutter or a database. Next: item 1, then item 2.
