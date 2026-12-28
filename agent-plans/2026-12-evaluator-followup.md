# Evaluator follow-up, 2026-12-28 (review-only)

Base: `c56cc66d7689953bfb3516db56944be4019f6c60` on `claude/release-10k`.
This document does not publish the original forms, evaluator identities, marks,
signatures, or personal data. The marks are an internal improvement baseline,
not an altered academic result. No new phone, production or Docker tests have
been run here. The approved signed alpha 4065 was built from the mobile state
at `aded618` plus its internal build metadata, not the follow-up work below.

## Instructions for Claude Duet, Codex and Klaud

Owner approved further work on compatibility, reliability, maintainability,
security/accountability, accessible error prevention, capacity and evidence.
Start from latest verified release branch, separate worktrees, no main,
PR/merge/deploy, live Supabase, real trips, Docker, phones or rebuild before
owner approval and shared resource clearance. Do not publish private audit
findings or evaluator data. Preserve exact client/backend behavior unless a
test demonstrates a necessary fix. For each patch report commit, changed
files, red/green result, exact commands, limitations and next action.

1. **Claude Duet (backend/admin):** contract and permission coverage, audit
   event coverage, retention policy reconciliation (owner decision before
   destructive retention changes), migration rehearsal plan, targeted admin
   error/empty states. Do not rewrite existing client/DB flows wholesale.
2. **Native Codex (mobile):** after its quota reset and built APK handback,
   review the phone-test plan and incremental maintainability improvements:
   separate GPS publisher, offer lifecycle and trip progress logic from the
   large driver screen/repository; first pin behavior with tests. Preserve
   all public interfaces and asynchronous cancellation semantics.
3. **Klaud:** source-only accessibility improvements plus a reusable evidence
   matrix and no-Docker verification command. Coordinate reviews, not duplicate
   patches. No change to brand/layout without comparison.

## Transcribed comment themes and current evidence

These are paraphrases, not an authoritative verbatim transcript. The map marker
and uploader wording was partially unclear on the original forms. The selected
workflow is driver self-upload of required driver documents; if the evaluator
meant a different user document, confirm that with the owner.

| Evaluator request | Current release evidence | Remaining acceptance check |
|---|---|---|
| Open reported map location | b8aa20e; map_interaction_test.dart, sos_alert_test.dart | Open original SOS coordinates from each eligible page; no location available state; marker remains stable on refresh. |
| Timed driver suspension | 75de3e6, 111_account_rules_test.sql | Reinstatement, concurrent action, clocks and expiry; owner-approved duration remains unchanged. |
| User/driver uploads paperwork | 38875de, 87acb21, cd98c6a, 7439924 | Real permission denial, photo/PDF cancel/replace, review/expiry, cross-account change while picker open; owner confirms document types. |
| Incorrect-password attempt limit | 75de3e6; login_attempts_test.dart, sign_in_attempts_test.dart | Evaluate abuse-control and legitimate recovery behavior with synthetic accounts and provider limits; do not test hosted users. |
| Ratings for both roles | 08b2bbc, 7439924; rated_avatar_test.dart, 112_average_ratings_test.sql | Ratings on home/profile/offer/trip; explicitly distinguish no rating from unavailable, no exposure across roles. |
| Penalties for both roles | 75de3e6, 2eb181d | Check reason, permitted actor, expiry, dispute and reinstatement, duplicate retry. |
| Identifiable live-map markers | b8aa20e, 03f84d4; map_interaction_test.dart | Multiple TODAs/drivers, stale/missing position and same-account device contention; visibility only within permitted scope. |
| Expired licence/registration notices | 5294760, 67d9062, 114_document_expiry_dates_test.sql | Real licence OCR/manual date, reminder schedule boundaries, blocked booking when expired, review grace period; use isolated test account. |
| Account deletion | 86_account_self_deletion_test.sql; delete_account_screen_test.dart | Verify user-visible confirmation, permitted deletion, storage/reference cleanup and honest failure notices; policy-reviewed retention. |
| Archive/restore when required | 98e8192, 3697aa2, 113_archive_and_audit_test.sql | Archive/restore and retention policy agreement, document replacement lifecycle, no unapproved real deletion. |
| Audit records for important web/mobile actions | 98e8192, 93a8008, 4b2cd84; archive_and_audit_test.dart, sos_acknowledgment_test.dart | Enumerate action/actor/target/timestamp/result by role; one audit per successful action, authorized readers only, no raw credentials or unnecessary sensitive payloads. |
| Theme/font size accessibility | 8d765c0, 0cd21e8; app_settings_screen_test.dart, dark_theme_test.dart | 200% system scale, TalkBack, keyboard/focus, 320dp, tablet, light/dark, no clipping of safety actions; preserve existing saved settings. |

## All 28 criteria, proposed measurable re-evaluation

These are proposed release acceptance gates, not claims of passed tests or an
ISO certification. Prioritize compatibility and maintainability, then
functional suitability and reliability. Verify with synthetic fixtures and
approved local test environment before deciding what may be shown publicly.

| Criterion | Acceptance evidence required |
|---|---|
| Functional completeness | All supported rider/driver/admin journeys complete; 12 original comment themes each linked to code, test and demonstration. |
| Functional correctness | Fare cents, geofence, cancellation, expiry and permissions match server rules; no double accepted trip, no duplicate SOS/audit. |
| Functional appropriateness | New user completes booking, driver renewal and admin review without assistance; record actual steps and task time. |
| Time behavior | Record p50/p95 for sign-in, dispatch, trip feed recovery, SOS and admin refresh under representative synthetic load. Set targets before run; measure both latency and errors. |
| Resource utilization | 30-minute screen-on/off and background trial on both phones; record RAM, CPU, battery, GPS calls and network requests, compare previous build. |
| Capacity | Explicit workload mix of 10k accounts, simultaneous sessions, dispatch bursts and provider budgets; ramp/soak with errors and p95. No claim that 10k installs equals 10k concurrent sessions. |
| Co-existence | Incoming call, Maps, camera/file picker, battery saver, background and returning to foreground; no lost active trip or corrupted draft. |
| Interoperability | Verified rider-driver-admin events, FCM cold tap, native PDF picker, map and track formats, web clients; contract checks with live services replaced by fixtures until approval. |
| Appropriateness recognizability | First-time rider/driver can identify role, coverage and next action; neutral/blocked/error states must say what happened. |
| Learnability | Observe first-use completion and identify misleading labels; measure failures rather than assuming polished screens imply learnability. |
| Operability | Simple keyboard/touch/semantic navigation from home, trip, documents, settings and admin; no invisible controls. |
| User error protection | Inline validation; explicit confirmation for irreversible actions; single-flight and idempotency for trip/SOS/account operations; retries preserve drafts. |
| UI aesthetics | Same-width, same-data comparisons for both themes; no truncation, contrast or overlay regressions. |
| Accessibility | 200% system text, TalkBack, keyboard focus, target size, reduced motion; emergency action has intentional accessible confirmation. No blanket accessibility claim without device test. |
| Maturity | Release suite, repeated full trip cycles, zero unexpected process crashes; record exact release artifact and logs. |
| Availability | Document expected SLO and outage state; reconnect tests, service/provider capacity and alerts; do not claim uptime from mocks. |
| Fault tolerance | Replay disconnect, HTTP timeout, delayed response, repeated taps, GPS denial, killed process and clock adjustment; verify safety state and instructions. |
| Recoverability | Recover the same trip after restart or reconnect, reconcile server status; rehearsal of approved backup/restore with evidence and measured loss/recovery window. |
| Confidentiality | Synthetic user/role matrix verifies record and storage isolation, no secrets in logs; private security findings stay private. |
| Integrity | Server validates ownership/state transitions and inputs; race tests with both simultaneous actors and retry. |
| Non-repudiation | Evidence links audit action to actor, target, server timestamp, outcome; durable and tamper-resistant access policy; no false promise of cryptographic non-repudiation. |
| Accountability | Document coverage matrix of administrative and user lifecycle events; successful action attributable without collecting excessive metadata. |
| Authenticity | Verify approved identity/phone/document flow and cross-account boundaries; test password recovery and expired session with synthetic accounts. |
| Modularity | Identify bounded responsibilities and tests; extract one cohesive class at a time, unchanged interfaces and behavior, review dependency diff. |
| Reusability | Identify duplicated UI and validation behavior, extract shared primitives only where semantic behavior matches; keep intentional role differences. |
| Analyzability | Evidence index of exact commit, changed paths, test results, logs and architecture/dataflow; sanitized diagnostics. |
| Modifiability | Small independent branches, pinned lockfiles, regression test before refactor, no broad refactor in a release candidate. |
| Testability | Repeatable focused suites and isolation gates; no keys/live URLs, stable fixtures, red/green results and physical QA checklist. |

## Current baseline vs pending

Current release handoff reports mobile 778 passing with mock key defines, admin
205 passing/2 skipped, and 1184 local PostgreSQL tests. These are historical
results attributed to Claude, NOT fresh runs of this branch. The existing
4065 APK matches the latest mobile source before these follow-up changes. The
13 migration files beyond main and changed dispatch_fcm remain for approved
Docker day. See `2026-12-release-10k.md` and `2026-12-codex-handoff.md` on their
respective branches for exact details and limitations. Neither the hosted
provider capacity nor actual mobile accessibility has been certified.

Run `python scripts/run_evaluator_checks.py` from this checkout for the
offline-focused command plan. Run with `--run` only on a suitable approved
test computer with Flutter 3.44.9, locked dependencies available and sufficient
memory. This plan doesn't start Docker/DB/Colab, call live clients, install an
APK or use phones. The focused suite complements, not replaces, full Flutter
and approved integration checks.

### Next handoff

- Claude may start independent backend/admin review from the release branch
  without importing this documentation/tooling branch. Review retention
  decisions before any deletion; retain test fixtures instead of user data.
- Codex should start from verified release base after quota restoration, review
  the completed build receipt, and use the above test matrix for hardware QA
  once owner and resources agree. No duplicate build.
- Separate accessibility patch under review; do not assume merged. Record
  exact branch/commit and direct tests here after verified.

### 12:06 PHT, Klaud tooling check

- Dry-run checked all 32 named test files exist (22 mobile, 10 admin); no Flutter
  command executed. Five Python runner tests passed: dry-run, missing source,
  SDK mismatch, mock defines / environment isolation and unexpected lockfile
  change. These use mocked process execution and do NOT count as Flutter tests.
- `python -B -m unittest discover -s scripts -p test_run_evaluator_checks.py -v`
  passed 5/5. `python scripts/run_evaluator_checks.py` exited 0. Flutter run
  intentionally not started on resource-constrained PC; no phone or backend.
- This branch is a review-only acceptance and QA tool, not a new APK.

### Accessibility review checkpoint (2026-12-28, ~12:24 Manila)

Published isolated review branch `klaud/evaluator-accessibility` at
`1d06c452446b910502140582a959cbe236ccb66b` (base c56cc66, tree
5e703a84503205cf653d56a77c9b97393735b4af). No merge into the release branch.

- Three-second hold preserved. Native tap/keyboard semantics alternate opens
  the same reason selection plus explicit confirmation, not a direct send.
  Cancel and same-frame duplicate activation/confirm are guarded. Both active
  trip panels keep safety controls reachable in their collapsed footer.
  Updated help copy; server contract and wording about emergency services
  unchanged. No need to reimplement this patch on Claude's backend branch.
- Flutter 3.44.9/Dart 3.12.2, 218 package archives verified from lockfile,
  offline locked resolution. Red baseline: 4 existing SOS tests passed,
  2 proposed alternative tests failed for missing activation; compact live
  rider and driver fixtures exposed unavailable hit targets. Final exact
  commit 23/23 core SOS/active-trip/resizable-modal tests passed; analyzer
  clean. Earlier 136 layout/support tests passed before final driver footer
  addition, so rerun those to cover latest tip.
- At forced 200% system scaling, 41/48 narrow-screen cases passed; seven
  reported overflow, so global 130% cap remains unchanged. Separate layout
  follow-up underway. Not certified: physical TalkBack, keyboard/IME on real
  Android, system scaling, hardware GPS, live safety delivery, APK/runtime.
- Bundle hash confirmed on local transfer; exact commit reviewed and remote
  ref verified. Only eight mobile source/test files, no secrets/evaluator
  records, no live backend/phone/Docker/Colab/APK operations.

Claude's independent `claude/backend-admin-followup` now exists remotely;
do not cherry-pick the SOS patch into it before the coordinated merge review.

### Accessibility final review checkpoint (12:47 Manila)

**Use final branch tip `92ea9aaecc3da4ae695925bed86f3ee1f096980c`,
tree `d0fbfef2f282a7daf918c1513da5e6a533c03b38`, not the intermediate
1d06c45 or 4ada5f7 tips alone.** The exact cumulative bundle was checked
against SHA-256, reviewed on the PC, and fast-forwarded remotely. No merge.

- `4ada5f7ed95ccc1c2b80ccb2bbfab60296533f68`: fix eight observed
  enlarged-font layout problems: wrapping chat filters, scrolling empty
  notification and trip states and map fallback, more space for ride
  options and active-rider SOS. Paired phone/tablet and real critical-action
  fixture checks 308/308 passed. The 200% tablet sweep covered 81 fixtures
  across 800x1280, 1280x800, 960x600.
- `578f747b380bb69072a975eeff6603ce0191a9f8`: full suite exposed a
  normal-scale collapsed rider-sheet consent control clipping regression
  after pinning SOS. Restored body space and passed the unchanged consent
  test plus SOS regressions (16/16).
- `92ea9aaecc3da4ae695925bed86f3ee1f096980c`: app now passes system text
  preference to a bounded 200% maximum, preserving the app's four
  100/108/115/130% setting floors, saved values and per-font nonlinear
  preference. Root red/green test confirmed a 16sp font changes from
  20.8 to 32 at system 200%. Preference/root targeted 15/15 passed.
- Exact Flutter 3.44.9/Dart 3.12.2, locked package archives and offline
  resolution in isolated cloud. Full mobile suite on final exact tip:
  **918/918 passed, 0 skips, 0 failures (2m54s, two workers), analyzer clean
  (2.6s).** Synthetic CI map defines, no hosted services, no real credentials.
  The earlier 917 pass/1 failed consent regression was fixed, not waived.
  All 21 changed paths are mobile source or tests; no schema or backend.
- Still pending physical TalkBack, native Android system 200% scaling and
  nonlinear platform behavior, hardware/GPS or battery, real R8 APK and
  actual safety report delivery. No user PC Flutter run, no phones, Docker,
  Colab, DB, rebuild or deployment. Keep 4065 unchanged pending approved
  coordinated integration and device QA.
- Claude's branch `claude/backend-admin-followup` remains independent.
  Review final accessibility tip and its separate commits before any merge;
  avoid duplicating the same changes. Native Codex: keep these files in
  mind for mobile refactoring, do not overwrite the tested SOS/scale fixes.
