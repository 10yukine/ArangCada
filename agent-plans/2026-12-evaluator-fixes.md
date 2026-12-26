# Evaluator fixes: where this stands (December 26, 2026)

Four branches, each on top of the one before. `claude/eval-4-ratings` holds
everything, including the fixes from a separate review, so test that one.

1. `claude/eval-1-login-uploads`: faster sign-in, document upload, drivers send
   their own documents, renewal, expired documents stop bookings.
2. `claude/eval-2-safety-map`: SOS pop-up on every screen, report coordinates
   that open the map, names and TODA colours on the map.
3. `claude/eval-3-account-rules`: timed suspensions, strikes, disputes, personal
   blocks, five sign-in tries, text size, expiry notices for administrators.
4. `claude/eval-4-ratings`: average ratings, and the review's fixes to 1-3.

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

1. Migrations 20261226130000, 140000, 150000 and 160000. The new console and app
   ask for things these add, so the database goes first.
2. The console, with its new `web/_headers`. New package: `file_selector`.
3. The mobile app.

## Starting values to confirm

- Unpaid fare or damage: booking paused 6 hours. Other reports: no pause.
- The same driver can set off one pause per commuter every 30 days, for a trip
  that ended within 48 hours.
- Three strikes in 90 days marks the account for review. Only a person suspends.
- Expiry notice 30 days ahead. A renewed paper keeps the old one valid for up to
  30 days while it waits for review.
- Five wrong passwords, then 15 minutes, counted per phone or browser.
- An average shows from three ratings, as of last midnight.
- Text size: normal, large (1.15), extra large (1.3).

## Not started

- Reading expiry dates off a photo (OCR). Dates are typed for now.
- Expiry notices as push notifications. They show in the app and the console.
- An expiry date field for uploads an administrator makes.
- Archive and restore with a three-year period, and the audit log screen with
  sign-in and sign-out. Check first where three years clashes with the app's
  shorter deletion rules, the privacy policy and deleted accounts.
- Dark theme in the mobile app. The console has one.
- Opening each TODA drop-down in a browser to see that it lists and saves.

## Not tested

Real phones, the hosted project, map tiles, and the time the security check adds
to a sign-in.
