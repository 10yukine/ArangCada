# Draft: privacy policy section 8 under the mixed choice (not published)

For Joshua's review. The live policy is apps/web/public/policy.html, left
unchanged. These rows would replace the matching rows in section 8 once he
approves the wording and the periods are switched on.

| Data | How long | What happens then |
|---|---|---|
| Driver position while online | Until 48 hours after the driver was last seen offline | The saved position is cleared. The driver's record stays. |
| Trip pickup and destination | 29 days from the ride request | Coordinates cleared, names replaced with "Pickup" and "Destination". Fares and participants stay. |
| SOS reports and complaints | 3 years from when the report was closed (resolved or dismissed). Open reports are kept until closed | The report, any answer to it and its archive entry are deleted. |
| Driver documents | Approved documents in use: while the driver is registered. An approved document replaced by a newer one: 3 years from the replacement. A replaced document that was never approved: deleted once the new one is saved | Files are deleted from private storage. |

Still to decide before this is final (Joshua):
- When the 3 years start (above: from closing, and from replacement).
- Approved documents when a driver deletes their account (today every file
  is removed at once, which is shorter than 3 years).
- Whether a location attached to an open safety report should be kept
  longer (today that location sits on the report and follows the report's
  period, not the 48 hours).

## Audit lines (Joshua, Dec 29: "Log both")

Draft sentences for section 11 (account deletion) and the blocking help:

- "When you delete your account, we record only that an account was
  deleted and when. The record does not say whose account it was."
- "If you block or unblock someone, LGU administrators can see who blocked
  or unblocked whom, and when. TODA administrators can't. They do not see a
  reason, because none is asked for." (Corrected Dec 29: the audit log is
  readable by LGU admins only, `is_admin`; tested in
  supabase/tests/131_readiness_matrix_test.sql.)

## SOS after a trip (Joshua, Dec 29: "Allow 10 minutes")

The privacy policy needs no change: the same report data is kept, and the
report still points to its ride. The Terms of Service section 7 says the
SOS feature is "tied to an active ride". Proposed wording when the app
change ships:

- "...a safety concern tied to an active ride, or to a ride that ended or
  was cancelled in the last 10 minutes. You can send one such report per
  ride after it ends."

## Account deletion waits 10 minutes after a ride (readiness plan B4)

From 20261229140000, `delete_account` refuses while the after-trip SOS
window of a ride you shared is open. Proposed line for section 11:

- "If your last ride ended less than 10 minutes ago, you can delete your
  account once those 10 minutes have passed, so that the other person on
  the ride can still send a safety report."

## Location sharing with the app closed (build 4067)

**Approved by Joshua on Dec 30, 2026** (this line only). It is now in apps/web/legal/PRIVACY_POLICY.md
section 3 and in apps/web/public/policy.html on claude/backend-admin-followup, not published yet. The
"Last updated" and effective dates stay as they are until the day it's published, which sets the real
date. The keeping periods and the other sentences in this draft are still waiting for his decision.

Checked against codex/alpha8-hold-integration 376641f. Android only: a visible notification keeps the
driver's sharing on after they accept. Added to section 3, right after "...they send
location updates for rider tracking":

- "On Android, once a driver accepts a ride, this can continue while the screen is locked or the app is
  closed. A notification stays visible while it does. This background sharing stops when the ride ends
  or is cancelled, or after 15 minutes without a successful update. Drivers can prevent it by turning
  off the app's notifications or location permission."

Turning off notifications leaves sharing on only while the app is open. Turning off location
permission stops it altogether. Publish this before 4067 reaches drivers; it doesn't depend on the
database update.

## What has to be decided and published before the database update

These lines take effect the moment their files are applied, with no switch:
block and unblock lines (20261229110000, 120000), the nameless deletion line
(110000), the 10-minute deletion wait (140000) and the after-trip SOS
(130000, visible only once the app ships it). The published policy.html and
Terms are unchanged on purpose: Joshua approves the periods and this text.
New deletions stay switched off and unscheduled until then.

