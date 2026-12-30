# Overlapping-request checks (Dec 29, 2026)

`races.py` (23 checks) and `races2.py` (7 checks) run real parallel connections against a throwaway
local database at the 24-file schema, with made-up accounts. `fix_try.sql` patches three functions the
way the fixes were tried. Usage: `python3 -I races.py <local dbname>`.

| # | Bug | How it showed | Fix |
|---|---|---|---|
| S1 | SOS: a second admin on an old screen can set an escalated report back to acknowledged and erase the note | Every time | Fixed (20261229200000): both take `p_expected_updated_at` and refuse with 22023 if the report changed; the admin site sends the version on screen when the note dialog opened. races2.py also fires both admins at once (one wins, the other is refused) |
| S2 | After-trip SOS resent while the first copy is still saving is told "not sent", though it's saved | 1 in 100 answers | In `create_sos_report`'s unique_violation handler, return the caller's own report for that key and trip first. 600 of 600 answers ok |
| S3 | Cancel then book again at once: one of the two dies as a deadlock | 15 of 70,702 mixed calls | `request_ride` locks the profile `for no key update`. 0 of 91,258 |
| S4 | Driver deletes the account while being offered a ride: deadlock, booking fails | 5 of 25 at exact overlap | `delete_account` locks the driver's availability row first. 0 of 25 |
| S5 | Rating sent twice at once: second gets a raw database error | 47 of 75 answers | `submit_trip_rating` turns unique_violation into its own "already rated" 22023 |
| A1 | App (read, not run): Accept acts on whichever offer is live at the tap, so if one passenger cancels and another's request replaces the card, the tap takes the new ride | By reading `_respondToOffer` and `_tripAction` | Codex: bind the buttons to the offer shown, and ignore taps briefly after the card changes |
| A2 | App (read, not run): Go offline doesn't wait for a location update already on its way, which can put the driver back online on the server | By reading `setDriverOnline` | Codex: let the update in flight settle first |

Small and left as is: a driver suspended at the instant of dispatch can hold an offer for up to 30 s;
accepting it is refused.
