# SOS acknowledgment: review notes (2026-12-27)

**Branch:** `klaud/sos-acknowledgment`
**Base:** `cb2e88eb55eff6a7d8bc30c0a391e2ff655f59db` (integration snapshot, includes evaluator changes and the independent SOS refresh lanes).
**Code and tests:** `e2aae6f78b81a5a0270128927a75daf7bbe58ab9`.

Both administrator entry points (global SOS pop-up and Safety detail) call the existing LGU-only `acknowledge_new_sos`. A true result means this request won; false means no change. Nothing regresses the local status to “acknowledged” on the strength of a late reply. A failed transport does not establish who acknowledged anything: read again or retry. TODA “I have seen this” remains local to the session. The existing insert alert and independent recovery reads do not wait on the acknowledgment or the history query.

The displayed wait uses the report creation time and the browser clock while the report is new. The optional **visual** target `--dart-define=SOS_ACK_TARGET_MINUTES=N` is off unless given a positive number. No deadline or service level has been adopted. “Overdue” does **not** escalate, dispatch, send notifications or mean someone has responded. Actual escalation is still the separate existing LGU action. The first recorded acknowledgment on the selected detail is fetched only for LGU: report ID + action, sorted by server timestamp then audit ID, one result; actor display name if available. Later steps cannot change this first receipt. No inference from current status or latest note when history is missing.

**Review scope:** admin controller/repository, the SOS host, the Safety detail and new `sos_ack_status.dart`; updated host tests, new `test/sos_acknowledgment_test.dart`, and a standalone `tool/check_sos_ack_race.py` harness. No schema, RPC, policy, migration, rollout, mobile or production changes. This covers the two console entry points, not every historical/custom client.

## Tests

Run the Flutter commands in `apps/admin_web` with Flutter 3.44.9. Python command is from the repository root on a non-root Linux account with PostgreSQL 16 binaries.

- Tests first: the new controller race expectations failed against the baseline because acknowledgement discarded its boolean result. No test skipped or weakened to obtain green.
- `python3 apps/admin_web/tool/check_sos_ack_race.py`: **9/9 passed**, PostgreSQL 16.16. Real independent connections against a fresh temporary Unix-socket database; tests wait until the second transaction is actually blocked. Both winner orders, same-operator overlap, lost reply/retry, rollback, different incidents, escalation/late acknowledgment, rejected non-LGU sessions, and the winning actor/server timestamp are covered. The tested functions are extracted from the repository; membership/auth and tables are minimal synthetic fixtures, not a full Supabase deployment.
- `flutter analyze`: clean. `flutter test`: 195 passed, 2 existing configuration-gated login tests skipped. `flutter test --no-pub --reporter expanded --dart-define=SUPABASE_URL=http://127.0.0.1:1 --dart-define=SUPABASE_ANON_KEY=ci test/login_failure_test.dart`: both passed against the dummy configuration.
- `flutter test --no-pub --reporter expanded test/sos_acknowledgment_test.dart test/sos_alert_test.dart test/admin_live_updates_test.dart`: **41 passed**. Includes delayed/duplicate inputs across two independently connected controllers, one slow incident concurrent with another, failed response/retry, session rotation, exact first-receipt time, no audit reads for TODA and the existing insert/reconnect guards.
- **Chrome 159.0.8154.113, local synthetic backend:** built a scratch copy of the admin app with `flutter build web --no-pub --no-web-resources-cdn --no-wasm-dry-run --dart-define=SOS_ACK_TARGET_MINUTES=5 --target=lib/local_sos.dart` and drove it with `python chrome_ack.py`. Those two fixture files live outside the app, not on the release branch. All five changed production Dart files matched the code commit. Two independently connected LGU tabs acknowledged the *same* incident from different screens: the synthetic backend held both requests at a gate, returned one true and one false, and produced one audit receipt. The views converged on the same operator and time. The TODA tab was read-only and made no acknowledgment or audit request. No legacy status write or uncaught JavaScript error. An inherited external font fallback attempt was blocked by the browser proxy; the run did **not** pass a zero-external-attempt assertion. No external connection or hosted backend was used. Five screenshots were retained locally. This is separate from the real PostgreSQL collision tests above.

**Not tested:** production Supabase/PostgREST, real accounts/phones, emergency operations, real network latency or notification delivery. A clock or audit read failure does not prove an acknowledgment. No backend migration, live database access, external dispatch or policy approval is part of this change.

## Evaluator follow-ups for Claude (not implemented here)

- Account restrictions: show reason, expiry, and how to contest; test correction/reversal with an audit trail. Confirm who can decide an appeal.
- Document scans: OCR may suggest an expiry; require a human to confirm or correct it before any booking restriction.
- Archive/retention: distinguish hiding, retention, deletion and backups. Reconcile the evaluator’s timelines with the project owner before enabling any deletion.
- Acceptance: test pop-up over another screen, map pin from that report, scoped roles, offline/reconnect and a second operator’s late click. Record observed actions and failures; never treat an acknowledgment as proof that help was dispatched.
