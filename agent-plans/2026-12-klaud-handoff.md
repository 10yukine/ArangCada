# Klaud audit handoff — 2026-12-27 (Manila)

Review only. The implementation branches below are independent, not stacked. No PR, merge, deployment, database changes, branch deletion or edits to the owner's worktrees were made. No hosted Supabase project was used. Do not combine the branches automatically; review them independently and repeat integration tests on the combined result.

For ArangCada, fetched and read both plan documents from their respective branches using `git fetch origin` and the two requested `git show` commands. All four independent implementation branches start at `origin/claude/eval-6-dark-theme`, **ddfeee794a1b2e3b054c49bb0b4c3dca6c856e32**. Handoff base is `origin/claude/audit-plan`, **4fa8eda8a137760a0893d78b183b6d8668272681**. Small-repo branches start at their fetched `origin/main` commits and their own audit plans were read without merging.

## Branch index

| Repository (10yukine/) | Branch | Base | Verified remote head |
| --- | --- | --- | --- |
| ArangCada | klaud/dead-code | eval-6 above | 6c499b2c266ac95887a8075d9bec1ef5cad3f5c8 |
| ArangCada | klaud/admin-live-updates | eval-6 above | e3c19b6db16baa015fbef3662f9dc080424120dc |
| ArangCada | klaud/chat-streams | eval-6 above | a09da5b182f1f7122791997a57534d6bb3e19c0f |
| ArangCada | klaud/gps-loop | eval-6 above | 00b2157337b267775bde86421e9c5cb598b90ba0 |
| p2p-server-client-setup | klaud/audit-fixes | 2bb22c6f623e9c338cd17ebee63cdaac6f080cd1 | 623525c9048dbf4c32554b7f8f764a0a72b56c0e |
| pan-tilt-pd-vision-tracker | klaud/audit-fixes | c258a3cbfe5b6b411e5eeb37c385eb27125e78b0 | 3d4ed098d93493597aa5d6c15f6152481c6e793c |
| computer-vision-lab | klaud/audit-fixes | 614b7ee63e2540cc910c75262173971e3ccae300 | 5e3fd2c40a38c19ac4d346a591049637cc8a5a81 |
| focusguard-cv-benchmark | klaud/audit-fixes | 22df2f967e289b4e4d349af447245e384f7c4832 | 83d2dfe762ec3a63e4f55b81b1375dc6d40ccb72 |

Published refs in this table were checked with `git ls-remote --heads origin refs/heads/klaud/audit-fixes` for small repos and `git ls-remote --heads origin 'refs/heads/klaud/*'` for ArangCada.

## 1a. ArangCada local work (read-only, no branch)

The owner has an uncommitted admin driver-document upload implementation; none of that local source was copied, modified or pushed. Both versions detect file types from bytes, pass an explicit content type and cap uploads at 10 MiB. The local console adds a separate browser-native PDF/file picker, cancellation handling, broader format handling and download fallbacks. Eval-6 uses file_selector, photo preparation, upload retry/timeout and a broader driver self-service, expiry and review workflow. Corresponding upload migrations are semantically identical; do not apply a duplicate. The local document-review test has additional cases worth comparing. Two other local-only worktrees contain separate admin-review and wider cleanup proposals, not imported here. Compare individual UX/test changes before integration; do not replace entire shared files. No runtime or database tests in this read-only job.

## ArangCada test environment and commands

Isolated **Flutter 3.44.9**, framework 6b182d2c7585eba26d4edce0f97630effd256c33, Dart 3.12.2. Per-branch fully qualified SDK invocation resolved to this version. Run commands from the app directory listed per branch. All reported final `flutter analyze` and `flutter test` gates exited 0. The default suites retain their existing config-based test skips; separate runs exercise all of those tests using placeholder configuration and fake/mocked backends, not production credentials. The exact supplemental commands referred to below are:

**Admin guard tests**, from apps/admin_web:
~~~sh
flutter test --dart-define=SUPABASE_URL=http://127.0.0.1:1 --dart-define=SUPABASE_ANON_KEY=ci test/login_failure_test.dart
~~~

**Mobile guard tests**, from apps/mobile:
~~~sh
flutter test --dart-define=MAPTILER_KEY=ci --dart-define=ORS_API_KEY=ci --dart-define=GOOGLE_ROUTES_API_KEY=ci --dart-define=GOOGLE_PLACES_API_KEY=ci --dart-define=GOOGLE_MAPS_API_KEY=ci test/data/remote/geocoding_request_test.dart test/data/remote/google_places_geocoding_repository_test.dart test/data/remote/routing_concurrency_test.dart
~~~

All implementation commits also passed the applicable Git staged/working diff whitespace check (`git diff --cached --check` or `git diff --check`). No tests were weakened or deliberately skipped to pass.

## 1b. Dead code (plan 8)

Only these six paths changed:
- apps/admin_web/lib/screens/shared_widgets.dart
- apps/admin_web/lib/widgets.dart
- apps/admin_web/web/assets/og-banner.png (deleted)
- apps/mobile/lib/core/widgets/arang_ui.dart
- apps/mobile/lib/core/widgets/status_badge.dart (deleted)
- scripts/audit_and_clean_accounts.sql (deleted, never run)

Rechecked callers, imports, resource references, metadata and alternate names. The canonical apps/admin_web/web/og-banner.png and referenced assets in the other sites are unchanged. Branding source art, demo mode, pickup-leg code and all existing tests retained. Measured removal: 429 lines plus a 72,712-byte duplicate binary.

- Scratch structural test `python ../job1b-audit-check.py`: before edits 3 tests with 11 failing subtests/assertions for retained obsolete code; after edits 3/3 passed. This helper is not a repo file.
- apps/admin_web: `flutter analyze` no issues; `flutter test` 155 passed, 2 pre-existing skips; admin guard command above 2 passed, 0 skipped.
- apps/mobile: `flutter analyze` no issues; `flutter test` 602 passed, 13 pre-existing skips; mobile guard command above 13 passed, 0 skipped.
- Physical device and browser integration not tested.

## 1c. Admin live updates and reported chat (plan 3 and 5)

Only these paths under apps/admin_web changed:
- lib/admin_controller.dart
- lib/models.dart
- lib/supabase_admin_repository.dart
- lib/screens/safety_screen.dart
- test/admin_live_updates_test.dart (new)
- test/archive_and_audit_test.dart
- test/fast_sign_in_test.dart
- test/live_admin_models_test.dart
- test/page_reload_and_deep_link_test.dart
- test/sos_alert_test.dart
- test/support/admin_fixture.dart

Four commits: initial `03f84d4fda310215e2354946fc1d572c89e4d51a`; delayed-heartbeat follow-up `8300152360b2e00b342a846b10eaedf114e2cebf`; safety-recovery/freshness follow-up `7abb78aec891c02d39a0f501be0f04b5d4507589`; final verified head `e3c19b6db16baa015fbef3662f9dc080424120dc`. Availability updates coalesce by driver for one second, patch Driver and Ride together and reject older state; unknown drivers, changed zones and stale delivery recover from a snapshot. Key-only deletions clear pins. Other updates retain short debounce with a one-second maximum. SOS INSERT still notifies immediately and requests direct refresh; lib/sos_alert.dart and its independent 30-second recovery sweep are unchanged. Visible 60-second snapshots, focus/resubscribe and timestamp-based ride age replace heartbeat-driven full reloads; the follow-ups below retain a separate safety-only heartbeat read. Reported chats poll only the visible ID/timestamp window every 30 seconds and on focus; transcripts fetched when that window changes, not in background full snapshots.

From apps/admin_web:
- `flutter test --no-pub --reporter expanded test/admin_live_updates_test.dart`: initial red run 2 passed, 6 failed. 11 passed at 8300152, including stale rows, bounded debounce, SOS and resubscription.
- `flutter test --no-pub --reporter expanded --plain-name "a heartbeat fresh at commit but delayed on arrival uses a snapshot" test/admin_live_updates_test.dart`: 1 expected failure before the first follow-up fix, included in the green 8300152 suite.
- At 8300152: `flutter analyze`: no issues; `flutter test`: 166 passed, 2 pre-existing skips; admin guard command: 2 passed separately, 0 skipped.

**Historical measured local browser comparison at 8300152** (exact baseline eval-6 vs 8300152, before the later SOS timing follow-ups; real Flutter controller/repository, synthetic idle-driver events and local fake PostgREST endpoints, not hosted traffic). Real 10-minute windows:

| Synthetic idle drivers | 1 | 5 | 10 |
| --- | ---: | ---: | ---: |
| Heartbeats delivered per lane | 40 | 200 | 400 |
| Baseline REST/RPC request starts | 620 | 3,020 | 6,020 |
| 8300152 REST/RPC request starts | 160 | 160 | 160 |

Chrome DevTools starts matched individual local receipt/response counts (9,660 baseline and 480 at 8300152), all HTTP 200, no unaccounted requests within the drain window. Setup, static assets and maps excluded. In a local 30-second simulated outage, a missed synthetic SOS appeared after simulated resubscribe in 0.34s baseline / 0.30s at 8300152 (100ms observation interval). In a separate Safety test of the initial review commit, a new visible report appeared in 29.67s; 35.01s hidden made zero chat requests; a newly pending report appeared 0.15s after refocus. Transcript requests contained only newly needed IDs, and the next unchanged poll fetched none. No external browser requests or uncaught exceptions. These timings are fixture observations, not production guarantees.

Scratch-only browser harness commands (from job1c-bench, not checked in): `python chat_visibility.py`; `.\build.ps1 before`; `.\build.ps1 final`; `python measure.py --seconds 600 --outage 30 --final`. The harness, fixtures and receipts remain local and can be requested for review. Real Supabase WebSocket reconnect, production delivery timing, live authentication/data and a physical dispatcher/device were not exercised.

### Follow-ups: SOS recovery timing, map timestamp consistency, and independent read lanes

The review found that direct INSERT, recovery after reconnect, and the independent periodic sweep were not by themselves enough to establish the stricter heartbeat-recovery timing requirement. The follow-ups retain the previous heartbeat-driven safety recovery cadence (180ms debounce, maximum one second), reading the scoped safety list alone instead of the full console data. Direct INSERT alert and the independent 30-second host sweep are unchanged. The full snapshot and SOS-map freshness now use a consistent selected availability timestamp/coordinate pair, with RPC timestamp fallback when there is no availability row. Shared read sequencing and session guards preserve newer results and warning state; report IDs dedupe notifications from direct INSERT and reads, and an unchanged list avoids unnecessary redraws.

The intermediate commit 7abb78a changed only lib/admin_controller.dart, lib/models.dart, lib/supabase_admin_repository.dart and test/admin_live_updates_test.dart, test/archive_and_audit_test.dart, test/fast_sign_in_test.dart, test/page_reload_and_deep_link_test.dart, test/sos_alert_test.dart. The final e3c19b6 only changes lib/admin_controller.dart and test/admin_live_updates_test.dart further. Paths are under apps/admin_web, all already listed above. **lib/sos_alert.dart remains unchanged.** The final revision preserves two independent single-flight safety read lanes (heartbeat and periodic sweep), each with at most one queued refresh, so neither lane waits on a deliberately delayed request in the other. Direct notifications remain immediate.

Tests using isolated mocks and fake time, from apps/admin_web:
- Exact eval-6 scratch baseline, `flutter test --no-pub --reporter expanded test/local_sos_heartbeat_baseline_test.dart`: first 1 passed, extended baseline 2 passed. In both ordinary and held-periodic-response cases a synthetic report not delivered via the notification appeared at 4.180s (heartbeat at 4.000s); in the ordinary case it was absent at 4.179s. The scratch baseline test is not checked in.
- RED before production changes at 8300152: `flutter test --no-pub --reporter expanded test/admin_live_updates_test.dart`: 12 passed, 5 failed. Further RED with the same command: 19 passed, 1 failed; a separate `flutter test --no-pub --reporter expanded --plain-name "a full reload and delayed INSERT announce just once" test/admin_live_updates_test.dart`: 1 failed before repair. Coverage includes bounded heartbeat recovery, stale snapshot/results, request coalescing, consistent coordinates/timestamps and alert deduplication.
- Intermediate 7abb78a green: `flutter test --no-pub --reporter expanded test/admin_live_updates_test.dart test/sos_alert_test.dart`: 30 passed. `flutter analyze` no issues; `flutter test` 176 passed, 2 pre-existing skips; admin guard command above 2 passed, no skips.
- RED at 7abb78a: `flutter test --no-pub --reporter expanded --plain-name "a stalled periodic sweep cannot delay heartbeat SOS recovery" test/admin_live_updates_test.dart`: 1 expected failure.
- Final e3c19b6 green: `flutter test --no-pub --reporter expanded test/admin_live_updates_test.dart test/sos_alert_test.dart`: 32 passed (23 live-update and 9 SOS-host tests), including both lane directions, same-lane coalescing, stale result ordering, session replacement, deduplicated notifications/redraws and snapshot freshness consistency.
- Exact final head: `flutter analyze`: no issues, exit 0; `flutter test`: 178 passed, 2 pre-existing skips, exit 0; admin guard command above: 2 passed separately, no skips, exit 0. `git diff --cached --check`: passed.

These deterministic tests preserve the original observed synthetic timing in the covered conditions, not a guarantee about a production network or actual emergency dispatch.

### Measured final-head browser comparison (e3c19b6)

Another real 600-second window comparing exact eval-6 with final e3c19b6, using the same local synthetic driver/heartbeat fixtures and the unchanged independent 30-second SOS sweep. The measurements below supersede the historical review-head traffic counts at 8300152; the latter remain above for transparency.

| Synthetic idle drivers | 1 | 5 | 10 | Total |
| --- | ---: | ---: | ---: | ---: |
| Heartbeats delivered (one every 15s per driver) | 40 | 200 | 400 | 640 |
| Eval-6 attempted REST/RPC data requests | 620 | 3,020 | 6,020 | 9,660 |
| e3c19b6 attempted REST/RPC data requests | 200 | 360 | 560 | 1,120 |
| Eval-6 SOS-only requests (included above) | 60 | 220 | 420 | 700 |
| e3c19b6 SOS-only requests (included above) | 70 | 230 | 430 | 730 |

The heartbeat-driven safety read is retained. The ten additional SOS-only reads per lane in the final build correspond to the visible-minute recovery.

Receipt check: all 1,120 final requests matched local server receipts with HTTP 200, zero failed/pending requests and no uncaught exceptions. In this baseline run 9,659 of 9,660 attempted requests matched HTTP 200 receipts; one request failed in the browser with net::ERR_NO_BUFFER_SPACE, and one generic "Uncaught" event was recorded. Neither run had pending requests after the five-second drain or contacted an external browser host. The previous eval-6 run measured the same 620/3,020/6,020 request starts with 9,660/9,660 HTTP 200 receipts. Counts are request starts, not billable production usage.

Actual Chrome offline mode lasted 30.02s. A synthetic report was inserted in the local fixture during that interval, without sending its real-time INSERT event. A real request was rejected while offline; after network restore and a synthetic subscribed callback, all three fixture console states recovered on each build. Observed elapsed times were 0.251s baseline and 0.299s final, using a 100ms observation interval. The difference is below that resolution and does not establish faster or equivalent production delivery. The deterministic heartbeat-recovery baseline test above remains the separate timing acceptance check for its covered cases.

Scratch-only reproduction (from job1c-bench): exact e3c19b6 Git archive into sos-lanes-src, then `.\build_sos_lanes.ps1` (34.2s build, exit 0); return to the scratch root, then `python .\measure_sos_lanes.py --seconds 600 --outage 30 --final` (exit 0). Matching browser/request receipts and raw before/after reports retained locally, not committed. All local fixture processes closed. No actual WebSocket outage, hosted RLS, production dispatchers, live request volumes or real emergency-delivery latency were tested.

## 1d. Chat streams (plan 6)

Only paths changed:
- apps/mobile/lib/data/remote/supabase_chat_repository.dart
- apps/mobile/test/data/remote/supabase_chat_repository_test.dart (new)

Active trips alone subscribe and request avatars. Completed histories load in paginated batches oldest first, and completion takes a final snapshot without discarding cached messages. Late results cannot overwrite a newer session/trip state, avatars refresh at 55 minutes, and historical first loads do not count as unread. The domain model was read but unchanged.

From apps/mobile:
- `flutter test --no-pub --reporter expanded test/data/remote/supabase_chat_repository_test.dart`: initial six red tests; final 8 passed, 0 skipped. Covered 200 historical trips (zero streams or avatar RPCs), one active stream, 1,005-message pagination, final-message retention/unread counts, reconnect, stale fetches and avatar refresh/error handling.
- `flutter analyze`: no issues; `flutter test`: 610 passed, 13 pre-existing skips; mobile guard command: 13 passed separately, 0 skipped.
- No physical airplane-mode test, real Supabase or production load/latency validation. Older history is deliberately a retained snapshot, not live updates to completed chats.

## 1e. Shared GPS publishing (plan 7)

Two commits: initial `69052ff7de135bf08e864e90da8ce5561cc8639f`, then final verified `00b2157337b267775bde86421e9c5cb598b90ba0`.

Only paths changed:
- apps/mobile/lib/features/driver/driver_screens.dart
- apps/mobile/lib/data/remote/supabase_ride_repository.dart (location publishing only; trips stream unchanged)
- apps/mobile/test/data/remote/driver_availability_lifecycle_test.dart
- apps/mobile/test/features/driver/driver_home_offer_expiry_test.dart (fake adapter only; existing assertions unchanged)

Online Driver Home consumes the publisher's full LocationFix or typed failure. Offline Home retains foreground 15-second reads; a fresh offline fix can serve the go-online check/initial heartbeat. Session teardown clears shared state, stale completions cannot contaminate another session, coarse/denied fixes remain visible as warnings and are not published. Adaptive publication intervals remain 15s idle, 5s approaching/at pickup and 4s in progress.

From apps/mobile:
- `flutter test --reporter expanded test/data/remote/driver_availability_lifecycle_test.dart`: first red 6 passed, 2 failed.
- `flutter test --no-pub --reporter expanded test/data/remote/driver_availability_lifecycle_test.dart --plain-name "changing drivers clears the shared sample during a pending read"`: expected 1 failure before session guard; included in final green.
- `flutter test --no-pub --reporter expanded test/data/remote/driver_availability_lifecycle_test.dart test/features/driver/driver_home_offer_expiry_test.dart test/features/driver/driver_step_proximity_test.dart test/features/driver/driver_pickup_cancel_test.dart`: 23 passed, no skips.
- Initial commit: `flutter analyze`: no issues; `flutter test`: 608 passed, 13 pre-existing skips; mobile guard command: 13 passed separately, 0 skipped.
- No real phone, GPS permission UI/background throttling or Battery Historian run. No measured battery-savings claim. Test items 6 and 7 on real phones before a pilot build.

### Follow-up: sampling during delayed writes

Only the same GPS sections of apps/mobile/lib/data/remote/supabase_ride_repository.dart and apps/mobile/lib/features/driver/driver_screens.dart, plus apps/mobile/test/data/remote/driver_availability_lifecycle_test.dart, changed in the follow-up. The adaptive timer now waits for the shared GPS read rather than waiting for a routine HTTP write. Routine writes remain single-flight across sessions; a held write does not prevent later fixes or errors reaching the local dashboard, and does not queue more writes. The next scheduled/manual sample can write after release without replaying stale fixes. Explicit proximity actions still await current-session publication; dashboard retry reads a fresh fix even while routine writing is blocked. Teardown/session guards prevent outdated completion from restoring or updating another session's sample or timer. Intervals remain 15s idle, 5s approaching/at pickup, 4s in progress. Direct user availability changes remain their own RPC; a transmitted request cannot be recalled. No claim about remote execution order.

From apps/mobile, exact final commit:
- Tests-first `flutter test --no-pub --reporter expanded test/data/remote/driver_availability_lifecycle_test.dart --plain-name "a blocked heartbeat does not freeze the online dashboard GPS"`: 1 expected failure on the initial commit; the held synthetic write kept the earlier coordinate past the next sampling tick.
- Five new regressions: local GPS and typed error/coarse/recovery updates during a held write, retry, teardown, pending-read deduplication, cross-session behavior, and 5s/4s active-trip sampling. Checked no duplicate routine writes/backlog; existing proximity-action ordering tests remain unchanged.
- `flutter test --no-pub --reporter expanded test/data/remote/driver_availability_lifecycle_test.dart test/data/remote/trip_step_consent_rpc_test.dart test/features/driver/driver_home_offer_expiry_test.dart test/features/driver/driver_step_proximity_test.dart test/features/driver/driver_pickup_cancel_test.dart`: 33 passed, no failures/skips.
- `flutter analyze`: no issues, exit 0; `flutter test`: 613 passed, 13 pre-existing config-gated skips, 0 failures, exit 0; mobile guard command above: all 13 passed separately, 0 skips/failures, exit 0. `git diff --check`: passed.
- Real GPS provider/device, slow production network, OS lifecycle and Battery Historian remain untested. Retain real-phone and 30-minute Battery Historian validation before a pilot; no measured battery-savings claim.

## 2. P2P compatibility (items 1 and 2)

Only .github/workflows/compatibility.yml changed. Main pushes and PRs retained; checkout v7.0.1 pinned to official release commit 3d3c42e5aac5ba805825da76410c181273ba90b1. Token scope, credential persistence, PSScriptAnalyzer, PowerShell 4.0 requirement and Server 2012 R2 target unchanged.

- Scratch contract test `python ../job2-p2p-contract.py`: before edit two intended failures, three checks green; after edit 5/5 passed.
- Scratch static checker `powershell.exe -NoLogo -NoProfile -NonInteractive -File ../job2-p2p-static.ps1`: Windows PowerShell 5.1.26100.10248 AST and PSScriptAnalyzer 1.24.0; three scripts analyzed with the workflow compatibility rules, zero findings. Negative control rejected synthetic PowerShell 5.1 requirement.
- Checkout pin verified via `git ls-remote --tags https://github.com/actions/checkout.git 'refs/tags/v7*'` and `gh api repos/actions/checkout/commits/v7.0.1 --jq .sha`; release was neither draft nor prerelease.
- `git diff --check` passed. Never executed either setup script, including _assets/Run-Setup.ps1. No network settings changed, no older Windows VM, real hardware, hosted CI execution or deliberately failing PR tested.

## 2. Pan-tilt tracker (items 1 and 2)

Only test_serial_bridge.py and .github/workflows/tests.yml changed. Fake pyserial covers nonfinite inputs, command framing, duplicates, missing board and dropped connection. Workflow is limited to main pushes/PRs, uses read-only contents and pinned actions. No product code or rig behavior changed.

From repo root, Python 3.14.6, pytest 9.2.0:
- Baseline `python -m pytest -q`: 5 passed.
- `python -m pytest -q test_serial_bridge.py`: 9 passed.
- `python -m pytest -q`: 14 passed.
- Staged diff check and workflow parse/pin validation passed.
- Items 3 and 4 deliberately skipped because physical rig required. No actual serial device, board, webcam, hosted CI or controller runtime tested.

## 2. Computer vision lab (items 1–3)

Only hand-gestures/test_finger_count.py, hand-gestures/finger_count.py and .github/workflows/tests.yml changed. Preserved 96 original pose/rotation/mirror assertions as individual pytest cases; added 36 synthetic small-offset cases across sizes, rotations and mirrors. Thumb extension requires more than 5% of palm width; stateless. CI includes matplotlib along with pytest, NumPy and headless OpenCV, uses Agg, read-only permissions and pinned actions.

From repo root, Python 3.14.6, pytest 9.2.0, NumPy 2.5.5, opencv-python-headless 5.1.0.95, matplotlib 3.11.2; environment MPLBACKEND=Agg:
- Baseline `python -m pytest -q hand-gestures/test_finger_count.py image-suite/test_cv_suite.py`: 5 passed (96 hand assertions then grouped).
- Red after tests-only change `python -m pytest -q --tb=no hand-gestures/test_finger_count.py image-suite/test_cv_suite.py`: 12 failed, 124 passed, failures on the intended small positive offset.
- Green `python -m pytest -q hand-gestures/test_finger_count.py image-suite/test_cv_suite.py`: 136 passed (132 hand, four image).
- `python -m pytest -q`: 136 passed. `python hand-gestures/test_finger_count.py`: 132 passed.
- `python -m pip check`: no broken requirements. Staged diff check and workflow parse/pin validation passed.
- No webcam, optimum real-world threshold, flip-rate comparison or hosted CI run. Do not infer a measured decrease in real camera flicker from these synthetic tests.

## 2. FocusGuard CV benchmark (items 1–4)

Only focusguard.py, README.md and new test_focusguard.py changed. Benchmark warms each model for at least ten frames, measures three rotated passes on identical captured frames, reports median/interpolated p95/aggregate FPS, actual model input dimensions, device/dependency/frame metadata and weight-file SHA-256. README describes protocol, repeatability, environment lock and speed vs. accuracy; removed noncomparable legacy mean-only table. Live detection and requirements unchanged.

From repo root, Python 3.14.3, torch 2.11.0+cpu, torchvision 0.26.0+cpu, ultralytics 8.4.47, OpenCV 4.13.0, NumPy 2.4.4, pytest 9.2.0:
- Tests-first `python -m pytest -q -p no:cacheprovider --tb=line`: 3 failed, 4 passed before implementation; a subsequent CUDA completion-fence test had 1 expected failure, 7 passed before fix.
- `python -m pytest -q -p no:cacheprovider`: 8 passed, 0 skipped (10.09s unit-test runtime, not a detector benchmark).
- `python focusguard.py --help`: exit 0. `git diff --cached --check`: pass.
- Mocked test coverage: confidence thresholds and class/box conversion, timing/throughput math, warm-up order and reused frames, varying sizes, checkpoint/hash metadata, fake GPU completion fences and no path leakage.
- No real detector weights, camera, clip, dataset, model download, CPU/GPU benchmark, or two-run repeatability on real inputs tested. No new benchmark numbers published. Before reporting speeds, repeat the documented protocol twice using the same approved clip, weights and hardware; preserve both reports and environment lock and verify the reported sizes/hashes.

## Review next

Review each diff from its recorded base. After authorized integration, repeat analysis and tests and resolve any overlap in shared admin state/repository and mobile driver screens. Validate the local picker differences, real phone chat/reconnect and GPS behavior, and SOS delivery through real staging infrastructure before relying on these improvements in production. Run hosted CI only with the owner's authorization. The review branches do not change the live app or backend.

## 3. Upload picker follow-up to 1a (2026-12-27 Manila)

Review branch: `klaud/upload-picker`, verified remote commit `cd98c6a31ff7c06fe6328d958a35a0af60d07333`, tree `05815140380b1f10ea33e8a20c108c0c50a5ea30`, directly based on fetched `origin/claude/eval-6-dark-theme` (`ddfeee794a1b2e3b054c49bb0b4c3dca6c856e32`). Independent of the earlier audit branches. Three owner-local worktree snapshots were separately backed up and fresh-clone restored: 1,951 files matched byte-for-byte; complete reachable Git history preserved in a local-only bundle; no stashes existed. No owner checkout was modified or local work wholesale published.

Changed paths (the owner explicitly approved the existing conditional browser helper pair):
- `apps/admin_web/lib/document_file.dart`
- `apps/admin_web/lib/document_browser_web.dart`
- `apps/admin_web/lib/document_browser_stub.dart`
- `apps/admin_web/lib/screens/drivers_screen.dart` (document picker/open/download only)
- `apps/admin_web/lib/admin_controller.dart` (document URL only)
- `apps/admin_web/lib/supabase_admin_repository.dart` (document URL only)
- `apps/admin_web/test/document_file_test.dart`
- `apps/admin_web/test/driver_document_review_test.dart`

Ported direct native browser file input with a cancellable modal, single in-flight selection, visible retry/read error handling, GIF/BMP/TIFF/HEIF/AVIF and additional HEIC signatures, and fresh signed download fallback for PDFs and non-previewable files. A real Chrome test exposed a full-window opaque semantics node on the original Material DialogRoute; the picker uses a RawDialogRoute instead, with modal barrier, closed-loop focus, explicit Cancel and Escape. Opening and downloading reserve an opener-null tab during the click and use a fresh 300-second signed link with no referrer; original Open PDF/Open full size remains available even where a thumbnail is unsupported. Downloads retain the existing storage filename.

Kept eval-6's single Upload/Replace button, byte-based type checks, up-to-2000px JPEG photo preparation, 10 MiB prepared-size limit, retry and upload timeout, expiry/review steps and driver self-upload. Did not import the local two-entry picker, enforce its pre-read raw-size cutoff (which would reject compressible photos), bypass HEIC/HEIF decode refusal, replace whole files, change dependencies, or modify any migration. Existing bucket source permits image/* and application/pdf; no hosted Storage request verified. The additional local SQL test cases remain preserved in the backup; only equivalent *presentation* and mocked document review coverage was added in the allowed Dart paths, not a claim of RLS enforcement. No migration reapplied.

Tests first and exact-final gates (from `apps/admin_web`, Flutter 3.44.9 / Dart 3.12.2):
- `flutter test --no-pub test/document_file_test.dart`: baseline 5 passed, 2 expected failures for missing signatures/preparation; context-aware review tests also red before the provider change. A focused TIFF review test initially failed before restoring both Open full size and Download actions.
- `flutter test --no-pub test/document_file_test.dart test/driver_document_review_test.dart`: 19 passed (8 added, 11 existing checks retained).
- `flutter analyze`: exit 0, no issues (5.4s); `flutter test`: 163 passed, 2 pre-existing config-dependent guards skipped, 0 failures (1m02s). Separate `flutter test --dart-define=SUPABASE_URL=http://127.0.0.1:1 --dart-define=SUPABASE_ANON_KEY=ci test/login_failure_test.dart`: 2 passed, none skipped, fake endpoint. Git diff check passed; final checkout clean. No assertions weakened or skipped to pass.
- Exact production source reused in a separate synthetic local Flutter release fixture: `flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --target=lib/local_upload.dart` exit 0 (80.6s); `python chrome_check.py` passed in real local Chrome 159.0.8154.113 headless. Trusted pointer clicks reached the actual HTML input; Chromium chooser `selectSingle` and trusted change occurred for both files. Fake 414-byte PDF uploaded with correct signature and length; synthetic 2500×100 PNG became JPEG 2000×80 (1,698 bytes); local download was byte-identical, no Referer header, external hosts, or uncaught JS errors. Empty chooser selection followed by explicit Cancel, Escape and blocked modal backdrop all verified; separately dispatched a synthetic DOM cancel event (`isTrusted=false`) and checked no upload, dialog dismissal and subsequent successful picks. Physical Windows OS chooser cancellation could not be verified; no global/ambiguous keypress sent. Fixture files and harness are outside the published branch. No production credentials, records or real driver documents used.

Limits: no Safari/iOS hardware, real hosted Storage/RLS, other browser/device QA or release verification. Before integration, re-run analysis/tests and review overlaps with admin live updates in the controller/repository; verify physical chooser cancel and real-device picker and downloads against authorized staging. No PR, merge, deployment, database changes, or pushes to main; no other implementation branch changed.

## 4. Phone-test preparation and landing speed check (2026-12-27 Manila)

### Local phone-test preparation (blocked before startup)

`git fetch origin` and both requested `git show origin/claude/integration-klaud:agent-plans/2026-12-phone-test.md` and `git show origin/claude/integration-klaud:agent-plans/2026-12-phone-test-accounts.sql` completed. Clean isolated detached worktree at `cb2e88eb55eff6a7d8bc30c0a391e2ff655f59db`; no owner checkout edits. Existing Node 24.18.1, Supabase CLI 2.111.0, Flutter 3.44.9, Dart 3.12.2, ADB 37.0.3 and WSL2 checked. Initialized a separate local Supabase folder (`supabase init`), copied 113 migrations and seed byte-for-byte (SHA-256 verified), and preserved the exact account SQL. Prepared syntax-checked startup and masked-password scripts outside the repository. Owner's env.json files were confirmed present but not read.

Docker Desktop was absent. With owner approval, the official signed per-user WSL2 Docker Desktop 4.103.0.249122 installer ran successfully (exit 0; Docker CLI 29.10.2). No restart or privileged global service/feature changes; no user processes closed. First launch displayed the subscription agreement, and available RAM dropped below 1 GiB with no containers started. Closed only the newly opened Docker window gracefully. The owner subsequently authorized acceptance for personal/educational development; the agreement has not been clicked. A later check found about 4.0 GiB free of 13.9 GiB, insufficient headroom alongside ongoing work. Deferred launch and pulls rather than risk disrupting the other build. No local listener on `127.0.0.1:54321`; no running Docker processes. There was **no migration error or failing migration filename** because startup and migrations have not yet been attempted.

Before starting, verify a private internal Docker network with loopback host bindings, exact local project/API endpoint, no external database egress, then run unmodified local migrations and seed. The prepared start script is intended to fail closed and report the exact migration/file error; it has not been exercised. Before any trip, run the exact account SQL after the owner selects a disposable test password locally, check `driver_ready=true`, `push_off=true`, both push-related jobs disabled and zero trips, then prepare private mobile/admin configuration with only `http://127.0.0.1:54321`. No accounts created, no credentials read or printed, no local app config yet, no debug APK build or Chrome admin login/navigation verified. These are pending safe RAM and owner password. No live project, hosted ref, `supabase link`, `supabase db push`, live records, deployment or test trip used.

Only once the local stack, account guard and config succeed, use the commands from plan step 5: `adb devices`, `adb -s PHONE_A reverse tcp:54321 tcp:54321`, `adb -s PHONE_B reverse tcp:54321 tcp:54321`, then `flutter run -d PHONE_A --debug --dart-define-from-file="$local/mobile.json"` and the equivalent for PHONE_B in apps/mobile in separate shells; admin `flutter run -d chrome --dart-define-from-file="$local/admin.json"` from apps/admin_web. Keep USB connected and reverse again on reconnect. Do not run these with production env config. The owner enters the password; local stack is to remain running after successful setup.

### Landing page benchmark (completed; no source changes)

Exact before `origin/main` `d6128acb4476804f7c0e3692882bb45ca69ab5bc`; after `origin/claude/audit-4-landing-frames` `db1040aebe33a17ecbd41729c57fba3bc26893fc`. Independent clean worktrees, unmodified `apps/web/public` served at local `/ph`, same gzip/MIME policy and branch-specific immutable caching rules. Local-only CSP/deny proxy blocked nonlocal traffic, including a Chrome background request; neither checkout loaded external page resources or hosted Supabase. No installation. Chrome 159.0.8154.113, embedded DevTools Lighthouse 13.6.0 mobile Navigation mode, 412×823, DPR 1.75, Moto G Power 2022 UA, storage reset, simulation RTT 150ms/1638.4 Kbps/4× CPU. Alternated before1, after1, after2, before2, before3, after3. Raw data captured; no cherry-picked runs or Lighthouse runtime errors/warnings.

| Run | Performance | LCP ms | TBT ms | Bytes loaded |
|---|---:|---:|---:|---:|
| before 1 | 85 | 3353.30 | 128 | 2,884,648 |
| before 2 | 76 | 3353.43 | 394 | 2,884,648 |
| before 3 | 85 | 2908.01 | 224.5 | 2,884,648 |
| after 1 | 80 | 3624.09 | 310 | 793,154 |
| after 2 | 86 | 3543.46 | 162 | 793,154 |
| after 3 | 81 | 3542.06 | 310 | 793,154 |

| Metric | Before median (range) | After median (range) |
|---|---:|---:|
| Performance | 85 (76–85) | 81 (80–86) |
| LCP | 3.353s (2.908–3.353) | 3.543s (3.542–3.624) |
| TBT | 224.5ms (128–394) | 310ms (162–310) |
| Bytes loaded | 2,884,648 (same across runs) | 793,154 (same across runs) |

72.50% fewer bytes, 2,091,494 bytes less. This set did not show better Lighthouse score, LCP or TBT; background CPU remained variable even after our own builds/Chrome runs closed (30-second precheck 20.9–55.4%; Lighthouse samples 28.7–99.3%, includes Lighthouse itself). Do not infer a conclusive timing regression on real hardware. Transfer savings replicated exactly.

Actual Chrome Slow 4G CDP (1.6Mbps down, 750Kbps up, 150ms latency), 390×844 DPR1 touch emulation, new profiles/empty cache for normal and reduced-motion mode on each branch. Direct touch as soon as hero appeared, then again at first enabled slider; sampled seven drag movements, release and settle. One session per branch/mode. Before: hero at 2.240s, slider ready 14.996s; all seven drag steps correct and correct at release. After: hero 2.549s, slider ready 3.009s, but original 0-degree hero stayed visible through all movements and 90-degree release, correct frame first observed 1.072s after release. Reduced-motion: before slider 14.984s, correct at release; after 2.793s, correct frame first observed 1.540s after release. Both honored reduced motion (no running animations sampled), manual spin remains; no blank or permanently wrong frame, no page JS error or failed asset. Screenshots and raw traces retained privately and delivered to owner. Suggested review only: keep initial transfer savings, prioritize exact target/neighbor frames over queued speculative prefetch, then repeat cold physical-phone drag. No code changed. Raw local harness commands `node lh.cjs` and `node cold-drag.cjs`; all six raw Lighthouse reports and four interaction traces retained privately. PC emulation does not reproduce real phone CPU/GPU, decoder/cache, touchscreen, thermal, battery, cellular or CDN conditions.

Only this documentation was pushed for the phone/landing task. No source, migration, owner checkout or hosted service changed. Separately requested SOS-acknowledgment review is on its own branch with its own testing/handoff, not part of this comparison.

## Phone test results

### 2026-12-27 18:42 Philippine time - QA-only preflight and Job 2

**Isolation and APK provenance.** Local Supabase only at http://127.0.0.1:54321, six isolated services with no default routes; all 113 source migrations applied without edits, local Auth/REST health HTTP 200. Three synthetic accounts and driver_ready=true, push_off=true, document expiry cron absent, zero trips verified at 18:18; recheck before phone use because unused rider cleanup can run after two hours. No production credentials, hosted project, production app, migrations, source edits, or deploys. Admin integration remote advanced to 208dcc994bd965f7a811fe3be39f9abf1aa18b78; git diff --name-only cb2e88e 208dcc9 -- apps/mobile supabase returned empty, so the existing database and debug APK are applicable.

**Local-only Android artifact (build PASS; runtime NOT RUN).** Source cb2e88eb55eff6a7d8bc30c0a391e2ff655f59db, with owner-approved temporary test-only patch, not committed as app code. Package ph.calamba.arangcada.localtest, build 4063, 159825808 bytes, SHA-256 4b5916ca3e0ae07cdac0159b2cd0a9d2d6fc0eafc458ad62e8c06e6e91d4f9ae; Android Debug v2 signature and 16 KiB alignment verified, ARM64 Flutter engine. Flutter 3.44.9, Dart 3.12.2, Gradle 9.1.0, API 36, local-only defines. Build: flutter --no-version-check build apk --debug --no-pub --target-platform android-arm64 --dart-define-from-file=<synthetic local config>; exit 0, 468.7s. Analyze clean; 639 tests passed, 13 existing skips, zero failures; four separate config guard modes passed. No real push or reset-link test.

Patch details for reproduction (no config values): apps/mobile/android/app/build.gradle.kts decodes dart-defines, uses ARANGCADA_LOCAL_TEST=true, enforces loopback URL/nonblank anon value/blank external service settings; applies Google Services plugin only outside test mode, rejects release/profile tasks, sets local debug applicationIdSuffix .localtest and separate label/reset scheme, and selects src/localPhoneTest/AndroidManifest.xml. Main manifest substitutes placeholders and disables Firebase analytics; localPhoneTest manifest explicitly removes FirebaseInitProvider, FirebaseInstanceIdReceiver, FlutterFirebaseMessagingReceiver and Firebase messaging/background services. apps/mobile/lib/config/app_config.dart defines localPhoneTest and assertLocalPhoneTestSafe(), rejecting wrong URL, empty anon value, captcha/maps/routes/search settings. apps/mobile/lib/main.dart runs guard before network initialization and skips Firebase bootstrap in local test; apps/mobile/lib/data/remote/push/push_notification_service.dart disables push support in this variant. apps/mobile/test/config/local_phone_test_config_test.dart covers the gate and rejection. No real map, paid search, routing, Firebase, or push keys supplied. Full APK patch retained privately; this is a test-only build, not a proposed production change.

**Job 2 - Landing drag retest: PASS eventual correct frame/no blank, FAIL immediate first-drag responsiveness still delayed.** Exact origin/claude/audit-4-landing-frames 48d1ff3a6be8797692e93d7099e9fbc127929c67. Same Chrome 159.0.8154.113, CDP Slow 4G 1.6 Mbps down/750 Kbps up/150 ms latency, 390x844 DPR 1 touch emulation, fresh context and empty cache per mode, same seven movement steps and sampling harness (node cold-drag.cjs). One run per mode. Screenshots and full raw JSON private.

| Mode | Previous post-release lag | New post-release lag | Hero first visible | Slider ready | Blank drag samples | Correct target |
|---|---:|---:|---:|---:|---:|---|
| Normal | 1072 ms | 492 ms | 1948 ms | 2679 ms | 0 | frame 9 at 3967 ms |
| Reduced motion | 1540 ms | 826 ms | 1767 ms | 2627 ms | 0 | frame 9 at 4067 ms |

Normal improved 580 ms (~54%); reduced improved 714 ms (~46%). On both runs early touch immediately at hero appearance was attempted before slider enabled. The original hero still visible throughout seven movements and at release (normal released 3475 ms, reduced 3241 ms); expected frame 9 not painted until settle as above. No blank frame, no permanent wrong target, no page JS errors, no HTTP 4xx/5xx, no external request. Three failed request observations per run: GET /assets/turn/v1/00.webp, /assets/turn/v1/35.webp, /assets/turn/v1/04.webp each net::ERR_ABORTED (no HTTP error status). No claim about cause. Reduced-motion media query true and no motion class, zero sampled animations at final state; manual interaction remains. Real-device drag, CDN, physical GPU and screen timing NOT RUN. No phone logcat/trip rows apply to this browser-only job.

**Job 1 admin and Job 3 phones: NOT RUN yet.** Admin static build requested from exact integration commit 208dcc9; all nine screens, picker photo/PDF/cancel/Escape/open/download pending actual sign-in. Both phones still explicitly reserved in shared Meridian coordination log; wait for a new entry freeing both, never use the 17:32 practice install/17:35 release build as clearance. Phone cases 1–12 all NOT RUN (sign-in, online map, decline/rebook, complete, chat/voice, SOS and first acknowledgement, two reconnects, stale search and positive control, earnings/receipt, documents, rating/block, populated admin screens). No trip created by this QA run. No failure asserts until actual testing.

### 2026-12-27 18:54 Philippine time - Job 1 admin runtime results

**Build PASS, sign-in PASS.** Exact integration commit 208dcc994bd965f7a811fe3be39f9abf1aa18b78, Flutter 3.44.9/Dart 3.12.2, 192 unique locked hosted/tool archives hash verified; clean checkout and unchanged lockfile. Command: flutter --no-version-check build web --release --no-pub --no-web-resources-cdn --dart-define-from-file=<local-only config>; exit 0, 80.4s. Wasm dry run succeeded. Compiler warning: Expected fonts (MaterialIcons, packages/cupertino_icons/CupertinoIcons), found MaterialIcons only. Static artifact 50 files, ZIP 15,190,709 bytes, SHA256 2340d9f1b6d32677a3e79cd0966ba1bad7253dde3e9f64354b0fe7a2bb6c5607; deploy-only _headers omitted. Verified compiled local URL and no hosted Supabase project URL patterns, no bundled config file. Exact SRI-verified cropperjs 1.6.2 CSS/JS browser requests fulfilled from locally cached static fixture bytes (no runtime CDN request); all other non-loopback requests blocked. Real headed Chrome, localhost HTTP plain file server, owner entered test password himself once. POST /auth/v1/token 200, get_admin_scope and admin_scopes 200, signed-in LGU administrator shown. Audit log showed successful sign-in and three fixture account creations. No passwords or keys recorded.

| Test | Result | Observation |
|---|---|---|
| Dashboard | FAIL | Banner: "Connected records could not be refreshed. Check your administrator scope and deployed database migrations." Approved drivers 0 although database has one approved synthetic driver. Seven permission-related API failures below. |
| Drivers | FAIL | Screen opened, All statuses/All TODAs, search blank: "No drivers match these filters." Database has one approved fixture driver; GET driver_documents and driver_invites return 403 although admin_list_drivers RPC returns HTTP 200. |
| Safety reports | FAIL (complaints data) | SOS list and reported conversations layout opened, no existing SOS expected; SOS GET 200, reported_trip_chats 200. complaints GET 403; false-looking empty complaint list cannot be counted as verified. Actual SOS/first ack NOT RUN before trips. |
| Reviews | FAIL | "No reviews in this scope." trip_ratings GET and driver_average_ratings RPC 403; data cannot be validated. |
| Discount claims | FAIL | "No discount claims yet." fare_class_claims GET 403. |
| Archive | PASS on retry | Opened "Nothing is archived here." Initial archived_records_json POST net::ERR_EMPTY_RESPONSE; subsequent request returned HTTP 200. No completed trips yet. |
| Audit log | PASS | audit_log RPC 200, rendered account creations and sign-in. |
| Admins | FAIL | LGU/TODA both showed "No accounts yet." admin_invites GET 403 twice; one existing LGU fixture scope verified in DB. |
| Settings | PASS screen/navigation | Test admin identity and LGU badge, password and preference sections rendered, account_rule_settings GET 200. Did not change password/settings. |
| Fake photo upload | NOT RUN | Driver cannot be opened from empty list; no upload control accessible. |
| Fake PDF upload | NOT RUN | Same blocker, synthetic valid PDF prepared. |
| Native picker Cancel/Escape | NOT RUN | Same blocker (no accessible picker); do not count as failure of picker itself. |
| PDF Open/Download | NOT RUN | No uploaded PDF retrievable. |
| Map tiles/place search | NOT RUN | No external map keys or network allowed. Separate QA server served maplibre .mjs with application/octet-stream (console MIME module error); this is a plain-server MIME limitation, not an app defect claim. |

**Reproduction/exact failed requests**: Open fresh local admin site, sign in fixture LGU user, wait for dashboard refresh, navigate Drivers / Safety / Reviews / Claims / Archive / Audit log / Admins / Settings using left rail. No trip required. At 18:51:55 initial refresh GET /rest/v1/driver_documents, /complaints, /trip_ratings, /fare_class_claims all HTTP 403; POST /rest/v1/rpc/driver_average_ratings HTTP 403. Drivers route adds GET /rest/v1/driver_invites HTTP 403. Admins route GET /rest/v1/admin_invites HTTP 403 twice. Repeated shared refresh at 18:52:55 and 18:53:55 reproduces failures. Chrome console: "Failed to load resource: the server responded with a status of 403 (Forbidden)". PostgreSQL log: "permission denied for table driver_documents", "... complaints", "... trip_ratings", "... fare_class_claims", "... driver_invites", "... admin_invites". Independent read-only DB privilege check: has_table_privilege('authenticated','public.<table>','SELECT') false for all six denied tables; true for driver_profiles, profiles, trips and sos_reports. Service_role also lacked SELECT on the listed tables in this local stack. This is concrete table-grant evidence, not yet a diagnosis of the exact migration/default grant source; do not loosen RLS blindly. Local fixture one approved driver and one LGU scope. POST /rest/v1/rpc/account_flags also net::ERR_EMPTY_RESPONSE twice (no HTTP status); archived_records_json once then HTTP 200. Console "Failed to load resource: net::ERR_EMPTY_RESPONSE". Local loopback relay/load may be involved; not attributed to app without evidence. Separate external Roboto font blocked by local-only policy and one page error "Error" following map module MIME error. No password attempted by agent. Full screenshot and network/DB logs retained privately including exact time and status (query strings omitted to protect tokens); no phone logcat applicable, no trip rows/events (zero trips). No app/migration/database privilege changes made. Continue remainder after independent device clearance, but admin picker blocked pending Claude's resolution. User requested QA only.

### 2026-12-27 19:15 Philippine time - explicit table-grants retest blocked by host memory

Fetched origin/claude/integration-klaud at e0fb0bf8b781cbf3d6474de3088eadeaf85cf765 and moved the isolated phone-test checkout to it. Compared 208dcc9..e0fb0bf: only agent-plans/2026-12-phone-test.md, scripts/run_db_tests.sh, supabase/migrations/20261227110000_explicit_table_grants.sql and supabase/tests/grants/no_default_grants.sql changed. Existing 208dcc9 admin build and cb2e88e local-only APK retained. Exact migration copied to the isolated local migrations folder; SHA256 b5cfa35673163f7129c46d9e45e4683a39da9e17c79616e1b8b838bbd9964259, 114 files now. Source inspected: seven authenticated SELECT grants, two narrow service_role grants, no RLS/policy changes. No migration execution, reset, deploy, production calls, or application source edits.

**Setup FAIL (host resource guard; not migration failure).** Previous Docker stop at 19:04:54, 0.979 GiB available. Owner explicitly authorized a monitored startup of only the existing local stack, no reset. Fresh 1 GiB watchdog active, startup at approx 19:14 with 3.986 GiB free. Docker engine 29.10.2 briefly responded; exact six existing local containers began starting, all on internal arangcada-phone-test-internal bridge with 127.0.0.1 host binding. Available RAM fell to 0.799 GiB at 19:14:41.65, guard marker recorded, Docker Desktop stop --detach exit 0 confirmed. No API listener or Docker process remained. No migration up command executed and no direct SQL executed. Do not classify SQL migration as failed. Preserve existing volumes; no reset/delete. Need sufficient sustained memory plus owner-approved safe local startup. Both phones still held by Build33; no ADB action.

**Retest results at this point**: migration application NOT RUN; seven has_table_privilege checks, driver_ready/push_off/zero trips NOT RUN after stop; dashboard, drivers, safety, reviews, claims, admins, photo/PDF upload, Cancel, Escape, PDF opening/downloading all NOT RUN pending restored local backend. No new account_flags or archived_records_json observation; prior exact errors remain above. Job 3 steps 1–12 NOT RUN pending explicit both-phone clearance and safe DB. The reproducible prior 403 evidence is unchanged until new migration can actually be applied and tested.

### 2026-12-27 20:20 Philippine time - grants applied, partial admin retest

- Owner approved another guarded local Docker-only startup. Start at 4.886 GiB free, exact six containers on the same internal bridge (internal=true, host binding 127.0.0.1, no container IPv4/IPv6 gateway; existing named volumes retained), fixed loopback relay health HTTP 200. No hosted project marker. `npx --no-install supabase migration up --local` **PASS**, exit 0, applied only `20261227110000_explicit_table_grants.sql` (SHA256 as above); migration history confirms version `20261227110000`. All seven `has_table_privilege('authenticated','public.<table>','SELECT')` values true: driver_documents, complaints, trip_ratings, fare_class_claims, driver_invites, admin_invites, admin_audit_logs. `driver_ready=true`, `push_off=true`, zero trips/events/messages/SOS; fixture profile count now 2 rather than 3 (unused rider expired; restore only synthetic rider with owner-chosen password before phones). No DB reset, app source edit, rebuild, deploy or production call. Admin bundle exact 208dcc9, APK cb2e88e plus previously documented test-only patch.
- Retest actual local Chrome using retained test-admin session on the same loopback origin, corrected test-only plain-server .mjs content type. Existing upload fixture not changed. Browser signed in automatically, auth token refresh HTTP 200. No password input by agent.

| Retest | Result | Evidence |
|---|---|---|
| Dashboard | PASS on Retry; initial FAIL | Initial banner same as above, 0 approved; Retry at 20:18:xx returned green Connected operations, 1 approved/1 enrolled driver, 0 open rides/reviews/SOS. |
| Drivers | PASS | Test Driver, 4/4 docs, Approved, Manage control visible. |
| Safety | PASS empty-state/data | No safety reports or complaints as expected, SOS, complaints and reported_trip_chats HTTP 200. Real incident not run. |
| Reviews | PASS empty-state/data | 0 reviews expected; ratings and driver_average_ratings HTTP 200. |
| Discount claims | PASS empty-state/data | No claims expected; fare_class_claims HTTP 200. |
| Admins | PASS | Existing LGU Founding administrator displayed, no TODA accounts expected; admin_invites HTTP 200. |
| Audit, Archive, Settings | NOT RUN in second pass | Previously passed (Archive on retry); admin_audit_logs direct SELECT grant independently true. No populated-trip audit yet. |
| Fake photo/PDF uploads, Cancel/Escape, PDF Open/Download | NOT RUN | Driver row restored; memory guard stopped backend before picker could be exercised. |
| Map tiles/place search | NOT RUN | External network locked down; local map asset MIME now corrected in QA harness only. |
| Two-phone cases 1–12 | NOT RUN | Both phones explicitly released; no ADB/device access. Host resource guard stopped backend, rider fixture expired. |

**Transport failure reproduced, independent of the grant error:** 20:18:17.629 GET `/rest/v1/toda_zones` and 20:18:17.714 POST `/rest/v1/rpc/archived_records_json` gave `net::ERR_EMPTY_RESPONSE` (no HTTP status). `/rpc/account_flags` returned 200 three times, including initial refresh; all formerly 403 direct tables and `/rpc/driver_average_ratings` returned HTTP 200; zero 403 in this retest. Retry worked: toda_zones 6x HTTP200 total; archived_records_json 2x HTTP200 total. Browser step: launch the retained authenticated admin session then wait for startup refresh; click Retry if red banner. Relay log at 20:18:17 had simultaneous CONNECT and three TARGET_UNAVAILABLE messages, plus DIRECT_EXEC_START. Relay stderr includes `ValueError: I/O operation on closed file.` during HTTPResponse finalization. No per-request correlation ID; relay is the likely local source, not proven app fault. PostgREST log 20:18:19 shows repeated schema-cache reload messages, successful PG connection, max pool size 10, schema reloaded. Kong logged toda_zones HTTP200 at 20:18:18; no matched failed archived_records_json in the captured request window. Full browser/relay/API logs and screenshots saved privately. No trip rows/events or phone logcat applicable, no trip started.

**Host resource guard**: all six healthy, migration and independent privilege checks completed with ~1.6–1.8 GiB available. Actual Chrome + admin navigation drove memory to 0.965 GiB at 20:19:29, causing the approved 1 GiB guard; Docker Desktop stop --detach exit 0 confirmed, relay no longer listening. Closed only dedicated QA browser afterward, preserving session profile. Data volumes intact; never reset. Need more host headroom for sustained admin+two-phone test; do not lower safety threshold. Migration succeeded and should not be reapplied; reverify seven grants, fixture and zero trips next startup. Photos, PDF, Cancel/Escape and all phone tests pending.
### 2026-12-27 20:35 Philippine time - capped local backend and completed admin picker QA

Owner approved a reversible temporary WSL 2 GB cap after both distros were stopped; Docker info confirmed guest RAM 1,995,665,408 bytes, default swap kept, no PC restart or other agent shutdown. Same six isolated services healthy and no OOM, API health 200, seven grants still true, migration not reapplied. Owner entered a masked password to restore only expired synthetic rider via local Auth API and exact fixture profile fields; three profiles, driver_ready=true, push_off=true, zero trips confirmed before and after picker. No production contact, app changes, reset, or rebuild.

Initial capped Chrome startup 20:27:00.668 archived_records_json, 20:27:00.671 account_flags and 20:27:00.673 driver_average_ratings `net::ERR_EMPTY_RESPONSE`; Retry 20:27:33.713 account_flags again. Local relay logged DIRECT_EXEC_FAILED and TARGET_UNAVAILABLE. This was a local harness defect, not demonstrated app error. Replaced only private loopback relay with fixed-target variant retaining per-connection container ID/network verification, serialized Docker named-pipe setup, bounded retries before forwarding, explicit HTTPResponse close and bounded connection backlog. Same exact local inputs/outputs. Subsequent dashboard Retry and Drivers succeeded; account_flags and archived_records_json returned HTTP200 during document upload/review. One VERIFY_ERROR_IncompleteRead was retried internally. No app code, repository code or live system changed.

| Test | Result | Observation |
|---|---|---|
| Fake JPEG | PASS | Driver Manage > license Replace > native HTML Choose file; real Chrome chooser interception supplied synthetic 640x420 JPEG. Thumbnail displayed, status Pending review, expiry set 12/27/2027 via UI, Approved clicked, 4/4 restored. Storage and record operations HTTP200. |
| Fake PDF | PASS | MTOP Replace > Choose file supplied 656-byte synthetic PDF; Pending review with Open PDF and Download PDF. Storage POST 200, signed URL POST 200. Approved clicked and status visibly Approved. |
| App Cancel | PASS | Explicit Cancel closed dialog, no document replacement (existing approved 4/4). |
| Escape | PARTIAL | Escape on the app-level HTML file dialog left it open. Actual native Windows Open chooser appeared with PDF/image filters; operator asked to press Esc, next screenshot confirmed both chooser and upload modal gone, unchanged 4/4. Exact physical key not independently observed; separate native button Cancel was not successfully clicked because window automation rejected the child target. |
| Open PDF | FAIL visual / transport PASS | Click Open PDF; new Chrome tab to local signed object, sign POST200 and GET200, but both native and page screenshots showed a dark blank viewer after waiting. Lightweight QA browser had disabled extensions/limited renderer; cannot rule out harness PDF-viewer limitation. No app changes. |
| Download PDF | PASS | Download PDF button, signed URL and GET HTTP200, Chrome download artifact captured (GET net::ERR_ABORTED is consistent with navigation becoming a download); 656-byte downloaded file SHA256 exactly matches source CA090BBFAF538F2EF7DA469422FEE479AB89138932C347D5741790EDBC3358C2. |

Initial existing seeded doc `Could not load this document` and 400 storage sign errors for placeholders are expected because fixture created metadata only, not binary files. The synthetic replacement image preview and signed object worked. No real driver data uploaded. Snapshot after picker three profiles, driver ready, push off, zero trips. This completes admin picker retest within constraints; real SOS and populated admin audit remain phone QA. No phone logcat or trip/events for admin-only cases. Screenshots and full response logs retained privately. Memory ~1.7–2.0 GiB while Chrome and Docker running; guard remains at 1 GiB. Temporary WSL cap must be restored to prior absent state after stopping Docker at QA completion, only if unchanged by owner.
### 2026-12-27 21:00 Philippine time - two-phone QA, interim cases 1–7

Exact local-only APK cb2e88e + documented local test patch, v4063, SHA256 as above. Both devices arm64-v8a, installed alongside production app, local-only reverse 54321, both owner-entered test logins succeeded without SMS. Real phone GPS confirmed both inside existing internal Cabuyao developer TODA but outside regular Calamba client polygon; first displayed `Out of Service Area` correctly. With owner approval set only synthetic rider/driver `is_internal_tester=true`, assigned test driver existing `DEV-SJVTODA-CABUYAO` (internal test), no server/app code or public geography changes. `driver_ready=true`, `push_off=true`, zero trips before tests. No real contact or emergency services. External mobile map/search deliberately unconfigured. To exercise booking without map/geocoder, generated one synthetic saved drop-off in the debug test app's previously empty Hive box using the existing Hive runtime; only test package storage, 28m trip and both devices within 100m; selected through actual booking UI. Later added a second synthetic 276m destination for reconnect test, preserving first and other entries; required to prevent automatic completion during 60-second outages. User authorized local-only test fixture, no application code or build changes. Exact coordinates and IDs intentionally excluded. All evidence saved privately.

| Case | Result | Observation |
|---|---|---|
| 1 sign-in | PASS | Both displayed correct rider/driver shells, no SMS prompt; owner typed test password, local auth sign-ins recorded. |
| 2 driver online/admin map | PASS (marker, tiles NOT RUN) | Driver switched online; admin live map green marker appeared within observed ~3s after navigation, actual map tiles unavailable by local-only configuration; driver published fresh GPS. |
| 3 decline/rebook | PASS | First request 20:44:22.636, driver offer visible within ~4s; declined 20:44:34.443; rider saw no driver and Book another ride by 20:44:36. Second request 20:45:08.343 produced another offer within ~4s. |
| 4 accept/arrive/start/complete | PASS automatic completion, manual completion deferred to case7 | accept 20:45:21.471, visible rider matched by 20:45:24; arrived 20:45:33.859, both UIs by 20:45:36; started 20:45:45.750, both in progress by 20:45:47. Destination radius entered 20:45:45.921; automatic completion 20:46:46.447, both completion/feedback by 20:46:54, actual 60-second rule. Admin map active count 1 while matched/arrived/in progress, then count 0. Exact separate status text not independently verified on admin for each phase. Both ratings submitted; receipt PHP60 visible. |
| 5 chat | PASS | Third request accepted 20:47:59.632; rider `Where po kayo?` delivered to driver; driver `Salamat po!` delivered to rider; 11-second local voice note recorded with one-time microphone permission, sent, both showed playable duration and delivery. Trip started 20:50:27.963, completed automatically 20:51:29.401. Both found same 2 texts and voice note in completed read-only chat at 20:52. Actual recording playback audio content not listened to. |
| 6 SOS | PASS | Fourth request accepted 20:53:08.615, arrived 20:53:12.164, started 20:53:14.336. Rider held SOS 3s, chose Other emergency and submitted; DB safety.sos_reported at 20:54:06.826. Rider confirmed administrators notified, emergency services not called. Admin popup observed 20:54:21 while on live map (visual upper bound ~14s, not exact onset). Owner explicitly reported hearing alarm. Acknowledge popup succeeded; Safety detail named Test Admin as first acknowledgment, response log showed popup acknowledgment. Mark resolved with local QA note; resolved UI retained first actor. |
| 7 driver disconnect | PASS recovery; first reverse-only attempt invalid | Removed only driver reverse at 20:55:35, fresh nc probe refused; existing websocket still delivered `QA reconnect one` before USB removed, so not counted as actual disconnect. Owner unplugged A14, ADB device absent confirmed 20:56:36, rider sent `QA USB cut two` at 20:56:48, delivered to local backend; device absent. After >60s, owner reconnected, reverse restored 20:58:11.586 with nc probe exit0. At 20:58:16 message not yet present; by 20:58:37 driver saw it exactly once without relaunch; both remained in progress and driver UI recovered. Rider authorized early end (longer destination) at 20:59:10; driver Complete Trip became enabled. Pending rider disconnect while driver advances. |

Cases 8–12 still pending. App/PDF renderer bug and local relay conditions documented above. No app code changes. Private full trip rows/events and screenshots recorded at each major step; no serials or precise locations in report. Keep static local admin, temporary WSL 2GB cap, loopback-only backend and 1 GiB guard until QA completes.
### 2026-12-27 21:06 Philippine time - PDF false failure resolved; reconnect both directions passed; stale search pending

**Correction to admin Open PDF: PASS.** During the stale-search wait, inspected prior browser events: local signed PDF GET HTTP200, then test harness itself blocked Chrome viewer internal `pdf_viewer_wrapper.js` (`net::ERR_FAILED`, origin null). Corrected only private local browser allowlist to permit `chrome:` / `chrome-extension:` internal assets (all external HTTP/HTTPS still blocked, exact cached Cropper allowed), removed test-only disable-extensions flag. Reused same local origin and retained authenticated admin session. Repeated Drivers > Manage > MTOP Open PDF; new Chrome tab rendered one page with `SYNTHETIC QA PDF` and `Fake document; no personal information.` text and normal viewer controls. Exact downloaded SHA verified earlier. Original blank was the test harness, not an app defect. Screenshot retained privately. No client, server, repo, or production change.

**Case 7 rider reconnect PASS, including driver manual next step.** Rider requested early stop at 20:59:10.817 (longer fixture avoids auto completion), driver Complete Trip enabled. `adb reverse --remove tcp:54321` on rider at 20:59:21; fresh local nc probe connection refused (older toybox nc lacked -z; echo|nc used instead). Owner physically unplugged A32, ADB device absent confirmed 21:01:12.743; driver sent unique text `QA driver during rider cut` 21:01:35–46, then completed via UI at 21:01:46.971, with A32 absent confirmed again 21:01:49. Driver showed rate passenger, backend completed (3 completed, 1 no_driver_available). At >=60s owner reconnected and local reverse restored 21:02:51.468. Rider still showed stale In progress at 21:03:03; by 21:03:21 automatically showed Rate your ride, no relaunch. Both rated and rider reopened completed read-only chat by 21:03:34; exactly one copy of driver's missed message visible. This also closes case4 manual completion gap. No app error claimed for initial reverse-only invalid outage.

**Case 8 in progress (do not shorten time):** driver explicitly offline AND local DB `is_online=false`; zero active/searching trips verified pre-request. Rider clicked new request at 21:04:17.667; DB `requested_at=21:04:18.030`; UI searching captured; am force-stop only test package at 21:04:22.190 in 4.16s; DB `searching_driver`, `driver_id IS NULL` confirmed. At 21:06:37 latest still searching, driver null, age 140s. Do not reopen rider, bring driver online or do other trip actions until 21:20:18.030 or later. Cases 9–12 not yet run. Local DB/guard healthy, ~3.1 GiB host available. Owner told 16-minute required wait. No app code or live DB touched.
### 2026-12-27 21:33 Philippine time - JOB 3 final results; both phones released

Tested the same arm64 local-only APK (base `cb2e88e`, test APK versionCode 4063; test-only source patch and APK checksum documented above), admin build `208dcc9`, isolated local database at `127.0.0.1:54321` with explicit grants migration from `e0fb0bf`. No app code change, hosted service, production app, restart, device reset, or non-report push. Previous entries contain cases 1–7.

| Case | Result | Actual evidence |
|---|---|---|
| 8 stale search and immediate rebook | PASS | Requested 21:04:18.030; force-stopped only test rider app at 21:04:22.190 (4.16s). At 21:20:28, age >=960s verified in local SQL; driver went online, rider app reopened via launcher. Rider home initially showed Resume; tapping Resume ended the search at 21:20:58.152. UI showed "No drivers available right now"; driver online with no offer; DB `no_driver_available`, driver_id NULL; trip events only `ride.requested` and `ride.no_driver_available` with reason `search_too_old`. Immediately rebooked; DB requested 21:21:48.539, driver offer visible 21:21:51 (about 3s) with 27s left, accepted 21:21:58.343, arrived 21:22:08.620, started 21:22:17.597, destination radius entered 21:22:17.678, auto-completed after about 60s. Both phones displayed completion/rating; fourth ride retained. |
| 9 earnings and receipt | PASS | Four completed trips, final fares PHP240.00, system fees PHP0, integer net 24000 centavos from local SQL. Driver Earnings at 21:23:54 displayed Today PHP240.00 / 4 completed trips, All completed trips PHP240.00 and PHP60 recent entries. Rider receipt at 21:27:12 displayed Trip completed, cash, total PHP60.00; prior receipt also verified in case4. |
| 10 driver self-upload and admin review | PARTIAL / FAIL (PDF self-upload missing) | Driver Profile > Franchise & documents > Driver's licence Replace > Choose from gallery; selected only synthetic JPEG, manual expiry input 12/27/2027, Pending review at 21:25:58. Admin Drivers > Manage showed Sent by the driver, Pending review, expiry Dec 27 2027 and synthetic thumbnail. Open full size displayed intended synthetic JPEG at 21:26:45; Approve restored 4/4 approved at 21:26:55. SQL `drivers_license|approved|sent_by_driver=true|2027-12-27` and audit `driver_document.sent_by_driver` / approval verified. **PDF failure:** at 21:26:07, driver tapped MTOP Replace with a synthetic 656-byte PDF present in Downloads. Sheet offered only "Take a photo" and "Choose from gallery"; gallery is the OS image picker, no file/PDF picker. No failed HTTP request because a PDF submission cannot be initiated; no matching fatal/Unhandled/PlatformException lines in captured PID-scoped 1,155-line private logcat. No PDF submitted or replaced. Source `apps/mobile/lib/features/profile/driver_documents_screen.dart` `_sendDocument` (ImageSource camera/gallery) and documentPhotoProvider use image-only selection. Existing admin-uploaded synthetic PDF earlier passed render and byte-exact download (case1 retest), but that is NOT a pass for driver-uploaded PDF. Two local-storage signing HTTP400s at 21:26:39 were the seeded metadata-only documents with no actual stored files, not the uploaded JPEG or existing PDF. |
| 11 rating + block | PASS | Driver rated passenger 5, rider rated driver 5 and received receipt. Rider receipt > Report an issue > "Block this driver instead" > Block; UI "Blocked. Any trip now under way goes on." at 21:27:40. DB verified one block for the exact rider/last completed driver's pairing. Driver still online, fresh heartbeat. New request 21:28:01.169; rider searching, driver remained waiting and never showed the new offer at 3s, 42s, or after the 180s widening period. DB recorded only `ride.requested` and `ride.no_driver_available` at 21:31:01.312, with NULL driver_id throughout queried samples; rider no-driver screen at 21:31:12. No cancellation/timeout workaround. Source migration `20261226140000_account_rules.sql` adds pair exclusion to request_ride and retry_dispatch. |
| 12 populated admin Safety, Archive, Audit | PASS | Safety displayed the resolved synthetic SOS, first acknowledgment Test Admin and response note. Archive initially 0 (nothing archived yet); used the reversible Archive action on only this synthetic resolved report with explicit QA reason, then Archive showed one record with reason, actor and 3-year retention; Restore confirmed "SOS from Test Rider is back on its list." DB still resolved, archive/restore audit each one. Audit log showed bookings, 5-star ratings, uploaded/approved licence and trip steps. Local HTTP GET `/rest/v1/sos_reports` and `/rest/v1/admin_audit_logs`, POST `/rest/v1/rpc/archived_records_json` and `/rest/v1/rpc/audit_log` all 200; `/rest/v1/rpc/archive_record` 204. No ERR_EMPTY_RESPONSE in these checks. External font fallbacks were intentionally blocked (Google Fonts net::ERR_FAILED under localhost isolation); map tiles/place search NOT RUN. |

**Owner's requested follow-up (21:29 PHT, no code changed):** show the driver's and commuter's average rating directly under their profile photo in the booking flow: driver sees commuter avatar + average **before Accept/Decline**, commuter sees accepted driver's avatar + average. The fresh offer screenshot (21:21:51) has plain commuter name and fare, no avatar/rating; accepted-driver and in-progress screens have RatedAvatar with "New". Source: `apps/mobile/lib/features/driver/driver_screens.dart` incoming request card at New ride request currently lacks RatedAvatar; `apps/mobile/lib/features/booking/driver_matched_screen.dart` already embeds RatedAvatar, and `apps/mobile/lib/core/widgets/rated_avatar.dart` uses averageRatingProvider(tripId). Numeric display not proven by this test: `20261226150000_average_ratings.sql` intentionally requires at least three ratings accumulated before Manila midnight and exposes other party only during authorized live trips. Today-only fixture had four five-star ratings each, so the existing "New" label is expected under that privacy rule. Please preserve the privacy gate (do not expose individual ratings/comments or live averages that disclose who rated); verify assigned offer authorization, role checks, cutoff/minimum, UI width and fallback, and use synthetic prior-day records in an isolated test to prove numeric values for both roles. Distinguish unavailable from genuinely new if appropriate. Owner wants this in next release.

**Final disposition:** 11 of the 12 numbered cases passed, case10 partial/fail only because driver self-upload cannot select PDF. Limitations above (map keys intentionally absent; no external map/audio playback validation; exact physical first SOS audio onset not measured). Final local DB: 4 completed, 3 no_driver_available, 8 ratings, 1 resolved SOS, 1 block; all four required documents approved. No private coordinates, IDs, serials, keys, passwords or PC paths in this report. Local full screenshots, PID-scoped logcat and rows/events retained privately. Commands used: `adb -s <phone> shell am force-stop <local test package>`, `adb -s <phone> shell monkey -p <local test package> -c android.intent.category.LAUNCHER 1`, `adb -s <phone> shell input tap`, `adb -s <phone> logcat --pid=<test app pid> -d -t 1000 -v threadtime`, `docker exec supabase_db_arangcada-local psql -U postgres -d postgres -Atc <read-only SQL>` for trip status/time/driver null/event reason, earnings sums, block association, availability heartbeat, docs and audit. No tests claimed for unrun functions.

**Phone release at 21:31:35 PHT:** both USB reverse rules removed specifically via `adb -s <phone> reverse --remove tcp:54321`; both reverse lists empty. Shared agent log explicitly releases A32 and A14 to Meridian; no more device actions. At 21:33, closed only QA Chrome, stopped Docker Desktop after verifying exactly the six owned local test containers, terminated owned relay/guard, verified both WSL distributions stopped, restored the prior absent temporary 2GB WSL setting only after exact file checksum match; no Windows restart or other workload stopped. Local volumes/data preserved, all local QA listeners gone, host free RAM 4.49 GiB. Meridian may resume. No further work scheduled for these devices.
