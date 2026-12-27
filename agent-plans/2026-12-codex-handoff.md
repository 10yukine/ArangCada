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
