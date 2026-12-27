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
