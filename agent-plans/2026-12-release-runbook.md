# ArangCada release runbook (database, functions, admin site, app)

Written Dec 29 for readiness-plan B8. Every step needs Joshua's own yes at
the time. Nothing here has been run on live. `<project-ref>` stands for the
live project's reference; don't write real keys or addresses in this file.

## Before the window
1. Policy and Terms text approved and published (policy draft in
   agent-plans/2026-12-retention-policy-draft.md). Block, unblock and
   deletion lines start the moment their files are applied, with no switch.
2. Run `scripts/preflight_live.sql` (read-only; regenerate it with
   `python3 scripts/preflight_live.py` from a local main database first).
   Every row must read ok, except the expected "NOT SET" for
   `fcm_dispatch_url` until step 3. Note the first-morning expiry count.
3. Set this project's push address once, in the SQL editor:
   `select vault.create_secret('https://<project-ref>.supabase.co/functions/v1/dispatch_fcm', 'fcm_dispatch_url');`
   Without it, 20261229150000 stops on purpose (pushes would otherwise stop).
   A staging copy leaves it unset, so it never calls live.
4. Confirm whether a merge to main deploys migrations by itself. If it does,
   nothing merges to main before the window.
5. Don't delete any user from the dashboard within 10 minutes of their last
   ride: that bypasses `delete_account` and takes away the other person's
   after-trip SOS.

## The window (no active trips)
1. Back up, and check the backup opens.
2. Deploy `dispatch_fcm` first. The old one ignores expiry notices while the
   new database marks them sent, so they would be lost.
3. Apply the pending migration files in order, each with
   `set lock_timeout = '5s';`. If one stops on lock time, wait and rerun that
   file. Run the 4063 contract after the last file (and the candidate's).
4. One synthetic trip and one synthetic SOS, with the admins told first.
5. Admin site: Safety, Archive and Audit pages load; a synthetic after-trip
   SOS rings and shows "Sent after the trip ended".
6. App: two phones, then the pilot group, then everyone. Raise
   `min_mobile_build` only after 48 hours with no failed SOS.

## When something fails
| Failure | Do this |
|---|---|
| A file fails part-way | It rolls back as a unit unless it has its own `commit`. Fix the cause and carry on from that file. Build 4063 keeps working meanwhile. Keep the old admin site. |
| A connection drops in a file with its own `commit` | Check whether its objects exist; if so, mark it applied. Don't rerun it blindly. |
| "... changed; review" | A function was edited on live. Rewrite that patch against the live text and rehearse again. |
| Serious fault before traffic reopens | Put the old admin site back, then restore the backup. |
| Serious fault after traffic reopens | Fix forward with the switches below. A restore would erase SOS reports, trips and audit lines written since. |

## Fix-forward switches (each rehearsed in supabase/tests/132_release_switches_test.sql)
- Close the after-trip SOS window (owner, SQL editor):
  `create or replace function public.sos_after_trip_window() returns interval language sql immutable set search_path = '' as $$ select interval '0 minutes' $$;`
  Account deletion then waits for nothing either.
- Switch a retention kind off (LGU admin):
  `select public.set_retention_setting('<kind>', '<period>', false);`
- Stop automatic pauses (LGU admin): `select public.set_account_rules(0, 0, <strikes>);`
- Unschedule a job (owner, hosted only; not rehearsable locally):
  `select cron.unschedule('document-expiry-notices');` (also
  `apply-account-schedule`, `close-stale-searches`).
- Stop all pushes from the database (owner): delete the `fcm_dispatch_url`
  Vault secret. Trips keep working; nothing is marked as sent.
- Never schedule the document file clean-up before its own approval: deleted
  files can't come back.

## Not covered locally
pg_cron, pg_net, Vault, Storage rules, sign-in and live streams need the
hosted rehearsal (readiness plan section 4, step 4).
