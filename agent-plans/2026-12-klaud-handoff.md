# Klaud audit handoff — 2026-12-27 (Manila)

Review only. The implementation branches below are independent, not stacked. No PR, merge, deployment, database changes, branch deletion or edits to the owner's worktrees were made. No hosted Supabase project was used. Do not combine the branches automatically; review them independently and repeat integration tests on the combined result.

For ArangCada, fetched and read both plan documents from their respective branches using `git fetch origin` and the two requested `git show` commands. All four independent implementation branches start at `origin/claude/eval-6-dark-theme`, **ddfeee794a1b2e3b054c49bb0b4c3dca6c856e32**. Handoff base is `origin/claude/audit-plan`, **4fa8eda8a137760a0893d78b183b6d8668272681**. Small-repo branches start at their fetched `origin/main` commits and their own audit plans were read without merging.

## Branch index

| Repository (10yukine/) | Branch | Base | Verified remote head |
| --- | --- | --- | --- |
| ArangCada | klaud/dead-code | eval-6 above | 6c499b2c266ac95887a8075d9bec1ef5cad3f5c8 |
| ArangCada | klaud/admin-live-updates | eval-6 above | 8300152360b2e00b342a846b10eaedf114e2cebf |
| ArangCada | klaud/chat-streams | eval-6 above | a09da5b182f1f7122791997a57534d6bb3e19c0f |
| ArangCada | klaud/gps-loop | eval-6 above | 69052ff7de135bf08e864e90da8ce5561cc8639f |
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

Two commits: initial `03f84d4fda310215e2354946fc1d572c89e4d51a`, followed by the final verified head `8300152360b2e00b342a846b10eaedf114e2cebf`. Availability updates coalesce by driver for one second, patch Driver and Ride together and reject older state; unknown drivers, changed zones and stale delivery recover from a snapshot. Key-only deletions clear pins. Other updates retain short debounce with a one-second maximum. SOS INSERT still notifies immediately and requests direct refresh; lib/sos_alert.dart and its independent 30-second recovery sweep are unchanged. Visible 60-second snapshots, focus/resubscribe and timestamp-based ride age replace heartbeat-driven reloads. Reported chats poll only the visible ID/timestamp window every 30 seconds and on focus; transcripts fetched when that window changes, not in background full snapshots.

From apps/admin_web:
- `flutter test --no-pub --reporter expanded test/admin_live_updates_test.dart`: initial red run 2 passed, 6 failed. Final 11 passed, including stale rows, bounded debounce, SOS and resubscription.
- `flutter test --no-pub --reporter expanded --plain-name "a heartbeat fresh at commit but delayed on arrival uses a snapshot" test/admin_live_updates_test.dart`: 1 expected failure before the follow-up fix, included in final green suite.
- `flutter analyze`: no issues; `flutter test`: 166 passed, 2 pre-existing skips; admin guard command: 2 passed separately, 0 skipped.

**Measured local browser comparison** (exact baseline eval-6 and final review commit; real Flutter controller/repository, synthetic idle-driver events and local fake PostgREST endpoints, not hosted traffic). Real 10-minute windows:

| Synthetic idle drivers | 1 | 5 | 10 |
| --- | ---: | ---: | ---: |
| Heartbeats delivered per lane | 40 | 200 | 400 |
| Baseline REST/RPC request starts | 620 | 3,020 | 6,020 |
| Final REST/RPC request starts | 160 | 160 | 160 |

Chrome DevTools starts matched individual local receipt/response counts (9,660 baseline and 480 final), all HTTP 200, no unaccounted requests within the drain window. Setup, static assets and maps excluded. In a local 30-second simulated outage, a missed synthetic SOS appeared after simulated resubscribe in 0.34s baseline / 0.30s final (100ms observation interval). In a separate Safety test of the initial review commit, a new visible report appeared in 29.67s; 35.01s hidden made zero chat requests; a newly pending report appeared 0.15s after refocus. Transcript requests contained only newly needed IDs, and the next unchanged poll fetched none. No external browser requests or uncaught exceptions. These timings are fixture observations, not production guarantees.

Scratch-only browser harness commands (from job1c-bench, not checked in): `python chat_visibility.py`; `.\build.ps1 before`; `.\build.ps1 final`; `python measure.py --seconds 600 --outage 30 --final`. The harness, fixtures and receipts remain local and can be requested for review. Real Supabase WebSocket reconnect, production delivery timing, live authentication/data and a physical dispatcher/device were not exercised.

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
- `flutter analyze`: no issues; `flutter test`: 608 passed, 13 pre-existing skips; mobile guard command: 13 passed separately, 0 skipped.
- No real phone, GPS permission UI/background throttling or Battery Historian run. No measured battery-savings claim. Test items 6 and 7 on real phones before a pilot build.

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
