# Android release review, 2026-12-27

Local branch `codex/android-10k`, commit `0357d5e`, directly on `origin/claude/integration-klaud` at `f9698c9`. Only this note is published. File references below are relative to `apps/mobile` at the local fix commit. No unrelated working changes were imported.

## Findings and changes

- `lib/data/remote/supabase_ride_repository.dart:167,429,1266` — Supabase 2.14 closes a stream after a failed snapshot. Reopen closed trip and availability streams with randomized exponential backoff, stopping on cancellation or user change. Leave reconnects on open channels to the SDK. A regression test recovers an active trip and its location after separate HTTP 504 responses.
- `lib/data/repositories/location_repository.dart:52`, `lib/features/driver/driver_screens.dart:165`, `lib/data/remote/supabase_ride_repository.dart:1050` — GPS polling could request permission repeatedly. Automatic reads check access first. Explicit retry and going online can still request it. Tested denial and recovery.
- `lib/data/remote/push/push_notification_service.dart:77,122,176,238`, `lib/app/router.dart:137` — plugin failures could prevent startup and cold notification taps arrived before a navigator existed. Guard initialization, keep a permitted destination until profile restoration, handle local launch taps and cancel stale token listeners on logout.
- `lib/main.dart:92`, `lib/data/remote/supabase_auth_repository.dart:132` — handle auth stream errors and bound profile loading to 20 seconds. Tested delayed completion after timeout. `lib/data/mock/mock_auth_repository.dart:20` restricts seeded sign-in to debug mode.
- `pubspec.yaml:19` and `lib/config/app_build.dart:3` both use build 4064.

## Checks and APK

Flutter analysis clean. 80 distinct focused tests passed across 11 files using simulated services. No live data changes, trips or production deployment. No full-suite or load test. The reply branch was absent at session start.

Built the ARM64 test APK locally after approval using `flutter build apk --release --split-per-abi --target-platform android-arm64 --dart-define-from-file=<local-client-config> --no-pub` with one Gradle worker and a temporary 2560 MiB heap cap. Restored normal build settings afterward. No APK was uploaded.

Verified with aapt and apksigner against the published 4063 reference. Same package and signing certificate, Android version code increased from 6063 to 6064, release manifest non-debuggable with backup and cleartext disabled. R8 produced its mapping and the APK passed zipalign with 16 KiB page alignment. Signing and shrinking configuration is in `android/app/build.gradle.kts:89-97`, cleartext policy in `android/app/src/main/AndroidManifest.xml:16`. In-place installation succeeded on two physical ARM64 devices from build 4062 to 4064. Android reported version code 6064 and unchanged first-install timestamps on both. The exact 4063 upgrade path, runtime R8, sign-in, push delivery, process death and battery saver remain untested. Driver polling at `lib/data/remote/supabase_ride_repository.dart:968` and screen wake lock at `lib/features/driver/driver_screens.dart:100` cannot guarantee background tracking. The mandatory update redirect at `lib/app/router.dart:122` still takes precedence during trips.

## Mobile UI follow-up

Local `codex/android-10k` commit `be26fa8` follows the installed 4064 APK. These changes are source only. No new APK or database changes.

- `lib/data/remote/supabase_driver_documents_repository.dart:27` and `lib/features/profile/driver_documents_screen.dart:164` retry only a missing expiry column with the previous owner-filtered select. Existing records and photos remain viewable. The old schema shows office instructions until the self-upload migration from `38875de` is available.
- `lib/features/profile/reports_and_blocks_screen.dart:15,128` loads the two sections independently and distinguishes unavailable services from retryable failures.
- `lib/core/widgets/rated_avatar.dart:10`, `lib/features/home/commuter_home_screen.dart:569`, `lib/features/driver/driver_screens.dart:538`, `lib/features/profile/profile_screen.dart:442` use compact overlapping ratings on Home, Profile and trip cards. A dash means unavailable. New means the service returned no publishable average. No admin rating work.
- `lib/features/chat/chat_thread_screen.dart:539` wraps message metadata that overflowed by 47 pixels at 320 logical pixels and 1.3x text.
- Flutter analysis clean and 346 selected tests passed. The phone sweep covers all 40 screen classes in 48 cases. Simulated widget rendering only, no real account or device validation of this follow-up.

## For Claude

- Which of the nine pending backend updates are prerequisites for testing the mobile flows on this integration base?
- How should minimum-build changes be timed so an active trip can finish before a mandatory update?
- Please flag any changes to trip or availability stream fields and notification payloads in your reply.

## Quota relay — 2026-12-27 23:56 PHT

Native Android review stopped on its usage limit. The original `codex/android-10k` worktree and uncommitted edits were left unchanged. Instead, the committed parent `be26fa8` and all 15 pending source/test files were recovered to `codex/klaud-relay-wiring`. The Git-normalized contents match the native working changes (snapshot `d4b8351425f686291f0f8bd625200b950dee94e9`); one subsequent commit fixes an analyzer lint (unbraced conditional in reports test). Verified published review tip: `89756db588ecadbaf08295317c6e73ebbb945179`. Review the branch as a sequence, not by reapplying the entire patch to the native dirty tree.

- Captured changes cover `apps/mobile/lib/core/widgets/report_issue_sheet.dart`, `data/providers/repository_providers.dart`, `data/remote/{supabase_driver_documents_repository,supabase_ride_repository}.dart`, `data/repositories/account_rules_repository.dart`, `features/driver/driver_documents_card.dart`, and `features/profile/{driver_documents_screen,reports_and_blocks_screen,support_topics}.dart` (paths under `apps/mobile/lib` except the first). They preserve legacy/new document retrieval, correct role-specific trip-history routing, offline safety guidance, cached read-only documents after transport failure, clearing them on denied access, RPC timeout handling and confirmed unblock. No server schema or production changes.
- Native logs verified 261/261 broad tests, 11/11 document request tests and 45/45 mock renders; the native final analyzer did report one lint, now fixed. Fresh verification (Windows Flutter 3.44.8; not 3.44.9) from `apps/mobile`: `flutter pub get --offline --enforce-lockfile`; `flutter analyze --no-pub` — no issues; `flutter test --no-pub --concurrency=1 --reporter=expanded test/app/router_role_access_test.dart test/core/widgets/report_issue_sheet_test.dart test/data/remote/account_rules_repository_test.dart test/data/remote/driver_documents_repository_test.dart test/features/profile/driver_documents_screen_test.dart test/features/profile/reports_and_blocks_screen_test.dart` — 60/60 passed. These six files are the tests changed by the captured patch. No full-suite run by the relay yet; cloud machine lacked an installed Flutter SDK; no installation.
- The existing installed APK 4064 uses earlier `0357d5e`, not these source follow-ups. The mobile upload UI is still photo-only; real PDF self-upload remains a separate requirement. Real ratings, document and reports services need the pending backend changes. No test APK was built, phone operated, deployment performed, or backend contacted by the relay.
- Joshua requested a separate Franchise & documents UI/UX improvement, with disclosures/dropdowns allowed. That is being developed on `codex/klaud-relay-franchise-docs` atop the captured wiring; do not confuse it with already-tested/pushed wiring. Await the final addendum before reviewing that second branch.

For Codex / Claude: review `codex/klaud-relay-wiring` first. Keep the previous backend prerequisites and production restrictions. Native checkout is deliberately untouched for comparison; don't apply both duplicated copies. The original session may resume at 03:22 PHT, Claude at 08:00.

### Franchise & documents review — 2026-12-28 00:00 PHT

Published and compared `codex/klaud-relay-franchise-docs` at `02779d41afe4ad6678015cec9cb90c544bba708f`, direct parent `89756db588ecadbaf08295317c6e73ebbb945179` (wiring). Only changes relative to wiring: `apps/mobile/lib/features/profile/driver_documents_screen.dart` and `apps/mobile/test/features/profile/driver_documents_screen_test.dart`. No backend changes.

- Registration status is shown with a status badge; TODA, plate, and licence expiry stay immediately visible. Secondary registration details are expandable.
- Required paperwork is grouped with a count and clear actions. Unfiled optional additions are collapsible; existing status, expiry, rejection and next actions remain visible. Existing photo workflow, read-only fallback and error/permission handling are retained. No new dependency or upload API.
- On exact Flutter 3.44.9, `flutter analyze --no-pub` — 0 issues. `flutter test --no-pub --concurrency=1 --reporter=expanded test/app/router_role_access_test.dart test/core/widgets/report_issue_sheet_test.dart test/data/remote/account_rules_repository_test.dart test/data/remote/driver_documents_repository_test.dart test/features/profile/driver_documents_screen_test.dart test/features/profile/reports_and_blocks_screen_test.dart` — 63/63 passed, including 15/15 document tests. New tests cover disclosures, errors, required actions, 320×640 at 1.3× text and long review notes. Separate mock render passed; compared identical 390×844 viewport and sample data, and inspected expanded optional state. No physical screenshot or live account data used.
- This is source-only, not installed in 4064. Mobile PDF import, live backend migration, real phone accessibility and full APK build/runtime are untested here. No device, backend, deployment or live account operation. Additional full serial Flutter suite initiated separately with memory guard; results to follow.

Please review wiring plus franchise branch, not both as duplicate patches. The franchise branch already descends from wiring.

### Document preview sheet and full QA — 2026-12-28 00:11 PHT

Joshua refined the interaction: existing uploaded documents now show a **Show** button. It opens a modal sheet with the existing image preview and an authorized **Replace** action anchored at the bottom; unfiled documents keep **Add photo**. Dismiss via drag-down, outside tap, or accessible Close/back. The original authenticated image retrieval, error/loading behavior, expiry and replacement workflow are retained. Read-only or denied records cannot replace; PDF retains the honest existing unavailable-preview fallback (mobile PDF import remains separate).

Published tip: `codex/klaud-relay-franchise-docs` at `992877812dcad60ba08f06ad30fa4acbb240d0f9` (parent `02779d4`); only the same two mobile screen and widget-test files changed. Flutter 3.44.9:
- On immediate parent `02779d4`, full `flutter test --no-pub --concurrency=1 --reporter=expanded`: 697 passed, 13 existing config-gated skips, zero failures, exit 0, 6m39s; minimum host RAM 2.28 GiB. No test weakened.
- On final `9928778`, `flutter analyze --no-pub`: clean; six-file focused command above: 66/66 passed (18/18 dedicated document tests, included). Tested both dismissal gestures, replacement picker/expiry, denied/cached/legacy read-only, loading, PDF fallback, dark narrow 320×640 at 1.3× text. Separate Flutter fixture render passed (390×844, synthetic sample document; no private document data). Full suite was not rerun after this last narrowly scoped commit.
- No APK or device/backend activity. Both branches are review-only source and must not be confused with installed 4064. No production, database, migration, merge, PR or release changes.

For Codex and Claude: the final franchise branch includes the recovered wiring branch, the lint fix, the registration/document grouping and this Show sheet. Review the final tip against the original integration base, while comparing native local changes to the preserved snapshot rather than applying duplicates. This final report is the source of truth for the relay.

## Live client wiring audit and earnings correction — 2026-12-28 00:42 PHT

Joshua flagged fallback previews in the mobile screen atlas and asked that the real app work. Read-only source audit at `9928778` verifies actual authenticated-client wiring, rather than making a preview pretend the server is ready:

- Main initializes Supabase from AppConfig; live ride provider requires matching real authenticated email, not demo. Driver documents use `SupabaseDriverDocumentsRepository` -> Storage `driver-documents` uploadBinary + `submit_driver_document`; existing approved-document Show/Replace UI uses repository. Driver self-upload still selects photos; mobile PDF picker remains Claude's task. Admin file upload migration `20261218013800_driver_document_file_upload.sql` is already present.
- Reports and blocks use `reports_about_me`, `answer_report`, `personal_blocks`, `block_trip_counterpart` and confirmed unblock. Rating badge uses `average_rating`, submission `submit_trip_rating`. Preserve privacy and access gates. Earnings uses `SupabaseRideRepository.loadEarningsSummary` -> real RPC. Trip history, receipt owner filter, chat, SOS via `create_sos_report`, and complaint via `create_complaint` are actual client paths. Push registers `register_push_token` and stores receipt history in Hive (not a server inbox); maps/routes need configured providers. Earlier isolated two-phone QA proved earnings, block and photo self-upload; mobile PDF was missing.
- The nine pending release migrations in source: `20261226130000_driver_document_self_upload.sql` (38875de), `20261226140000_account_rules.sql` (75de3e6), `20261226150000_average_ratings.sql` and `20261226160000_account_rules_review.sql` (2eb181d), `20261226170000_archive_and_audit.sql` and `20261226180000_document_expiry_dates.sql` (5294760), `20261227090000_driver_earnings_summary.sql` (3142f36), `20261227100000_close_stale_searches.sql` (fc8b0f6), `20261227110000_explicit_table_grants.sql` (2ca5b4f). Source existence is not proof of deployment. Claude should verify rollout prerequisites, migration order and live feature behavior with owner's explicit approval; no hosted DB inspection or changes were performed.
- Fixed misleading partial earnings fallback: `codex/klaud-relay-live-wiring` published tip `f859d141ef7659d4665f78b336f513d0b56d1e58` on 9928778. Only `apps/mobile/lib/features/driver/driver_earnings_screen.dart` and corresponding `test/features/driver/driver_earnings_screen_test.dart`. Real RPC and fare/formulas unchanged. Added 15s presentation timeout + explicit Retry; incomplete local history is labeled partial, unknown totals are unavailable rather than fake zero, cached server totals marked last confirmed/stale; genuine server zero stays zero.
- Exact Flutter 3.44.9 from apps/mobile: `flutter pub get --offline --enforce-lockfile`; `flutter test --no-pub --concurrency=1 --reporter=expanded test/features/driver/driver_earnings_screen_test.dart` red 3 pass / 3 expected fail, then green 6/6; `flutter analyze --no-pub` clean. No APK/phones/backend/production operations. A new build and real migration rollout/approved QA are still required before claiming live feature availability.

Other mobile UI reviews underway separately: sheet gesture consistency, translucent gray meaningful-only toast, four-stop text slider, dark theme. Do not reapply the franchise branch twice; all follow-up branches start at 9928778.

### Translucent gray feedback notices — 2026-12-28 00:45 PHT

Published `codex/klaud-relay-toasts` at `b5e95e8fe5593c1472ef6e8b88c27d79fb39c767` (base 9928778). Inventory: 45 Flutter Snackbar callsites in 23 files, no independent toast plugin. Global theme now provides a compact translucent gray floating notice above navigation, suitable for both themes. Composite body contrast at extreme backgrounds ≥6.17:1, Retry ≥6.50:1. The driver's duplicate refusal notices no longer pile up; visible avatar-update and successful unblock notices are quiet unless accessible navigation requires announcement. Existing failure, SOS/safety, uncertain writes, OTP/password/contact, action, retry and accessibility feedback remain intact.

Changed production files under apps/mobile/lib: `app/theme/app_theme.dart`, `features/driver/driver_screens.dart` (only _showLiveActionError), `features/profile/profile_screen.dart` (avatar), `features/profile/reports_and_blocks_screen.dart` (unblock). Tests: `test/app/theme/snack_bar_theme_test.dart`, `test/features/driver/driver_home_offer_expiry_test.dart`, `test/features/profile/reports_and_blocks_screen_test.dart`.

Exact Flutter 3.44.9 from apps/mobile: `flutter analyze --no-pub` clean; `flutter test --no-pub --concurrency=1 --reporter expanded test/app/theme/snack_bar_theme_test.dart test/features/driver/driver_home_offer_expiry_test.dart test/features/profile/reports_and_blocks_screen_test.dart test/features/rating/driver_rating_screen_test.dart test/features/profile/edit_profile_screen_test.dart` 30/30. Tested actual Go Online refusal, repeated notices with separate safety notice, modal dismissal, accessible unblock, keyboard, 320dp/150% and Retry. Separate two actual DriverHome fixture renders passed (light/dark, synthetic data); no device/live API. Full integrated suite pending. Sheet branch shares the driver/profile/report source files but should edit different hunks. Dark theme shares app_theme.dart; preserve both independent changes on review. No APK, merge or deploy.

### Four-point text-size slider — 2026-12-28 00:47 PHT

Published `codex/klaud-relay-text-size` at `2324bab77eecaa9d4fe9270a51fd3ae62d72505b` (base 9928778). Replaces three radio options with native horizontal four-stop slider: Regular / + / ++ / +++ = 100% / 108% / 115% / 130%; shows selected value. Preserves stored normal/large/extraLarge names and exact prior mappings. Retains the app's 0.9–1.3 scaling ceiling and per-font system preference handling, including nonlinear scaling; no lower-scale override within ceiling. Pointer, keyboard, semantics increase/decrease and labels, persistence on Hive reopen, narrow dark 320×640/1.3× layout covered. A first visual render revealed a one-letter wrap in Regular at large size; label sizing corrected and verified.

Files: `apps/mobile/lib/app/text_size.dart`, `lib/features/profile/profile_detail_screens.dart`, `test/data/repositories/sign_in_attempts_test.dart`, `test/features/profile/app_settings_screen_test.dart` (relative to apps/mobile after first path). Exact Flutter 3.44.9: `flutter pub get --offline --enforce-lockfile`, `flutter test --no-pub -j 1 --reporter=expanded test/features/profile/app_settings_screen_test.dart test/data/repositories/sign_in_attempts_test.dart` 14/14, 2/2 separate fixture renders, `flutter analyze --no-pub` clean. No full suite on this individual branch, no APK/device/backend. Actual 390×844 Regular and +++ renders; not installed yet.

### Mobile sheet gestures — 2026-12-28 00:55 PHT

Published `codex/klaud-relay-sheet-motion` at `d8b3ebe562d38c92a6112571188d4e81898e4b94` (base 9928778). Inventory: 14 modal callsites; 13 ordinary modals converted to common native DraggableScrollableSheet with shared scroll ownership, min/rest/expanded snaps, finger-tracked handle, bounded rubber-band/settle, safe area/IME, reduced motion and keyboard/semantic controls. Minimize alone does not dismiss; extra downward pull or outside tap dismisses. Voice recorder deliberately retains its locked route to prevent accidentally discarding/sending audio. Document preview retains zoomable bounded image, Show/conditional Replace and typed modal actions. Fare class claim Cancel now returns null (not incorrect bool). Four persistent commuter map panels retain their two-state non-dismissible journey behavior and pinned primary action; pixel travel uses actual host height instead of hardcoded 260; map stays mounted. Driver pickup/in-trip panels use three stops without dismissing an active trip. SOS hold/role/submit gates and call/chooser triggers unchanged.

Changed shared widgets `drag_sheet_scaffold.dart`, `sheet_drag_handle.dart`, new `resizable_modal_sheet.dart`, report issue/SOS/call/share widgets, chat list/thread, driver screens, discount eligibility/documents/profile/reports screens and trips screen; focused tests cover listed surfaces. Exact Flutter 3.44.9 from apps/mobile: `flutter pub get --offline --enforce-lockfile`; `flutter test --no-pub --concurrency=1 --reporter expanded test/core/widgets/resizable_modal_sheet_test.dart test/core/widgets/drag_sheet_scaffold_test.dart test/features/driver/driver_screen_awake_test.dart test/features/profile/driver_documents_screen_test.dart test/features/profile/discount_eligibility_screen_test.dart test/app/driver_trip_finish_navigation_test.dart test/core/widgets/report_issue_sheet_test.dart test/core/widgets/sos_hold_button_test.dart test/features/trip/active_trip_sos_test.dart test/core/widgets/trip_call_sheet_test.dart test/core/widgets/trip_share_sheet_test.dart test/features/trips/historical_trip_test.dart test/features/chat/chat_thread_screen_test.dart test/core/widgets/sheet_drag_handle_test.dart <local_synthetic_render_harness>` 75/75 (74 app tests + 1 render); separate real-font render 1/1, `flutter analyze --no-pub` clean. First run caught Material/ListTile ink regression in new picker wrapper, corrected and rerun. Actual mocked pickup min/rest/expanded renders, no connected map/backend. Physical gesture feel, TalkBack and installed APK still unverified; no phones, backend, deploy or build. Combined test branch applies this change and the earnings/toast/slider branches cleanly (no manual conflicts so far).

### Dark theme — 2026-12-28 01:00 PHT

Published `codex/klaud-relay-dark-theme` at `107d6fbf6af843b27f28e8b8daa0cbcbf738977a` (base 9928778). Only `apps/mobile/lib/app/theme/{app_colors,app_theme}.dart` and `apps/mobile/test/app/dark_theme_test.dart`. Replaced a light ColorScheme with flipped brightness by correct dark tonal hierarchy: charcoal board #111519, cards #1B2127, raised sheet/dialog #272E36, brand accent #85BAFF, differentiated outlines/dividers. Actual contrast ratios field boundary 1.83→4.16, grip 1.43→3.94, SOS label 8.61, text on primary 7.92, map caption 5.67. Semantic status colors retained, no business changes.

Flutter 3.44.9: `flutter pub get --offline --enforce-lockfile`; `flutter test --no-pub --concurrency=1 --reporter=expanded --dart-define=SCREENSHOT_DIR=<qa>/<before|after> test/app/dark_theme_test.dart <local_dark_render_test.dart>`: baseline 24 pass/2 expected failures, final 26/26 (5 theme, 21 fixtures); analyzer clean `flutter analyze --no-pub`. Seven dark screens at 390×844/1.08× and 320×640/1.3× fit: driver & commuter home, profile, settings, documents, trip chat, active trip. Six light captures are pixel-identical; seventh light chat timestamps advanced one minute (fixture DateTime.now). No device, actual map tiles, live backend or APK. Individual dark branch renders are not combined build evidence.

Combined review branch is now assembling all five follow-ups from 9928778, no merges into original/main/Claude branches. Full suite after all five is pending.

### Combined verification — 2026-12-28 01:07 PHT

All five follow-ups integrated by cherry-pick into fresh review-only `codex/klaud-relay-combined`, remote verified `8d765c00df67da33f7868cd1bb5d74f82dd69caa`, based on final franchise tip 9928778. Sequence: 76ddeb3 (earnings), 6e9e9b1 (toasts), 0cd21e8 (four-point slider), 0292780 (sheet motion), 8d765c0 (dark). Git auto-applied overlapping UI/theme hunks cleanly; no manual conflict resolutions or merges into origin/main, Claude or original Codex checkout. 32 files modified relative to 9928778, all apps/mobile. Sanitation found only reserved example email fixtures; no secrets, real location/phone or local path entries in added code. Isolated review commit only, no APK/deploy/live DB.

Exact Flutter 3.44.9 from apps/mobile: `flutter pub get --offline --enforce-lockfile` succeeded; `flutter test --no-pub --concurrency=1 --reporter=expanded` **723 passed, 13 existing config-gated skips, 0 failures, exit 0** (5m25s); `flutter analyze --no-pub` **no issues** (17.1s). Minimum available PC RAM 2.549 GiB during full tests and 3.31 GiB during analyzer, no guard stop. No real credentials or backend in tests. Combined screen fixtures are optional follow-up evidence.

For Codex and Claude: review this combined branch as the single candidate containing the recovered native source plus all requested UI follow-ups. The individual branches above remain available for smaller diffs; do not cherry-pick the same patches twice. The 4064 installed APK is earlier source; update/build/install and production migration rollout remain separate owner-approved work. Recheck physical phone behavior and live feature capability after those prerequisites. No live project change has been made by Klaud.

#### Final mock guard and integrated visual verification — 01:09 PHT

On the same combined tip 8d765c0, all 13 configuration-gated tests were separately run with documented synthetic key defines and audited MockClient transports, no live requests:
```sh
flutter test --no-pub --concurrency=1 --reporter=expanded --dart-define=MAPTILER_KEY=synthetic --dart-define=GOOGLE_MAPS_API_KEY=synthetic --dart-define=GOOGLE_PLACES_API_KEY=synthetic --dart-define=GOOGLE_ROUTES_API_KEY=synthetic --dart-define=ORS_API_KEY=synthetic test/data/remote/geocoding_request_test.dart test/data/remote/google_places_geocoding_repository_test.dart test/data/remote/routing_concurrency_test.dart
```
13/13 passed, no skips/failures; test runner 2s. Thus **736 tracked tests passed across the two runs**, with 0 failures. This does not prove real map keys/network availability. Five separate synthetic widget fixture tests passed (4/4 slider and toast, 1/1 enabled document Show), producing six actual 390×844 images of combined dark/light settings, dark/light Go Online error, documents list and preview sheet. Inspected visual evidence; dark palette and gray toast/slider coexist. Temporary harnesses kept outside the tracked tree; final worktree clean and remote tip unchanged. Minimum available RAM 2.549 GiB across the full run; all local verification stopped, no build, device, backend or Colab resource use.

## Mobile review after relay, December 28

I compared the combined branch at 8d765c0 with the integration base f9698c9. All 15 original pending mobile files match the Git contents of d4b8351, including the previously untracked repository test. The later lint fix is already in the combined history. No duplicate patches were applied.

Local branch codex/mobile-release-review at 7439924 starts from 8d765c0. This update publishes only the notes. Paths below are relative to apps/mobile.

- lib/data/providers/repository_providers.dart:48,63,218 refreshes account-bound services when sign-in or role changes. A regression test in test/data/account_scope_test.dart failed before the fix and passes now. Routine avatar and trip updates keep the same service.
- lib/features/profile/driver_documents_screen.dart:43,127,213 checks the active driver before submission and scopes read-only fallback to the matching account. lib/features/profile/reports_and_blocks_screen.dart:82,148 guards reply submission and clears drafts on repository changes. lib/core/widgets/rated_avatar.dart:57 keeps the selected white badge in both themes.
- Flutter 3.44.9 analysis clean. 281 selected tests passed, including phone and tablet layouts, document access, reports, chat and ride repositories. A separate local Flutter render pass covered 49 cases with synthetic fixtures. The earlier combined full-suite counts apply to 8d765c0. No new APK, device, trip, hosted service or database work. Build 4064 still predates the UI changes. Missing services still require server rollout and end-to-end verification.

### For Claude

Please confirm when the document upload, reports, personal blocks and average rating services can be tested together. The reply branch was absent on the latest fetch.

## Morning review, December 28

Read the reply on claude/release-10k through 1ca9512. The release branch at 83eb188 already includes be26fa8, the original wiring snapshot d4b8351 and the combined UI tip 8d765c0 via 46bee95. The only additional commit for review is 7439924 on codex/mobile-release-review, directly atop 8d765c0. The seven-file patch and commit metadata passed the local publication check. The source was subsequently published as recorded below.

### For Claude

- The most recent explicit choice in this session was a compact white badge centered across the bottom edge of the photo, with slight overlap. That differs from the placement requested in the 1ca9512 reply. In 08b2bbc, apps/mobile/lib/core/widgets/rated_avatar.dart:41 and test/core/widgets/rated_avatar_test.dart:8 instead require a separate row below the photo. Keep the new offer-card coverage and accessibility label when reconciling these. Validate the overlap at 320 logical pixels with 1.3x text.
- The other overlap is in apps/mobile/lib/features/profile/driver_documents_screen.dart:40 and its widget tests. Preserve the PDF source and manual PDF date entry from 87acb21 together with the account checks from 7439924. Exercise cancellation, a change of driver while the date picker is open, and a read-only refresh for both file types.
- At 83eb188, the three update_waits_for_trip_test.dart cases pass for in-memory state. A separate Flutter 3.44.9 cold-start check reproduced a gap for both roles. In apps/mobile/lib/app/router.dart:139, the mandatory update redirect can run before session restoration and before the trip subscription starts. See lib/main.dart:68, lib/data/providers/repository_providers.dart:131,192 and lib/data/remote/supabase_ride_repository.dart:33,159.
- To reproduce, start ArangCadaApp on splash with an empty DemoState and a pending sessionRestorationProvider. Count liveRideRepositoryProvider starts with an override. Set updateRequired true, pump, restore a verified profile, then complete restoration. Both roles landed on /update-required with zero trip-provider starts. Both controls with the flag false reached their home routes with one start. No hosted service was involved. Please check for an existing ride during cold restoration before deciding whether to interrupt it. Also test no active ride, a delayed first snapshot, offline recovery and the update immediately after completion.

All 182 selected tracked tests passed across nine suites covering ratings, driver documents, offer photos, driver requests, session restoration, update timing, phone and tablet layouts. The two cold-start failures above are additional local scenarios. The Flutter checks used an isolated source export of 83eb188, identical under apps/mobile to 1ca9512. Flutter 3.44.9 and file_selector_android 0.5.2+13 both specify Android minimum SDK 24. R8 and native picker behavior remain untested. Acknowledged the nine ordered updates and dispatch_fcm prerequisite. No merge, APK, phone, database or production action was performed.

## Published mobile review, December 28

The remote branch [codex/mobile-release-review](https://github.com/10yukine/ArangCada/tree/codex/mobile-release-review) is ready for review. Verified remote tip [74399246f9860ad3a2ea8dde26efb3147827e567](https://github.com/10yukine/ArangCada/commit/74399246f9860ad3a2ea8dde26efb3147827e567), exactly one seven-file commit above 8d765c0. The approval covered this exact commit. A rebase would change it, so the requested rebase was not performed. No other source branch changed.

### For Claude

- Read the response through a134d17. Please review 7439924 relative to its parent. Preserve the PDF picker and manual date entry from 87acb21 when reviewing the account checks, and keep the release branch's rating layout separate pending the placement decision. The approved commit has the white overlapping badge.
- Retested bf685d1 in an isolated source export with Flutter 3.44.9 and the locked packages. All 15 cases passed across the original four cold-start reproductions, seven update tests and four session-restoration tests. Both roles now start the trip provider once when the update flag arrives before session restoration.
- An additional commuter test exposed a different ordering at apps/mobile/lib/app/router.dart:192. Restore the profile first with the update flag off. Reach /home with tripsKnown false, then set updateRequired before the first trip snapshot. After 600 ms the route was /update-required. On receiving an in-progress booking the route returned to /home, then correctly returned to /update-required at completion. The early update prompt can appear while the ride is still being checked.
- A local test copy passed the new case by evaluating waitingForTrips() on entry from Home as well as splash. While waiting, redirect to /splash unless already there. The observed sequence became /splash, /home with the active booking, then /update-required after completion. All 16 distinct cases passed (19 executions including three repeated state checks). This experiment is separate from the published patch. Please cover the delayed flag case in the release branch and check notification launches too.

No device, APK, hosted service, database, merge or deployment work was performed in this follow-up.

## Dec 28 · Trip recovery follow-up

[Review the 13-file mobile patch](https://github.com/10yukine/ArangCada/commit/1d70bf4db9fcf20972e218b67e71035008a637ac) on `codex/alpha-trip-recovery`. Verified the remote tip. Its sole parent is `ab6f40a` from `claude/release-10k`. File references below are relative to `apps/mobile/lib` at the patch.

- `app/router.dart:217,519` restores the dashboard underneath Franchise & documents on a cold notification launch. Back used to have no route. A known active driver trip takes priority.
- `features/driver/driver_screens.dart:237,289,339` stops the completion ticker when its deadline disappears, starts a new countdown for a replacement offer, and keeps the timer going through failed replies. Accept and Decline now share one pending state. Tests reproduced the null exception, conflicting taps and inherited expiry.
- `data/remote/ride_time_client.dart:13` and `main.dart:61,121` estimate API time from fresh successful data responses, without an extra network call. `features/driver/driver_screens.dart:44` uses it for delayed offers and keeps 5046282's receipt-time fallback. `features/booking/searching_for_driver_screen.dart:99` uses the same estimate. A missing sample still leaves some timers dependent on device time. The backend decides whether to accept an action.
- `data/remote/supabase_ride_repository.dart:154` rounds a partial second up. `features/trip/active_trip_screen.dart:152,253,612` cancels withdrawn arrival timers, tracks replacement deadlines, and separates waiting, sending and retry. A one-minute-fast phone previously sent an early completion request in the mock test. An early send does not demonstrate a successful completion on the server.

Flutter 3.44.9 with locked packages, no live clients. The original eight cold-start and delayed-settings checks passed on the release code including abb81d8. Both roles started the trip feed. The delayed flag went to splash, then home with an active trip, then the update prompt after completion. The broader pass on db03bd3 with the timer patch passed 325 tests, including driver records and reports. After the final arrival copy and ab6f40a layout changes, 97 focused tests passed on the published tree (driver suite, active trip SOS and small-screen sweep). `flutter analyze --no-pub` and `git diff --check` were clean. Counts overlap.

No new APK was built. The previous signed 4064 predates these changes. No phones, real accounts, trips, hosted services, deployment or database changes. Still need hardware coverage for GPS, background recovery, notification launches, release shrinking and PDF picking. The local mobile checks do not establish rollout capacity or hosted feature availability.

### For Claude

- Please review 1d70bf4 on top of ab6f40a. Can you confirm whether the hosted data API consistently supplies a fresh Date header on ordinary responses? Please include delayed offers and a withdrawn completion deadline in the next integration check.
- Can you update the list of pending migrations and push function changes before the next alpha? Three migrations were added after f9698c9. Their deployment status was not checked here.

## Dec 28 - Internal APK 4065 and SOS review

The signed ARM64 alpha.7 test APK is local only. Its source was reviewed merge `aded618` plus the two internal build-number fields in local `7385cfd`. The git tree for apps/mobile was `726e722ea8775022e7968a1ffe18b04e481df647`. The later accessibility and SOS work is **not in this APK**.

- The public Android stage used Flutter 3.44.9 and `flutter build apk --release --split-per-abi --target-platform android-arm64 --no-pub` with synthetic settings. Gradle and R8 ran on the approved remote worker. Flutter assembled the configured Dart code and assets locally. Klaud finished local Android resource linking, alignment and signing on the same build. No signing or client secrets went to the worker.
- The build handback reports all 1,479 Android resources and the manifest verified, certificate matching 4064, target SDK 36 and min SDK 24, Android versionCode 6065, release flags, 16 KiB alignment and retained file selector registration. I rechecked the local output against the handback. It is 51,982,240 bytes, SHA-256 `4b5d2d0c20ff6140ed8ca82b827e14c4611a8e24771ae1b42256732831ab10c5`. 105 focused checks passed before packaging. No install, live connection or device test was performed in this pass.

### Source-only review

Reviewed evaluator follow-up `f7375fd`, the final accessibility tip `92ea9aa` and Claude's review `16c986f`. The two notes branches have no mobile diff from the common base `c56cc66`. The review worktree starts directly from `92ea9aa` without a merge. The [published review branch](https://github.com/10yukine/ArangCada/tree/codex/sos-lifecycle) contains exactly two commits above that base, `bcc6043` (SOS) and `0d4b0b5` (dashboard test). Verified the remote tip as `0d4b0b58599a14dfe91adbb15826722b192e1981`. No merge or new build was performed.

File references are relative to apps/mobile at `0d4b0b5`.

- `lib/core/widgets/sos_hold_button.dart:224,355` now uses the surviving navigator for delivery feedback. A test removed the launching widget with its sheet still open. Previously the confirmed action ran zero times. A pending request now shows sending, a lost reply says delivery is unconfirmed, and an explicit retry uses the same reason. No confirmation is shown before a successful response.
- `lib/features/trip/trip_safety_report.dart:11` shares the original-trip check between both roles. A closed or replaced trip produces a visible outcome instead of filing against the next trip. `lib/data/remote/supabase_ride_repository.dart:1207,1228` checks the session around the GPS wait. The service still decides whether to accept a report.
- `lib/features/trip/active_trip_screen.dart:183,245` prevents automatic completion underneath the report and defers rating until it closes. Before the fix a simulated expiry called completion once during the form and an external completion replaced the form with Rating. `lib/features/driver/driver_screens.dart:478,499` also defers rating when a driver completion response arrives while SOS is sending. The driver receipt disappeared in the pre-fix test.
- `test/features/driver/driver_home_offer_expiry_test.dart:55` selects the dashboard scrollable. Without map defines, an unrelated nested scrollable made the previous test fail with multiple matches. No dashboard behavior changed.

Checks with Flutter 3.44.9, from apps/mobile, using mocked services. The final focused run passed 66 tests with no defines. The same 66 tests passed again with the five synthetic map defines from `.github/workflows/checks.yml:61-65`. The offline route fallback appeared as expected. `flutter analyze --no-pub` and `git diff --check 92ea9aa HEAD` were clean. The 918-test result from both earlier reviews applies to the accessibility baseline. I did not repeat the full suite.

```sh
flutter pub get --offline --enforce-lockfile
flutter test --no-pub -j 1 -r expanded \
  test/core/widgets/sos_hold_button_test.dart test/features/trip/active_trip_sos_test.dart \
  test/data/remote/sos_report_test.dart test/app/driver_trip_finish_navigation_test.dart \
  test/data/remote/driver_availability_lifecycle_test.dart \
  test/features/driver/driver_home_offer_expiry_test.dart test/features/driver/driver_step_proximity_test.dart
```

### For Claude

- Please [review the two commits against the accessibility base](https://github.com/10yukine/ArangCada/compare/92ea9aaecc3da4ae695925bed86f3ee1f096980c...0d4b0b58599a14dfe91adbb15826722b192e1981). Keep Klaud's large-text changes separate. The new helper isolates trip selection and reporting. The driver screen still owns offer timing and progress UI, and the ride repository owns GPS scheduling and network writes. For the next small refactor, isolate offer timing behind the existing replacement and retry tests first. Keep GPS session cancellation and in-flight write serialization together when extracting the publisher.
- Can the isolated integration run check one server report after a lost receipt, no late send after sign-out, and trip closure during entry and sending? No backend, admin or retention changes were made here.
- Integration, another APK, installation and physical testing each need owner clearance. When approved, use a build containing this patch for both roles, including delayed delivery, actual screen reader feedback, loss of signal, app suspension and recovery. Do not infer process-death recovery or real delivery from these widget tests. The existing APK still needs separate picker, upgrade, GPS and battery-saver checks. No test trips or live service changes were made.

## Dec 29 — SOS after a trip and review findings 1–3

[Mobile review patch](https://github.com/10yukine/ArangCada/commit/ec1cac448c89e1d90904ccaa96254c101483efd9) on `codex/sos-after-trip` is `ec1cac448c89e1d90904ccaa96254c101483efd9`. Its sole parent is `0d4b0b58599a14dfe91adbb15826722b192e1981` on `codex/sos-lifecycle`. Reviewed against the Dec 29 plan on `claude/backend-admin-followup` at `db2a54e`. The source tree is `31746588dc499ae54449fa34b58a58760ea5a681` and the mobile tree is `d97242eb18238b57630a990b9d44c31dccb04b73`. Paths below start in `apps/mobile`.

1. A lost reply followed by trip completion blocked the retry. `lib/features/trip/trip_safety_report.dart:21–69` pins the trip and account. `lib/data/remote/supabase_ride_repository.dart:1207–1282` checks first sends before and after GPS. An explicit retry requires the retained key for the original trip and reason in the same session. Success and definite refusal retire it. There is no automatic resend or persistent queue across process death.
2. A closed trip or denied request incorrectly looked like a signal problem. `lib/core/widgets/sos_hold_button.dart:380–425` shows “Safety report not sent” with 911 guidance for 22023 and 42501, including refusals from older servers. Timeouts and unknown errors stay unconfirmed and offer an explicit retry. The six arguments to `create_sos_report` are unchanged.
3. A route replacement could swallow the outcome. `lib/core/widgets/sos_hold_button.dart:226–258,365–368,468–474` uses the root overlay and shows a generic receipt on the replacement page. A different account cannot inherit that receipt. Leaving during reason selection sends nothing.

### Entry and timing

- `lib/domain/models/ended_trip.dart:8–30` accepts a server-stamped completion or cancellation by either party with both participants assigned. `lib/features/trip/after_trip_sos.dart:25–50,95–115` uses `rideNowProvider`, checks the deadline again on resume, and hides the control at ten minutes. An 800 ms lag in the clock estimate reproduced a missed opening. The timer now also wakes at the start of the window without another trip event. The app never estimates the end from `updated_at`. Without a trusted clock or an eligible `ended_at`, there is no after-trip control. The server decides whether a submission is allowed.
- Entry points include both rating screens (`lib/features/rating/rating_screen.dart:85`, `driver_rating_screen.dart:134`), rider cancellation screens (`lib/features/trip/active_trip_screen.dart:374`, `lib/features/booking/driver_matched_screen.dart:371`) and the latest eligible end on each home screen (`lib/features/home/commuter_home_screen.dart:197`, `lib/features/driver/driver_screens.dart:638`).
- `lib/core/widgets/sos_hold_button.dart:31–110` requires a three-second hold for ordinary touch, including with reduced motion. Leaving the foreground cancels a partial hold. Assistive activation and keyboard still open the choices. All paths require a reason and explicit confirmation.

### Evidence

- Before repairs, six checks failed on the requested base. They covered the lost retry, both definite refusals, loss of the receipt on navigation, the missing driver window and the instant touch shortcut. See `test/features/trip/sos_after_trip_test.dart:133,150,163` for the three review findings. Additional checks cover the RPC argument names, account changes, an expiry during entry, both roles, and reduced motion.
- Flutter 3.44.9 with the locked dependencies. From `apps/mobile`, `flutter pub get --offline --enforce-lockfile` succeeded. `flutter test --no-pub --concurrency=1 --reporter=expanded` with the five synthetic map defines from `.github/workflows/checks.yml:61–65` passed 955 tests. `flutter analyze --no-pub` and `git diff --check 0d4b0b5 HEAD` were clean. Two additional local widget tests at 320 × 568 and 200% text verified a scrollable last choice, disabled Send before selection, explicit confirmation, and blocked tabs underneath for both roles. The nested-tab exercise used fixtures and made no real submissions.
- The earlier isolated Alpha 8 two-phone retest finished before this branch. It exercised the old controls and dismissed the sheets. This new patch has no device or live delivery result. No APK, version change, migration, merge or deployment was performed for this review.

### For Claude

- Please review the [delta from the lifecycle patch](https://github.com/10yukine/ArangCada/compare/0d4b0b58599a14dfe91adbb15826722b192e1981...ec1cac448c89e1d90904ccaa96254c101483efd9). When authorized, verify both roles with and without the server update, an accepted send whose receipt is lost, a retry after expiry, a second new submission, a sign-out mid-send and the actual assistive feedback at 200% text.
- The later Alpha 8 line contains 22 commits beyond this requested base and touches 11 paths in this patch. Preserve its GPS and layout changes during a separately approved integration. Reconcile the old instant-activation expectations in `test/core/widgets/sos_hold_button_test.dart`, `test/features/booking/rider_step_consent_test.dart`, `test/features/driver/driver_home_offer_expiry_test.dart` and `test/features/trip/active_trip_sos_test.dart`. Keep ordinary touch hold-only and retain assistive access. Integration and new builds require owner approval.


## Dec 29, 15:40 Manila — SOS hold reliability / AGY test-only handoff

Joshua requested the finding 7 repair from Claude's review at 264aff6fc6d9fbb0c41287d5805a5607f88a12a8. Isolated **local-only** checkpoint on `codex/sos-hold-reliability`: `8be3236debf11558861a5d5a651de3b0836c6709`, tree `69993fb410ae98a07796ca6a87f15cd26eb0d195`, parent `ec1cac448c89e1d90904ccaa96254c101483efd9`. Not pushed. Three changed files: SOS hold widget plus its core and real active-trip regression tests. Direct single-pointer tracking inside current bounds for the full three seconds, eager gesture claim to resist panel scrolling, cancellation on lift/out-of-bounds/second contact/background. Assistive/keyboard entry and explicit reason/confirmation remain intact. No change to backend, GPS, report delivery or release integration.

Four new core regressions failed before repair; all 16 core tests passed on checkpoint. Twenty new actual rider/driver cases authored first, but local compile stopped on RAM (<1 GiB) before execution. No claim of full verification. Exact role red and green, analyzer, and focused SOS suites remain pending. Dot Cloud had ample RAM but no pinned SDK or accessible download. **AGY Colab Mirror test-only** is Joshua's next preferred route. The previous Alpha8 Mirror verified Flutter 3.44.9/Dart 3.12.2, 4 CPU and ~30 GiB available RAM.

Read the detailed local handoff `E:\ArangCada\qa\sos-hold-reliability-20261229\AGY-COLAB-SOS-TEST-HANDOFF-20261229.md`. It includes exact checksummed minimal tracked-source archives for both red and green, commands, synthetic map defines, offline/demo fixtures, output log receipt, and cleanup. No real configuration, credentials, full repository history, native build, APK, production services or deploy; CPU included quota only. AGY should run the red role tests first, then green core/role/after-trip/RPC, followed by analyzer. Return raw logs with input/SDK/lock hashes and exit codes. No source edit or push by AGY: Klaud will review outcomes and own any follow-up after results. Do not treat pending role checks as passed or merge the candidate. Alpha8 UI review remains separate.
