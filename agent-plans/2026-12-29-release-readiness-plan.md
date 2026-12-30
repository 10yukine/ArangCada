# ArangCada release-integration readiness plan (Dec 29, 2026)

Asked by Joshua from codex/handoff 4b413c3 ("For Claude Duet"). Written plan-only against
264aff6. He then said "fix everything that u can", so the server gaps were fixed on
claude/backend-admin-followup (3d84bc9), and he approved putting this file on GitHub at 5:21 PM.
Nothing is merged, deployed or built. No mobile source, live Supabase, phone or paid resource
was touched. Database results come from throwaway local Postgres 16 with synthetic rows; merge
results come from `git merge-tree`, which writes no branch.

**Verdict: still not ready to integrate for release.** The GitHub pins merge cleanly and build
4063's contract passes after every step of the database update. The mobile blockers and the
steps only Joshua can approve remain.

## 0. Status at 61e00cb, with app candidate 376641f (build 4067)

| Label | Status | Left to do | Owner |
|---|---|---|---|
| B1 final mobile source | **Reviewed, passes**: 376641f | Codex review; phone tests below | Codex, Joshua |
| B2 build number | Closed: 4067 in `pubspec.yaml` and `app_build.dart` | - | - |
| B3 client contract | **Passes on 376641f** | Rerun if the candidate changes | Claude |
| B4 deletion in the SOS window | Fixed, 306f54b | Hosted check | Claude |
| B5 staging calls live | Fixed, 306f54b | Vault secret `fcm_dispatch_url` on live before the update; hosted check | Joshua |
| B6 policy | Draft corrected, 0d06c76. Location line approved Dec 30 and added to the policy source and policy.html | Approve the periods and the other sentences, then publish before the database step, with the real date | Joshua |
| B7 live starting point | Script ready, c83be9d | Run `scripts/preflight_live.sql` on live, on his yes; confirm auto-deploy | Joshua |
| B8 way back | Runbook and switches, c83be9d | Hosted rehearsal | Joshua picks where |
| L1, L2 retention log | Fixed, 6f9e900 | - | - |
| L3 first retention run | Open, retention stays off | Preview approved, one small batch first | Joshua, Claude |
| M1 wording | Fixed, 1adde53 | Push text goes live with `dispatch_fcm` | - |
| M2 lock report | Fixed, c5de741 | - | - |
| M3 deploy order | In the runbook | Review the first-morning notice count | Joshua |
| M4 fixed 10 minutes in the app | Closed: refusal tests for rider and driver, "not sent" and 911 | - | - |
| M5 `ended_at` check | Fixed, 0d06c76 | Live stream check in the hosted rehearsal | - |

Runbook: `agent-plans/2026-12-release-runbook.md`. Totals at 3d84bc9: 1,559 database and 212 admin
tests pass, the no-default-grants check passes, 51 Edge Function tests pass. One file,
admin-onboard-driver, couldn't load there (no access to deno.land) and still needs a run.

### Review of the 4067 candidate (codex/alpha8-hold-integration 376641f)

**Verdict: passes code and test review. Not a release go-ahead**: phone tests and the open rows above remain.

- Scratch merge with claude/backend-admin-followup: no conflict, analyzer clean, 1,095 app tests pass,
  0 fail, 2 skipped (no-map cases, which don't apply when map keys are set).
- SOS hold: the button follows the finger itself. Drifts of 20, 25 and 40 px keep the hold; leaving the
  button, lifting at 2.9 s, a second finger or leaving the app cancels it. Tested on the rider panel and
  driver card. No separate 10 px case; the larger drifts cover it.
- Contract: unchanged from ec1cac4, 210 of 210 on the updated database; test 133 passes.
- **Found and fixed on the server (7385d11):** 4067 ignores a trip update with an earlier `updated_at`.
  The server stamps the transaction's start, so a cancel overlapping an accept could end with the
  earlier time [reproduced on a synthetic database, eligibility check stubbed]. By reading, the driver
  then stays on a cancelled ride; no app test was run. A trigger now keeps the time from moving back.
  So the 26 pending migrations must be live before 4067 is shared.
- **Policy (B6):** 4067 can share a driver's location with the screen locked or the app swiped away.
  The accept card says so. Done: the line Joshua approved on Dec 30 is in section 3 of the policy
  source and policy.html on this branch, not published yet. Publish it before 4067 reaches drivers;
  the "Last updated" date is set on the day it goes up.
- Not checked: the Android location service on a phone (steps in `apps/mobile/android/qa/TRIP_LOCATION.md`),
  the Kotlin lease checks (no Kotlin compiler), and how the app recovers from the race on an old server.

### Review of the client contract (klaud/evaluator-followup c8f95d9)

**Verdict: accepted as the inventory. B3 closes only on the frozen candidate**, as the document
itself says. Checked against ec1cac4, because 5a88c26 and caa1504 aren't on GitHub.

- Confirmed: the ten run-time ride calls, the same ten on 4063, and no other run-time name; 172,
  210 and 217 generated checks; three Edge Functions, four buckets, eight tables and the direct
  writes.
- All ten calls exist with the right argument, return a trip and refuse signed-out people, on
  main's schema and on the updated one. New test 133 (22 checks) now covers these and the other
  parts the generator can't see: feed columns, `ended_at`, `toda_zones.name`, own-profile and
  unblock rights, private buckets. It fails when a call is hidden or a bucket is opened.
- The question about deletion in the SOS window: the Edge Function turns 55000 into a 409 with the
  message, and the app shows that message.
- Left out, answered here. **Push data:** the app reads `type`, `target_role`, `trip_id` and
  `document_type`, which is all `dispatch_fcm` sends; an unknown type opens Trips, or the driver
  home when the push is for a driver. **Cleared records:** emptied trip places read as null
  coordinates, which the feed treats as missing.
- Still unclear: how e90f2b3 relates to caa1504. Pin only the frozen candidate.
- Small app bug found on the way (Codex, low): `supabase_chat_repository.dart:238` reads
  `driver_body_number` from the trip, which has no such column, so chats always say "Verified
  driver" in its place.
- Alpha 8 and the hold fix both branch from the SOS lifecycle line (0d4b0b5), so Alpha 8 has no
  after-trip SOS yet. Since then 376641f joined them.
- Reported there, not checked here [claim]: the hold run had 79 passes and 4 test-teardown
  failures, and Alpha 8 had 1,030 passes with a sheet that jumps. Neither counts as green.

Marks: **[proved]** run today on synthetic data. **[read]** read in code or git.
**[claim]** another agent's note, not seen here.

Pins reviewed: main d6128ac (4063) · 92ea9aa accessibility · 0d4b0b5 SOS lifecycle · ec1cac4 post-trip
SOS · 264aff6 backend/admin. Local only, unseen: 5a88c26 (hold fix), caa1504 (Alpha 8 UI),
e90f2b3 (mobile candidate).

## 1. Blockers, as found at 264aff6

| # | Blocker | Evidence | Owner | Done when |
|---|---|---|---|---|
| B1 | The final mobile source isn't on GitHub. ec1cac4 must not ship alone: hold-only SOS resets after about 18 px of finger movement (finding 7). | [read] 5a88c26, caa1504 and e90f2b3 are on no remote branch. Codex says Alpha 8 is 22 commits touching 11 of the same files [claim]. | Codex, Klaud; Joshua says when to push | One pushed commit holds ec1cac4, the verified hold fix and Alpha 8. Hold tests: 0 failures for rider and driver. |
| B2 | No release build number exists. | [read] `apps/mobile/pubspec.yaml` says 4064 at every pin. Build 4065 was made from a local-only commit (7385cfd). | Codex | The candidate commit itself carries a number of 4067 or higher, used once. |
| B3 | The candidate's server contract is unknown. | [read] `agent-plans/2026-12-client-contract.md` isn't on klaud/evaluator-followup (f7375fd). | Klaud | `contract_rpcs.py --rev <candidate>` passes on the updated schema, plus Klaud's answers on run-time names. |
| B4 | A rider can't send the after-trip SOS if the driver deletes their account in those 10 minutes. | [proved] `delete_account` clears `trips.driver_id`; `create_sos_report` (20261229130000) then refuses with 22023. The app also needs both IDs (`domain/models/ended_trip.dart`). | Claude (server) | `delete_account` refuses either person until 10 minutes after their last trip ended, by the existing 55000 path. Tests: refused at 9:50, allowed at 10:10, rider's SOS accepted meanwhile. No app change needed. |
| B5 | A hosted staging copy would call the live push function. | [read] The live project address is written into `trips_fcm_webhook` (20260919183000) and `send_document_expiry_notices` (20261226180000). The call carries the whole trip row. If the live secret were copied too, real people would get pushes. | Claude (server) | The address comes from a per-project setting. Tests: unset sends nothing; staging traffic shows 0 calls to the live address. No hosted staging before this. |
| B6 | The published policy won't match the server. | [read] Block, unblock and account-deletion logging starts the moment 20261229110000 and 120000 are applied, with no switch. The policy promises pings are cleared in 48 hours, but `location_data` ships off with no schedule. The draft also says TODA admins see block lines; only LGU admins can (`is_admin`). | Joshua decides; Claude edits the draft | Approved policy section 8 and 11 and Terms section 7 are live before the database step. The 48-hour clean-up is on and scheduled, or the promise is reworded. |
| B7 | The live starting point is unverified. | [read] Whether 20261218013800 is applied is unknown. Five live functions are patched by text match and stop the update if they were edited by hand: `can_driver_go_online`, `admin_upsert_driver_document`, `request_ride`, `retry_dispatch` (twice), `delete_account`. Whether Supabase auto-applies migrations on a merge to main is also unknown. | Joshua, or a read-only check on his yes | Preflight in section 4 passes and its output is saved. Auto-deploy confirmed off, or the merge is treated as the database step. |
| B8 | There's no safe way back once people use the new database. | [proved] The restore works, but it drops everything written since, SOS reports included. No undo files exist. | Claude (runbook) | Restore is allowed only before traffic reopens. After that, fix forward with the switches in section 5. Each one rehearsed. |

### Must be fixed before retention is switched on (not before release, since it ships off)

- **L1, wrong name in the audit log [proved].** When retention deletes an approved document,
  the log names the driver as the person who deleted it, with an empty document type
  (`finish_document_file_cleanup`, 20261228120000, not updated in 20261229090000).
  Done when: the line has no person, its own action name and the document type.
- **L2, silent deletion [proved].** `run_retention('reports')` deleted a closed SOS report and
  wrote no log line. Done when: each run leaves one line with kind, count and period, and no
  names. A run that deletes nothing leaves none.
- **L3, never run at scale or on a schedule [read].** Done when: the preview count is saved and
  approved, the first run is one small batch, and a second run right after it deletes only
  what is still due.

### Smaller gaps

| # | Gap | Done when |
|---|---|---|
| M1 | 4063 riders who are paused are told to "Open Reports and blocks in Profile", and drivers to "Tap to send" a renewed paper. 4063 has neither screen [read]. | Admins confirm no strikes and set no expiry dates until the new build is out, or the wording also says to update the app. |
| M2 | The last rehearsal understated locks. Files with their own `commit` were measured after they committed. 20261228090000 locks 11 tables, `trips` and `sos_reports` included, exclusively; the log showed none [proved]. | Rehearsal script fixed. Live step uses `lock_timeout` 5 s and runs with no active trips. |
| M3 | Deploy order: the old `dispatch_fcm` ignores expiry notices, yet the database marks them sent, so they'd be lost [read]. The first run (9 AM) also messages every driver whose licence date is past or within 30 days. | New `dispatch_fcm` goes out before the database. Count of first-morning notices reviewed first. |
| M4 | The app has its own fixed 10 minutes. If the server window is shortened, the button still shows and is refused [read]. | Tested: refusal says "not sent" with the 911 line. |
| M5 | The contract test can't see `trips.ended_at`, because the app reads it through the live stream [proved: 0 mentions]. | One added check that signed-in users can read `ended_at` and that the stream returns it. |

## 2. Merge order

| Step | Merge into a new integration branch | Why here | Check |
|---|---|---|---|
| 0 | Start from claude/backend-admin-followup (Dec 30 S1 commit or later) | Holds main, release-10k's code and all 26 pending migrations | pgTAP and admin suites |
| 1 | codex/alpha8-hold-integration 376641f | Already contains 92ea9aa, 0d4b0b5, ec1cac4, the hold fix and Alpha 8, in a straight line; no conflict | Full mobile suite, analyzer: done on a scratch merge |
| 2 | Build number, regenerated contract test 123 | Must describe the final code | All suites, contract for 4063 and the candidate |

- Backend and mobile change **no file in common**, and ec1cac4 plus 3d84bc9 merges with no
  conflict (tree 006a9f2) [proved]. The only conflict is `agent-plans/2026-12-release-10k.md`
  between claude/release-10k and the backend branch. Keep the backend version.
- Use one merge commit per step, so a step can be reverted alone.
- Draft PRs 4 and 5 are already fully inside this line. Don't merge them; close them once the
  single release PR exists. Merging PR 4 alone would bring part of the migrations to main.
- main hasn't moved since the branches started, so nothing needs rebasing.

## 3. Which app works with which server

| App | Today's database | Update stopped part-way | Fully updated | Database restored |
|---|---|---|---|---|
| 4063 app and admin | Works | Works after each of the 23 files: 172 of 172 checks [proved] | Works; see M1 | Works |
| ec1cac4 app | 17 functions missing; after-trip SOS stays hidden | Complete from 20261229100000 on (210 of 210) | Works (210 of 210) | As today's database |
| New admin site | 17 functions missing | **Safety page can't load** until 20261229130000 | Works (217 of 217) | **Safety page can't load** |
| Final candidate | Unknown (B1, B3) | Unknown | Unknown | Unknown |

These checks cover functions, arguments, columns and access. They don't prove behaviour, live
streams, sign-in, Storage or schedules; those need the hosted rehearsal.

So the order is: `fcm_dispatch_url` in the Vault, `dispatch_fcm`, database, admin site, app. Going back runs the other way:
the admin site first, then the database. Phones can't install a lower build number, so an app
rollback is a new, higher build of older code.

## 4. Staged rollout

Every stage needs Joshua's own yes. A failed check stops the line.

1. **Freeze.** Pins written down, all blockers closed. Nobody pushes to the integration branch
   except for a failed check.
2. **Integrate and test** (section 2). Pass: 0 failures, 0 analyzer issues, 0 unexplained skips.
3. **Local rehearsal** (free, synthetic). Pass: all files apply, 4063 passes after each file,
   the candidate passes at the end, and the restore matches row for row. Also stop the update
   after files 1, 10, 18 and 22 and recover each time.
4. **Hosted rehearsal.** Leave `fcm_dispatch_url` unset there. It needs a place to run: Joshua's Docker day or a free
   project slot. Covers what local Postgres can't: pg_cron, pg_net, vault, Storage rules,
   sign-in, live streams, Edge Functions. Synthetic accounts only, never a copy of live data.
5. **Read-only preflight on live** (`scripts/preflight_live.sql`).
   - Migration list: 104 known versions, plus whether 20261218013800 is there.
   - Each of the five patched functions still holds its expected text exactly once.
   - `driver-documents` bucket: private, 10 MiB, expected file types.
   - Vault has `fcm_webhook_secret`, then `fcm_dispatch_url` is set; auto-deploy on main is known.
   - Active trips, open SOS reports, drivers due an expiry notice.
6. **Policy and Terms go live.**
7. **Database window.** No active trips; back up and test that the backup opens; deploy
   `dispatch_fcm`; apply the files in order with a 5 s lock limit; run the 4063 and candidate
   contracts; make one synthetic trip and one synthetic SOS, with the
   admins told first. Pass: everything green within the
   window, 4063 still books and sends an SOS.
8. **Admin site.** Pass: Safety, Archive and Audit pages load; a synthetic after-trip SOS rings
   and shows its label.
9. **App.** Two phones, then the pilot group, then everyone. Raise `min_mobile_build` only
   after 48 hours with no failed SOS and no new crash.
10. **Retention**, one kind at a time, after L1 to L3.

## 5. When something fails

| Failure | Do this | Never |
|---|---|---|
| A file fails half-way | It rolls back as a unit unless it has its own `commit`. Fix the cause, carry on from that file. 4063 keeps working meanwhile; the admin site stays on the old version. | Deploy the new admin site on a partial update |
| Connection drops in one of the 5 files with their own `commit` | Check whether its objects exist. If so, mark it applied; don't run it again. 17 of the 23 files fail on a second run, 3 of them among these 5 [proved]. | Re-run blindly |
| A patched function was edited on live | The update stops with "... changed; review". Proved with `delete_account`: 16 files stayed, the 17th left nothing behind, 4063 still passed 172 of 172. Rewrite that patch against the live text and rehearse again. | Force the old text back |
| Serious fault before traffic reopens | Restore the backup, old admin site stays | |
| Serious fault after traffic reopens | Fix forward | Restore: SOS reports, trips and audit lines since would be lost |

Switches to rehearse: after-trip window set to 0 minutes; each retention kind off; strike
rules with 0-hour pauses; the three new schedules unscheduled; admin site put back; the
document clean-up never scheduled until its own approval, because deleted files can't return.

## 6. Synthetic QA matrix

Layers: W widget test, D database test, 2C two connections at once, H hosted rehearsal,
P phones. "Old" is main's schema, "New" is all 26 files. Run each row for rider and driver.
AGY owns the hold widget tests now running; use its verified result, don't repeat them.

| ID | Scenario | Server | Layer | Pass when | Today |
|---|---|---|---|---|---|
| H1 | Tap, double tap, 1 s press, 2.9 s hold | either | W, P | Choices never open, nothing sent | AGY retest pending |
| H2 | 3 s hold, moving 10, 25, 40 px inside the button | either | W, P | Opens every time | Fails on ec1cac4; fix local |
| H3 | Slide off by 1 px, second finger, app to background | either | W, P | Resets; next hold starts from zero | AGY retest pending |
| H4 | Hold while the panel can scroll, 320 px screen, 200% text | either | W, P | Hold wins, button fully visible | Pending after Alpha 8 |
| H5 | Phone in a pocket or bag for 10 minutes on a live synthetic ride | either | P | 0 reports sent | Not run |
| A1 | TalkBack double tap, switch access, keyboard Enter and Space | either | W, P | Choices open with no hold; a reason and a confirm are still needed | Widget pass on ec1cac4; phone not run |
| A2 | Sending, sent, not sent, not confirmed | either | P | Each outcome is spoken once | Not run |
| T1 | After-trip SOS at 0:01, 9:50, 10:10 | New | D, W | Yes, yes, refused with the 911 line | D passes at 9:50 and 10:10 |
| T2 | Reason sheet opened at 9:55, sent at 10:05 | New | W, H | Server refuses, clear "not sent" | Widget pass; hosted not run |
| T3 | Phone clock 5 minutes fast, then slow; app resumed at 9:59 and 10:01 | New | W, P | Server time decides | Partly |
| T4 | Completed, rider cancelled, driver cancelled, no driver, trip ended before the update | New | D | First three yes, last two refused | Pass |
| T5 | Other person deletes their account at minute 2 | New | D | Deletion refused until minute 10, SOS accepted | Pass at 3d84bc9 (failed at 264aff6) |
| O1 | Candidate on the old server after a trip | Old | W, H | No after-trip button, no error | Read in code; run it |
| O2 | Candidate on the old server, trip ends with the sheet open | Old | W, H | "Not sent" with 911, no endless retry | Widget pass; hosted not run |
| O3 | 4063 on the new server: book, ride, SOS, rate, delete account | New | H, P | Same as today | Contract only |
| O4 | 4063 stays open while the database is updated mid-session, then a trip ends | Old to New | H, P | The new trip columns cause no crash or reload loop | Not run |
| R1 | Reply lost, then Try again | New | D, W, H | One report, one alarm, "sent" shown | D and W pass |
| R2 | Reply lost, trip ends, retry after minute 10 | New | D, W | The saved report comes back | Pass |
| R3 | Same key twice at the same moment | New | 2C | One report, both get it | Pass |
| R4 | Two different keys after the trip, same person | New | 2C | One saved, one 22023 | Pass |
| R5 | Never reached the server, retried after minute 10 | New | W, H | "Not sent" with 911, never "sent" | Not run |
| R6 | App killed while sending, then reopened | New | P | No false receipt; a new report is possible while allowed | Not run |
| R7 | One rider on two phones, both send after the trip | New | 2C, P | One report; the second phone says one was already sent or time has passed | Not run |
| C1 | Sign out during the GPS wait, and during the send | either | W, H | Nothing sent late; no receipt for the next account | Widget pass |
| C2 | Second account signs in on the same phone inside the 10 minutes | New | W, P | Sees no button or receipt from the first | Widget pass |
| C3 | Rider paused or suspended during a ride | New | H | SOS works until the ride's window closes | Not run |
| C4 | Someone not on the trip, or using another person's key | New | D | 42501, no row | Pass |
| V1 | During-trip and after-trip reports in Safety, pop-up and map | New | H | Alarm within 5 s; only the after-trip one has the label | Admin tests pass; hosted not run |
| V2 | TODA admin of another zone opens Safety | New | D, H | Can't see the report | Database pass; hosted not run |
| V3 | Block, repeat block, unblock, delete an account | New | D | 1, 0, 1 and 1 lines; the deletion names nobody | Pass |
| V4 | LGU admin, TODA admin, rider read the audit log | New | D | LGU only | Pass |
| V5 | Retention deletes a report and a document | New | D | One correct line each | Pass at 3d84bc9 (failed at 264aff6) |
| V6 | Location at 47 and 49 hours, driver online and offline | New | D | Cleared only at 49 hours and offline | Pass |
| V7 | Reporter deletes their account after sending | New | D, H | The report stays, shown as "Deleted account" | Database pass; hosted not run |
| V8 | A document file fails to delete, then succeeds | New | D, H | Archive shows the failure, then one log line | Admin and database tests pass; hosted not run |
| G1 | Update stopped after files 1, 10, 18 and 22, then resumed | Both | D | 4063 passes at each stop; end state equals a clean run | 4063 passes after every file; run the resume drill |
| G2 | Restore with the new admin site still up | Both | H | Runbook puts the old admin site back first | Not run |
| G3 | Staging trip runs through every status | New | H | 0 calls to the live project | Local logic passes; hosted not run |

## 7. Release acceptance

All of these, on one frozen commit:

1. B1 to B8 closed, each with a commit or saved output.
2. Mobile, admin, database, web and Edge Function suites: 0 failures; analyzer clean.
3. 4063 and the candidate: 0 contract failures on the updated schema; 4063 also 0 after every file.
4. Every H, A, T, O, R, C, V and G row passes. V5 may wait only while retention stays off.
5. On two phones: 20 of 20 deliberate holds open, 0 of 20 short touches do, and 10 of 10 lost
   replies end with exactly one report.
6. One full update, interruption, recovery and restore rehearsed on hosted staging, timed.
7. Policy and Terms are live before the database step.
8. Joshua's separate yes for merge, database, functions, admin site, build and rollout.

## 8. Who does what next

- **Codex:** independent review of 376641f. Any new commit needs the suite and contract rerun.
- **Claude:** rerun those checks if the candidate changes.
- **Joshua:** the policy text and periods, phone tests, the auto-deploy setting, the preflight on live, and
  where the hosted rehearsal runs.

## 9. Not checked

Live Supabase in any way. The three local commits. Anything on phones. pg_cron, pg_net, vault,
Storage and sign-in behaviour. The mobile suites weren't rerun today; 955 passes on ec1cac4 is
from the review earlier today. How the Supabase tool records an interrupted file is from general
knowledge, so step 3's interruption drill has to confirm it.

## Race check (Dec 29 to 30)

Run with real parallel connections on throwaway synthetic databases
(scripts/race_checks/, about 70,000 mixed calls). Ride matching held: no
driver got two rides, no double bookings, no broken states.

| # | What could go wrong | Fixed in | Shown by |
|---|---|---|---|
| S1 | A second admin on an old screen sets an escalated SOS back and erases its note | 20261229200000: `update_sos_status` and `update_complaint_status` take `p_expected_updated_at`; the admin site sends the raw time on screen when the note dialog opened and reloads | test 135 (one connection) and races.py |
| S2 | A resent after-trip SOS is told "not sent" though it was saved | 20261229190000 | races.py |
| S3 | Cancel then book again at once deadlocks | 20261229190000 | races.py |
| S4 | Deleting an account while dispatch offers a ride deadlocks | 20261229190000 | races2.py |
| S5 | A rating sent twice at once gets a raw database error | 20261229190000 | races.py |
| T | A late-committing cancel looked older than the accept it replaced | 20261229180000 | test 134 |
| A1 | App: Accept acts on whichever offer is live at the tap, so a replaced card can take the new ride | Codex | by reading |
| A2 | App: going offline doesn't wait for a location update already on its way | Codex | by reading |

S2 to S5 only happen when calls overlap, so only the parallel scripts show
them; test 135 checks what each function now does. Pending files: 26.

