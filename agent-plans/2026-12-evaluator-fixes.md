# Evaluator fixes: where this stands (December 26, 2026)

Six branches, each on top of the one before. `claude/eval-6-dark-theme` holds
everything, including the fixes from two separate reviews, so test that one. It
merges cleanly into main as of commit d6128ac.

1. `claude/eval-1-login-uploads`: faster sign-in, document upload, drivers send
   their own documents, renewal, expired documents stop bookings.
2. `claude/eval-2-safety-map`: SOS pop-up on every screen, report coordinates
   that open the map, names and TODA colours on the map.
3. `claude/eval-3-account-rules`: timed suspensions, strikes, disputes, personal
   blocks, five sign-in tries, text size, expiry notices for administrators.
4. `claude/eval-4-ratings`: average ratings, and the first review's fixes.
5. `claude/eval-5-archive-audit`: archive and restore, audit log with sign-ins,
   expiry dates read from photos, phone notices before a date, an expiry date
   field in the console, and the second review's fixes.
6. `claude/eval-6-dark-theme`: Light, Dark or Phone setting in the mobile app.
   It touches many files, because no color can be `const` any more. Merge it
   last, and leave it out if it clashes with other unpushed work.

## Before a merge

Another copy of the upload work may exist on the owner's PC, not pushed. Compare
it with these before merging:

- `apps/admin_web/web/_headers`, `pubspec.yaml`, `pubspec.lock`
- `apps/admin_web/lib/`: `document_file.dart`, `document_browser_web.dart`,
  `document_browser_stub.dart`, `screens/drivers_screen.dart`,
  `supabase_admin_repository.dart`, `admin_controller.dart`, `models.dart`
- `supabase/migrations/20261218013800_driver_document_file_upload.sql` (the same
  SQL already runs on the hosted project)
- `apps/mobile/lib/`: `features/driver/driver_documents_*.dart`,
  `features/driver/driver_screens.dart`,
  `data/repositories/driver_documents_repository.dart`,
  `data/remote/supabase_driver_documents_repository.dart`,
  `data/providers/repository_providers.dart`

## Release order, only on the owner's yes

1. The server function `dispatch_fcm`. The older one would drop the new expiry
   notices.
2. Migrations 20261226130000 to 20261226180000, in order. The new console and app
   ask for things these add. They were run on a local Postgres 16, not on the
   hosted project. Two parts depend on things only the hosted project has: the
   trigger on `auth.sessions`, and two scheduled jobs (every 5 minutes for
   suspensions, 9 AM Manila for expiry notices). Sign in and out once right after.
3. The console, with its new `web/_headers`. New package: `file_selector`.
4. The mobile app. New package: `google_mlkit_text_recognition` with
   `android/app/proguard-rules.pro`. No Android build was made here, so build a
   release APK and scan one license before anything goes out.

## Starting values

Confirmed by the owner on December 26: 6 hours for an unpaid fare or damage, 3
strikes in 90 days, 5 wrong passwords then 15 minutes, notice 30 days ahead.
The rest below are not confirmed yet.

- Unpaid fare or damage: booking paused 6 hours. Other reports: no pause.
- The same driver can set off one pause per commuter every 30 days, for a trip
  that ended within 48 hours.
- Three strikes in 90 days marks the account for review. Only a person suspends.
- Expiry notice 30 days ahead. A renewed paper keeps the old one valid for up to
  30 days while it waits for review.
- Five wrong passwords, then 15 minutes, counted per phone or browser.
- An average shows from three ratings, as of last midnight.
- Text size: normal, large (1.15), extra large (1.3).
- Phone notices 30 days, 7 days and 1 day before a date, and once after it.
- Theme: light until someone changes it.
- Archived records say "keep until" three years later. Nothing deletes them then.

## Three years against the privacy policy

Archiving hides a record and marks it to keep for three years. The app's own
deletion rules were left as they are, and section 8 of the privacy policy
promises shorter times for some of the same records:

- SOS and complaint reports: 1 calendar year.
- Trips and payments: 1 academic year.
- Driver documents: 30 days after a driver is deactivated.
- Account data: 6 months after the defense.
- Pickup and destination: cleared after 29 days, archived or not.
- A deleted account: its name leaves every kept record at once, archive included.

The owner decides: change the policy, or keep records for the shorter time. The
policy also needs a line about sign-in and sign-out times, which are new. Google's
text reader runs on the phone, but check what its terms ask the Play Store data
safety form to say.

## Checked

- Database 1135 tests, console 155, mobile 602, notification function 3: all pass.
- In a real browser with a fake server: upload, SOS pop-up, map labels, audit log,
  archive, dark theme on six screens, and the TODA lists for filtering, enrolling
  and editing a driver. Each list showed every TODA and sent the chosen one. The
  one in the administrator invite is covered by a widget test only.
- `rider_destination_arrival_test.dart` failed on main because the test was out of
  date: d6128ac clears the last trip's driver marker on purpose. The test is fixed.

## Not tested

Real phones, an Android build, the hosted project, map tiles, the text reader on
real licenses, and the time the security check adds to a sign-in.
