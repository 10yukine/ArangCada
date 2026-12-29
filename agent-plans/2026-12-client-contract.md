# Mobile client/server contract — December 29 readiness (B3)

**Status: source inventory, not an integrated release candidate or a passed database/phone
rehearsal.** Prepared for the B3 handoff in
`agent-plans/2026-12-29-release-readiness-plan.md` (section 0) on
`claude/backend-admin-followup` at `17e2cf00ef6ed7c15dc872757f6031b57ef839f2`.
No merge, deployment, APK, hosted or live database action is part of this document.

## 1. Pins, evidence and the release gate

| Code inspected | Exact commit | Role |
|---|---|---|
| Last published mobile contract | `d6128acb4476804f7c0e3692882bb45ca69ab5bc` | Alpha 7 build 4063, compatibility baseline |
| After-trip SOS | `ec1cac448c89e1d90904ccaa96254c101483efd9` | Older SOS lifecycle/after-trip branch |
| Hold reliability | `5a88c262a13f53d782d2d7afe530c15206bdc810` | Local-only descendant of `ec1cac4`, same server transport, changes hold widget/tests |
| Alpha 8 UI/GPS | `caa15040db7a2af05ff0116a49527acb40efc423` | Latest independent local Alpha 8 source; not on top of `5a88c26` |
| Backend/admin | `17e2cf00ef6ed7c15dc872757f6031b57ef839f2` | Readiness plan and updated schema, not deployed |

Alpha 8's local `pubspec.yaml` says `1.0.0-alpha.8+4066`; `lib/config/app_build.dart`
says 4066 and Gradle uses Flutter's versionCode/versionName. The hold branch still says
4064. Both source branches have merge base `0d4b0b5`. Codex must integrate Alpha 8 on top
of the **verified** hold fix, keep foreground GPS, hold-only ordinary touch and accessible
activation, and pin a unique new candidate build number in both source constants
(>=4066, not reusing an already-used number; consider 4067 since Alpha 8 test 4066 exists).
Do not treat the two local pins as one candidate. B1/B2/M4 still need their separately
authorized work and B3's executable schema check must be repeated on the final frozen
candidate; this page supplies the client inventory and generator gaps.

**Evidence levels:** source reads, not runtime assertions; local Git + Python scan only.
AGY's returned QA evidence was reported to Klaud as Alpha 8 1030 passes / two map-fallback
skips, two analyzer infos and a reproduced sheet jump; SOS 79 passes / four test-teardown
failures (analyzer clean). Those receipts are owned by the QA workstream, not rerun or
independently adjudicated here. Do not treat either as green or assume integration
succeeds. No source branch push or merge here. The backend plan reports earlier synthetic
database passes; none are a live-schema guarantee.

### Reproducible literal scan

Read and executed the exact `scripts/contract_rpcs.py` scan logic at backend pin above,
against the Git objects; only the file reader was batch-optimized for the local read-only
scan. Counts are distinct literal RPC names, table names, explicit (table,column) checks.
No SQL was executed.

| Input revision | Mobile RPC / tables / columns | Mobile total | Generator total (mobile + that revision's admin) |
|---|---:|---:|---:|
| `d6128ac` | 23 / 7 / 20 | 50 | 172 |
| `ec1cac4` | 29 / 8 / 39 | 76 | 210 |
| `5a88c26` | 29 / 8 / 39 | 76 | 210 |
| `caa1504` | 29 / 8 / 39 | 76 | 210 |
| Back-end/admin `17e2cf0` | 29 / 8 / 39 | 76 | 217 |

The mobile inventories (names AND literal keys, tables and selected columns) of the last
four rows are identical by static scan. This is evidence of a stable literal interface,
not behavior/equivalence, not proof that an integration will preserve it. New literal RPCs
versus 4063: `answer_report`, `average_rating`, `block_trip_counterpart`,
`driver_earnings_summary`, `reports_about_me`, `submit_driver_document`; no earlier
literal name dropped. The final integrated revision with latest admin would be expected
to generate 217 literal checks **if** the interface stays the same. Use actual frozen
commit, not this expected count.

To regenerate on a read-only checkout of the backend tooling, with the final commit
available locally:

```sh
python scripts/contract_rpcs.py --rev <frozen-integrated-sha> --out /path/to/123-candidate.sql
python scripts/contract_rpcs.py --rev d6128acb4476804f7c0e3692882bb45ca69ab5bc --out /path/to/123-4063.sql
```

Claude should review the diff and regenerate tracked test 123 on the approved integration
lane, execute on synthetic updated schema, execute the baseline after each migration,
then add the blind-spot coverage below. Do not use an existing passing 217 count as a
substitute for proving the final SHA. The generator checks existence of an overload
with supplied argument names and authenticated EXECUTE, any authenticated table SELECT,
named columns' SELECT. It does not execute the call, establish matching argument SQL
types/defaults, returns, valid caller/row scope, parameter nullability, auth role versus
RLS, or successful service/transport behavior.

## 2. Mobile RPC inventory (public schema, authenticated unless stated)

All names below were resolved in source at `caa1504` and `5a88c26` from
`apps/mobile/lib`. Line numbers are Alpha 8 pin, except hold/after-trip where labeled.
Keys are named JSON RPC arguments, not positional call order.

| Literal RPC | JSON argument keys (exact names) | Client source / consumed result |
|---|---|---|
| `get_mobile_settings` | none | `app/mobile_settings.dart:53-73`; object; anon as well as authenticated (initial launch) |
| `abandon_unverified_registration` | none | `data/remote/supabase_auth_repository.dart:553`; completion |
| `otp_resend_status` | `p_phone` | `features/auth/verify_phone_screen.dart:63`; JSON object with numeric `wait_seconds, sends_left` (:69-70) |
| `record_otp_send` | `p_phone` | auth repository :463; completion |
| `submit_fare_class_claim` | `p_class, p_id_photo_path` | auth repository :609; claim row |
| `register_push_token` | `p_fcm_token, p_platform` | `data/remote/push/push_notification_service.dart:192`; completion, Android platform |
| `unregister_push_token` | `p_fcm_token` | push service :182; best-effort before sign-out |
| `request_ride` | `p_pickup_lat, p_pickup_lng, p_destination_lat, p_destination_lng, p_pickup_label, p_destination_label, p_idempotency_key, p_passenger_count, p_expected_app_fare` | `data/remote/supabase_ride_repository.dart:609-622`; trip row |
| `retry_dispatch` | `p_trip_id` | ride repository :647; trip row |
| `set_driver_availability` | `p_online, p_lat, p_lng` | ride repository :672,1282; valid availability row when switching, heartbeat completion |
| `cancel_ride_as_driver` | `p_trip_id, p_reason` | ride repository :715; trip row |
| `publish_driver_location` | `p_trip_id, p_lat, p_lng, p_accuracy_meters` | ride repository :1292; accepted call renews publishing lease |
| `rider_reached_destination` | `p_trip_id, p_lat, p_lng, p_accuracy_meters` | ride repository :970; trip row |
| `driver_earnings_summary` | `p_day_start, p_day_end` | ride repository :784; first row list: numeric `today_centavos, today_trips, total_centavos, total_trips` |
| `trip_counterpart_avatar_path` | `p_trip_id` | ride repository :426 and chat repository :250; nullable string |
| `trip_counterpart_phone` | `p_trip_id` | ride repository :874; nullable string |
| `create_ride_share_link` | `p_trip_id` | ride repository :892; token string |
| `revoke_ride_share_link` | `p_trip_id` | ride repository :910; completion |
| `create_sos_report` | `p_trip_id, p_reason, p_lat, p_lng, p_accuracy_meters, p_idempotency_key` | ride repository :1391; hold pin :1263; success/failure, GPS nullable; no new argument for after-trip |
| `create_complaint` | `p_trip_id, p_category, p_description, p_idempotency_key` | ride repository :1417; completion |
| `block_trip_counterpart` | `p_trip_id` | ride repository :1430; completion |
| `submit_trip_rating` | `p_trip_id, p_stars, p_comment` | ride repository :1438; completion |
| `report_trip_chat` | `p_trip_id, p_reason, p_consent` | ride repository :1451; completion, explicit consent |
| `send_trip_message` | `p_trip_id, p_body` | `data/remote/supabase_chat_repository.dart:413`; row id and created_at, map or list |
| `send_trip_voice_message` | `p_trip_id, p_message_id, p_duration_ms` | `data/remote/supabase_voice_notes.dart:47-60`; voice row, map or singleton list |
| `submit_driver_document` | `p_document_type, p_storage_path, p_expires_on` | `data/remote/supabase_driver_documents_repository.dart:184-192`; completion |
| `average_rating` | `p_trip_id` | `data/repositories/account_rules_repository.dart:63-70`; list, nullable average + numeric total; null trip for self |
| `reports_about_me` | none | account rules repository :77; list of own report summaries |
| `answer_report` | `p_complaint_id, p_statement` | account rules repository :83; completion |

### Dynamic RPCs — answer to Claude's runtime-name question

`supabase_ride_repository.dart:704-707,913-922,991-1005` passes a name variable to
`_client.rpc(name, params: {'p_trip_id': tripId})`. The exact finite caller set is the same
on 4063, hold and Alpha 8, as verified by searching all `_tripAction(` call sites:

```text
accept_ride            (p_trip_id)
decline_ride           (p_trip_id)
expire_ride            (p_trip_id)
cancel_ride            (p_trip_id)
mark_arrived           (p_trip_id)
start_trip             (p_trip_id)
complete_trip          (p_trip_id)
rider_confirm_pickup   (p_trip_id)
rider_request_stop     (p_trip_id)
rider_cancel_stop      (p_trip_id)
```

Each takes `p_trip_id uuid` and returns a trip row used by `_applyTrip`; the generator
does **not** detect these ten. Search of mobile Dart RPC call sites found no other
nonliteral RPC name. Backend source definitions/grants are present in
`20260825133421_live_connected_vertical_slice.sql`,
`20260825170000_live_connected_remote_reconciliation.sql`,
`20260928140000_null_safe_trip_participant_checks.sql`,
`20260928060000_decline_is_not_a_cancellation.sql`,
`20261014120000_trip_step_proximity.sql`, and
`20261014130000_rider_cancel_stop.sql`.
Add explicit pgTAP checks for all ten with actual signature/argument and authenticated
EXECUTE (including unauthorized/other-party refusal in role-specific tests).
Thus the **direct mobile RPC inventory is 39 names** (29 literal + 10 runtime).
Do not assume dynamic calls are protected merely because their SQL definitions exist.

## 3. Rows, filters and Realtime

Table read set from scanner: `driver_availability`, `driver_documents`,
`driver_profiles`, `fare_class_claims`, `personal_blocks`, `profiles`,
`trip_messages`, `trips` (all public schema). In addition `toda_zones(name)` is an
embedded relation and must be readable through the driver profile relationship. RLS
must be the authority; an explicit app owner filter never replaces it.

| Relation | Keys/columns the app needs | Operations / evidence (Alpha 8 pin) |
|---|---|---|
| `profiles` | `id, role, display_name, is_internal_tester, phone_verified_at, phone_reverify_since, email_confirmed_at, avatar_path, fare_class, status` | Own SELECT via auth repository :125-131, email confirmation repository :44, driver-doc repository :58. Own UPDATE only `display_name` (:536) and `avatar_path` (:689); no direct status, phone verification, role or fare changes. |
| `driver_profiles` + embedded `toda_zones(name)` | `id, body_number, plate_number, license_expires_on, verification_status, rejection_reason`; relation's `name` | Own SELECT auth repository :257 and driver-doc repository :51-58. |
| `driver_documents` | `id, driver_id, document_type, status, rejection_reason, expires_on, created_at, storage_path` | Own SELECT, sort created_at; dynamically composed projection (driver-doc repository :27-42), separately lookup storage_path :102-106. No client direct update/insert; use submit RPC. |
| `fare_class_claims` | `id, profile_id, requested_class, status, created_at, rejection_reason` | Own SELECT most recent by created_at, `select()` (auth repo :632-638; `domain/models/fare_class_claim.dart:53-60`). Submit via RPC. |
| `personal_blocks` | `blocked_id, blocked_name, created_at`; owner scope enforced by RLS | SELECT ordered by created_at; DELETE by blocked_id then returning `blocked_id` (account rules repo :93-109). Exactly one returned row is required for confirmation, no fake success. |
| `trip_messages` | `id, trip_id, sender_id, body, created_at, voice_path, voice_duration_ms` | Active `stream(primaryKey:['id']).eq('trip_id', id).order('created_at')` (chat repo :150-156); history `select().inFilter('trip_id',...).order('created_at').order('id').range(...)` (:193-199); response parser :289-301; signed voice playback SELECT `voice_path` for authorized message (:69-79, voice repo). Send via RPC. |
| `driver_availability` | `driver_id, is_online, latitude, longitude, last_seen_at, updated_at` | `stream(primaryKey:['driver_id']).eq('driver_id',driverId)` for driver's own row or current assigned counterpart subject to server policy (ride repo :521-562). No direct client write; availability/location RPCs. |
| `trips` | Owner keys, status, full-row feed fields, explicit history projection below | `stream(primaryKey:['id']).eq(ownerColumn, _userId).order('updated_at', ascending:false).limit(50)` with `ownerColumn = driver_id or rider_id` (ride repo :181-200); receipt, chat history, trip history explicit SELECT (:813-866). Trip state/price transitions are RPC-only. |

Trip history explicit projection `tripSummaryColumns` (ride repo :765-769):
`id,status,rider_id,driver_id,requested_at,completed_at,pickup_label,destination_label,
final_fare,fare_estimate,system_fee,service_supplement,base_trip_fare,pickup_fare,
pickup_distance_m,receipt_ref,ride_type,payment_method`.
Chat history adds `rider_display_name,driver_display_name,toda_name`, filters by active
status or completed_at cutoff (30 days), orders by requested_at/id, limits 1,000 rows.
Trip-history list pages by requested_at/id, 30 rows per page; receipt query by id + owner.
None is the full realtime contract.

Trip full-row feed also reads `updated_at, rider_display_name, driver_display_name,
toda_name, pickup_lat,pickup_lng,destination_lat,destination_lng, completion_available_at, accept_by,
rider_confirmed_pickup_at,rider_requested_stop_at, accepted_at, passenger_count,
fare_class_at_booking, app_fare_version` (ride repo :294-414, :458-518; coordinate
names constructed from prefix). `accept_by` is the nullable server offer deadline used in searching/driver screens. The trips list also reads an optional display alias `passenger_name` with a generic Passenger fallback (`features/trips/trips_screen.dart:255`); not a required schema column or direct SELECT. Other screens use offer/fare/status timestamps directly;
read row consumers again at final freeze, including history and receipt. Trip id and
status must remain valid strings; money numeric pesos converted to integer centavos by
app, nullable coordinates/dates treated as unavailable. Authenticated valid ISO-8601 UTC
timestamp strings parse on device. Current status enum has
`requested, searching_driver, driver_assigned, accepted, driver_en_route, arrived,
in_progress, emergency_reported, completed, cancelled_by_rider, cancelled_by_driver,
no_driver_available` (ride repo :138-168).

**After-trip addition:** `trips.ended_at` (nullable timestamptz, serialized with UTC offset),
`id, status, driver_id, rider_id` consumed from full rows by hold pin
`domain/models/ended_trip.dart:12-27` and `features/trip/after_trip_sos.dart:27-57`.
Require both parties nonempty and terminal status completed or either participant
cancelled; no `ended_at` for old transactions means no after-trip action. Server stamps
this once; do not infer from updated_at/completed_at. The hold branch's window is
10 minutes calculated from the trusted ride clock; the **server** owns eligibility.
Test direct SELECT and actual realtime transition, not just column existence. Server
source adds stamp in `20261229130000_sos_after_trip.sql`; test 131 checks participant
visibility but hosted realtime delivery remains pending (per release plan M5).
The table subscription uses `supabase_realtime` publication for trips,
driver_availability, trip_messages; backend source adds them in
`20260825170000_live_connected_remote_reconciliation.sql:683-708` if publication exists.
A local database without that publication is not hosted realtime proof.

The literal generator sees 39 selected columns but **misses** `ended_at`, full-stream
payloads/columns, `select()`, driver-doc dynamic `select(columns)`, embedded
`toda_zones(name)`, some variable projections/filters/order fields, `select(*)`, direct
UPDATE and DELETE rights, RLS participant visibility, pagination and realtime ordering.
Test all actual filtered/returned fields and legitimate caller access, not broad grants.
In particular, preserve owner UPDATE for display_name/avatar_path, and own unblock DELETE
+ returning confirmation, while denying unrelated rows and unauthorized columns/mutations.

## 4. Edge, auth, Storage and external service contract

The two literal SDK invocations and one conditional HTTP invocation are missing from 123.
Function name, request/response and auth model (values of keys, user data, URLs and
credentials intentionally not included):

- `send-email-confirmation` — signed-in SDK `functions.invoke` without custom body
  (`supabase_email_confirmation_repository.dart:23-29`); success/429 structured error;
  afterwards own `profiles.email_confirmed_at` poll. Hosted auth/mailer test needed.
- `account-deletion` — SDK invoke JSON `identifier, password` from user's session/UI,
  `features/profile/delete_account_screen.dart:23-50`; server reauthenticates, 401 is
  wrong password, other error object `error` is surfaced. Backend B4 uses existing refusal
  path during after-trip window (55000 internally) — verify Edge translation/user-facing
  refusal and nondeletion until window ends. Same Edge Function serves web flow; keep
  documented backend auth behavior. Never exercise real account deletion here.
- `place-search` — optional LocationIQ-configured build,
  `data/remote/location_iq_geocoding_repository.dart:43,102-119`,
  `data/providers/repository_providers.dart:300-310`; authenticated HTTP POST to
  configured Supabase project `/functions/v1/place-search`, body `q`, session bearer
  and configured client API-key header. Result JSON list, `lat,lon,place_id,display_name`
  and optional `display_place,display_address` fields, 401/403 auth failure, 429/5xx busy; pin can
  still be placed, no automatic alternate search provider on this lane. The Edge
  function calls server-side `consume_place_search()` as caller (not a direct mobile RPC;
  add hosted test and execute/signature check); migration
  `20261005090000_place_search_budget.sql`. No provider secret read needed.

Supabase Auth SDK in auth repository :273-511,567 uses password sign-in, sign-up, email
password-reset, password/email/phone update, phone-change OTP verify, sign-out/session
restore. OTP resend and phone-change throttles remain server-owned. Mobile settings is
available signed out (anon) as well as signed in; test `get_mobile_settings()` JSON:
`min_mobile_build` int, `routing`, `search` strings, `pickup_free_m`,
`pickup_charge_max_m` ints, `app_fare_enabled` bool (mobile settings :53-73). Existing
values retained when offline/missing; not evidence of backend capability. Do not raise
min_mobile_build until rollout gate. Google/MapTiler/openrouteservice are optional
external service lanes controlled by config; test using mock/synthetic keys, no paid
requests. See readiness/runbook for staging's FCM dispatch configuration; mobile does
not invoke `dispatch_fcm` directly. Register/unregister calls above, FCM messages
and reconnect need real hosted/phone checks; verify old app compatibility and no push
to production from rehearsal.

| Storage bucket (exact name) | Client operation and visibility requirement |
|---|---|
| `profile-photos` | Own photo upload and own signed URL (7 days, auth repo :244-249,669); trip counterpart path from authorized RPC then 3600s signed URL (ride repo :426-438; chat repo :250-260). No public bucket or arbitrary other-user file access. |
| `discount-eligibility-ids` | Own eligibility ID image upload (auth repo :590-592), its returned path used by submit_fare_class_claim; private. No general public/other-account reads. |
| `driver-documents` | Own document upload, bounded 10 MiB, declared PNG/JPEG/WebP/PDF in repository, MIME checked, path via submit RPC; read current authorized path id + driver_id then 300s signed URL and fetch. Existing phone picker behavior must be verified separately; repository accepting PDF does not prove picker. |
| `trip-voice-notes` | Dynamic `bucket` constant :10 in voice repo; member upload max 1 MB, <=60 sec, `audio/mp4`, stable message id for retries incl duplicate upload handling; signed download 60s after current row authorization, no signed URL persistence. |

Bucket names include hyphens (deliberately excluded from literal generator) or variable
names. Verify actual bucket policy/metadata, path/owner scoping, signed URL expiry, MIME/
limits, replacement/cleanup lifecycle, and positive and negative operations on hosted
synthetic accounts. Tests `75_profile_photos`, `98_trip_voice_notes`,
`110_driver_document_self_upload`, `114_document_expiry_dates`,
`122_replaced_document_cleanup` provide server-side evidence lanes, not a substitute for
hosted Storage calls. No broad grants to make a contract test green.

## 5. SOS, GPS and old-server behavioral boundary

- **SOS after-trip hold pin `5a88c26`:** same `create_sos_report` RPC and JSON keys as
  4063/Alpha 8; no new client RPC or direct report write. Reason and separate explicit
  confirmation remain required; ordinary touch must hold three seconds and assistive
  activation can open choices without hold (the Alpha 8 integration must preserve both).
  Current source in `sos_hold_button.dart`, actual role widget tests not green yet.
  `supabase_ride_repository.dart:1199-1282` scopes idempotency key to exact session/trip/
  reason, reserves only as send begins, waits <=4 seconds for optional GPS and sends
  with nullable coordinates if unavailable, timeout 20s. Lost reply reuses same key
  even after window closes, not a newly generated report; 22023/42501 are definitive
  refusals, clear pending key; other timeout/network failures are unconfirmed. No
  cross-account/different trip reuse; key state is in-memory, not process-death proof.
  In `sos_hold_button.dart:468-514` `22023`/ `42501` show **Safety report not sent**
  and **If you are in danger now, call 911.** Unknown/timeout result is **Delivery not
  confirmed**, not falsely sent. M4 requires final candidate refusal test even if this
  behavior was found in the separate hold pin; e.g. report choices opened before server
  deadline, server refuses after it or after window disabled, both roles. No automatic
  emergency dispatch by the client from a tap/semantic action.
- **Server authority:** `20261229130000_sos_after_trip.sql` accepts active report or
  assigned participant after terminal trip inside server-owned interval, one after-trip
  report per participant, idempotent replay of saved report same actor/trip/key;
  `20261229140000_deletion_waits_for_sos_window.sql` retains eligibility during window.
  Older server/older completed rows have no ended_at and client after-trip action
  remains hidden; open sheet when trip ends or shortened server window may still be
  refused and must say not sent + 911. UI uses its fixed 10 minutes, so backend change
  to zero/shorten cannot be inferred from display. No new send after local expiry;
  retry of uncertain prior report still goes through server. Test 128/129/131,
  hosted matrix T1-T5,O1-O4,R1-R7,C1-C4 from readiness plan.
- **Time:** `RideTimeClient` (both pins) obtains ride clock offset from successful,
  noncached (<4s latency) same-project HTTPS REST response Date, no new time RPC;
  if unavailable after-trip action stays hidden. Test correct Date and drift with
  earlier/later phone clocks, resume and a missing/invalid/cache-aged header;
  the server remains authoritative.
- **Alpha 8 GPS**: `RideTimeClient` :66-99 identifies GET select(*) trips /
  driver_availability full-row snapshots and POST publish_driver_location /
  set_driver_availability / rider_reached_destination, bounds transport to 15s;
  abort stalled job before releasing single publisher slot, do not resend old
  coordinate here. Existing REST SDK transport, no new Kotlin Supabase endpoint.
  Foreground tracking uses same authenticated publisher; valid acknowledged trip
  location renews a 15-minute native lease; definite rejection
  (`42501,22023,P0002,PGRST301,PGRST302,PGRST303`) stops it
  (ride repo :1315-1323), idle 42501 goes offline. Driver readiness must not be falsely
  reported when server rejects availability. Preserve this behavior across integration;
  verify older app still works on new schema, full new candidate recovery, GPS stop on
  trip end/session loss, API timeout/no stale write, physical lock/swipe and OEM
  foreground constraints. Not proven by a SQL privilege scan.
- **Driver uploaded files**: old schema lacking `expires_on`
  (`42703` or `PGRST204` for that column specifically) triggers reduced SELECT
  and disables uploads, keeps existing record view; missing upload RPC is reported
  (`PGRST202`/`42883`), validation/refusal mapped to user-visible errors. No fake
  local success. Preserve backend expected optional expiry fields; check old server
  no-upload branch and updated server genuine submission. Account reports/blocking/
  earnings need actual server success; do not treat missing RPC as feature supported.
  Test old build 4063 against each database step; only updated schema supports full
  new contract. New candidate may degrade honestly; not an assertion of complete
  functionality on old/partial schema.

## 6. Required closure checks for Claude / Codex at freeze

1. After Joshua approves publication of verified hold and later Alpha 8 candidate,
   pin final commit/version; rerun literal generator for **both** candidate and 4063.
   Compare this inventory (29 literal + 10 dynamic, three Edge endpoints,
   four Storage buckets) with exact integrated code; update this document if changed.
2. For each literal/dynamic RPC verify exact argument *types*, nullability/defaults
   and returned shape, authenticated EXECUTE and role/participant policies with
   synthetic positive/negative calls. For `get_mobile_settings` specifically verify
   anon as well. Verify `consume_place_search()` and Edge contracts on the optional lane.
   Do not broaden RLS/privileges merely to satisfy existence tests. Backend source
   lists tests `40_rls_test.sql`, `45_profiles_privilege_test.sql`,
   `65_rpc_authorization_test.sql`, `91_trip_rules_test.sql`,
   `105_trip_step_proximity_test.sql`, `112_average_ratings_test.sql`,
   `115_driver_earnings_summary_test.sql`, and grants/no_default_grants.
3. Generate contract test 123 at frozen revision; supplement dynamic names,
   query/column blind spots, direct mutation permissions and caller visibility.
   Rehearse baseline at each migration and candidate at final schema, zero failures;
   no claim of current live compatibility. Hosted staging to prove Realtime,
   Auth, Edge, Storage, push/schedules and refusal outcomes still requires
   Joshua's separate approval. No live data or credentials.
4. Require mobile tests/analyzer and UI regression rerun at final pin, exact
   refusal test M4 and hold/assistive role tests zero failures, no unexplained skips.
   Explicitly verify both GPS path and after-trip SOS because Alpha 8 and hold are
   currently distinct. Backend release plan controls merge/deployment/rollback
   ordering; this contract does not authorize any of it.

For Claude: the finite runtime RPC list and conditional Edge `place-search` above
are the requested B3 answers. Do not infer from generator that 10 runtime ride RPCs,
dynamic document columns, full realtime row access or Edge/Storage are absent on
server; their separate executable checks simply remain required. The literal count
alone cannot close B3 until tested on final pinned schema/client.
