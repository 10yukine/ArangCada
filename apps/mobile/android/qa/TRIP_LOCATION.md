# Android driver trip location

The notification keeps the existing signed-in Flutter engine and driver GPS
publisher alive; it does not log in again or create a second GPS stream. Only
an accepted pickup or in-progress trip assigned to this driver can request it.
The initial request must come from a visible Activity, with precise location,
location services and notifications enabled. If the OS refuses, the driver
can keep the app open. A restored row first seen while hidden needs a fresh,
trip-scoped successful upload from the visible app.

The native channel carries only an opaque generation, never a user/trip ID,
token or coordinates. Confirmed trip location uploads renew a 15-minute
elapsed-time lease; checking it does not. A hidden read and upload each check
the lease. A server rejection, trip/account change, permission loss or expiry
retires the current session. There is no all-time location permission, boot
receiver, repeating alarm, second login, or force-stop/process-death restart.

## Repeatable checks without an Android device

From the mobile app with Flutter 3.44.9 and a populated locked cache:

    flutter pub get --offline --enforce-lockfile
    flutter analyze --no-pub
    flutter test --no-pub --concurrency=1 test/data/remote/android_trip_tracking_test.dart test/data/remote/geolocator_driver_poll_test.dart test/data/remote/driver_availability_lifecycle_test.dart

These exercise the driver Accept UI, existing publisher, synthetic account,
RPC and method-channel replies. They do not run an Android service. The
standalone Kotlin clock checks in this directory use the production lease
class and a deterministic elapsed clock; the command is in that file.

## Before claiming device support

Use a local test backend and reserved test device only when permitted. Check
an idle/offer versus accepted trip, lock/unlock, Recents swipe/reopen, and
notification tap. Verify one GPS publisher and one continuing signed-in
session, visible notification, and that the foreground-only message appears
when precise location, notifications, or the GPS channel are denied. Check a
terminal trip and server rejection while hidden. With uploads prevented,
check the notification, GPS and wake lock at 15 minutes, then reconnect:
stale work must not replay. Test Android 13+ notification denial, Android
14+ while-in-use restrictions, task-manager Stop, force-stop/process death
and device power-saving behavior. Do not expect tracking after force-stop
or process death. Synthetic checks cannot establish real delivery timing,
OEM behavior or battery consumption.
