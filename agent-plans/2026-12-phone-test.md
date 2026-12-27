# Phone test for claude/integration-klaud (December 2026)

Test this branch against a **local** Supabase on your PC, not the hosted project.

## Why not the hosted project

The branch has 9 migrations the hosted database doesn't have: `20261226130000` to `20261226180000` (the evaluator fixes), `20261227090000`, `20261227100000` (earnings and old searches) and `20261227110000` (table grants a new database needs; on the hosted project they change nothing, because its tables kept their old grants). The app calls 17 functions those migrations add. Against the hosted database as it is:

| Area | Against the hosted database |
|---|---|
| Admin site | **Doesn't load.** Its first read asks for `driver_documents.expires_on` and three new functions, so the dashboard fails, SOS alerts included. |
| Login, booking, driver online, offers, trip steps, chat, SOS from a phone, ratings | Work. These use functions the hosted database already has. |
| Earnings, average ratings | Fall back quietly: earnings add up the trips on the phone, ratings show nothing. |
| Driver uploading their own document, Reports and blocks screen, Block this person | Show an error. Nothing is written: the storage rule and the functions they need aren't there. |
| Driver documents screen | Shows an error (asks for `expires_on`). |

Nothing found that writes a wrong record, but a test there makes real trips, real push notifications and real records. So use the local setup below.

## What you need on the PC (once)

- Docker Desktop, running
- Node.js (for `npx supabase`)
- Flutter 3.44.9 and Android platform-tools (`adb`)
- Two Android phones with USB debugging on, and two USB cables
- Your usual `apps\mobile\env.json` and `apps\admin_web\env.json` (map and search keys)

## 1. Get the branch beside your own checkout

```powershell
cd E:\path\to\ArangCada
git fetch origin
git worktree add ..\arangcada-phone-test origin/claude/integration-klaud
$wt = Resolve-Path ..\arangcada-phone-test
```

If that worktree already exists from an earlier round, move it to the newest commit instead, and check that it shows the commit you were asked to test:

```powershell
git -C $wt fetch origin
git -C $wt checkout --detach origin/claude/integration-klaud
git -C $wt log -1 --oneline
```

## 2. Start a local Supabase in its own folder

This keeps the repo's `supabase\config.toml` untouched, because the hosted GitHub link reads that file.

```powershell
$local = "$env:USERPROFILE\arangcada-local"
New-Item -ItemType Directory -Force $local | Out-Null
cd $local
npx supabase@latest init        # answer No to the questions
robocopy "$wt\supabase\migrations" supabase\migrations /E
Copy-Item "$wt\supabase\seed.sql" supabase\seed.sql -Force
npx supabase start
npx supabase status
```

`status` prints the API URL (`http://127.0.0.1:54321`), Studio (`http://127.0.0.1:54323`), and the local anon and service_role keys. These local keys work only on your PC.

If a migration fails during `start`, stop there and send the error.

### Already running from an earlier round

If the local Supabase is already up with the earlier migrations and the three accounts, don't reset it. After moving the worktree (step 1), copy only the new migration files into the scratch folder and apply them:

```powershell
robocopy "$wt\supabase\migrations" "$local\supabase\migrations" /XO
cd $local; npx supabase migration up --local
```

`migration up` runs only the files the local database hasn't recorded yet, so the accounts and test data stay. If it refuses, paste the new file's contents (for this round `supabase\migrations\20261227110000_explicit_table_grants.sql`) into Studio, SQL editor, and run it once. The file only adds grants, so running it twice is harmless.

## 3. Make the three test accounts

Paste the local service_role key when asked, then choose any test password.

```powershell
$sr = Read-Host 'Local service_role key'
$pw = Read-Host 'Password for the three test accounts'
$h = @{ apikey = $sr; Authorization = "Bearer $sr" }
@(
  @{ e = 'admin@arangcada.test';  n = 'Test Admin';  m = '+639170000001' },
  @{ e = 'rider@arangcada.test';  n = 'Test Rider';  m = '+639170000002' },
  @{ e = 'driver@arangcada.test'; n = 'Test Driver'; m = '+639170000003' }
) | ForEach-Object {
  $body = @{ email = $_.e; password = $pw; email_confirm = $true;
             user_metadata = @{ display_name = $_.n; mobile_number = $_.m } } | ConvertTo-Json
  Invoke-RestMethod -Method Post -Uri http://127.0.0.1:54321/auth/v1/admin/users `
    -Headers $h -ContentType 'application/json' -Body $body | Out-Null
}
```

Open Studio, then SQL editor. Paste all of `agent-plans\2026-12-phone-test-accounts.sql` and run it. The last table should show the driver with `driver_ready = true` and `push_off = true`. The file also turns off the two database jobs that post to the hosted push function, so a local test never reaches the hosted project. Offers and trip steps still arrive live; only push notifications stay off. If the phones won't be inside the seeded Calamba test areas, also run the commented block at the end of that file with your own spot.

## 4. Point the apps at the local Supabase

```powershell
$anon = Read-Host 'Local anon key'
$m = Get-Content "$wt\apps\mobile\env.json" -Raw | ConvertFrom-Json
$m.SUPABASE_URL = 'http://127.0.0.1:54321'; $m.SUPABASE_ANON_KEY = $anon; $m.AUTH_CAPTCHA_URL = ''
$m | ConvertTo-Json | Set-Content "$local\mobile.json"
$a = Get-Content "$wt\apps\admin_web\env.json" -Raw | ConvertFrom-Json
$a.SUPABASE_URL = 'http://127.0.0.1:54321'; $a.SUPABASE_ANON_KEY = $anon; $a.TURNSTILE_SITE_KEY = ''
$a | ConvertTo-Json | Set-Content "$local\admin.json"
```

Copy your env.json files into the worktree first if they're only in your own checkout. The two new files stay outside the repo.

## 5. Run both phones and the admin site

Plug both phones in, then run each line in its own PowerShell window:

```powershell
adb devices                                   # note the two serials
adb -s PHONE_A reverse tcp:54321 tcp:54321
adb -s PHONE_B reverse tcp:54321 tcp:54321
cd "$wt\apps\mobile"; flutter run -d PHONE_A --debug --dart-define-from-file="$local\mobile.json"
cd "$wt\apps\mobile"; flutter run -d PHONE_B --debug --dart-define-from-file="$local\mobile.json"
cd "$wt\apps\admin_web"; flutter run -d chrome --dart-define-from-file="$local\admin.json"
```

Run `git -C $wt log -1 --oneline` first: both phones and the admin site must be built from the newest commit of `claude/integration-klaud`. If you moved the worktree, stop any running `flutter run` and start it again, so the admin site isn't an older build.

Use debug builds: only they allow plain HTTP to 127.0.0.1 (`android/app/src/debug`). Phone A signs in as the rider, Phone B as the driver, and Chrome as the admin. Keep the cables in, because `adb reverse` runs over USB. Run the two `adb reverse` lines again whenever a phone reconnects.

## 6. Checklist

Tick each one, and note what you saw when one fails.

1. All three sign in, and nobody is asked for an SMS code.
2. Driver goes online. The admin map shows the driver.
3. Rider books a ride. The driver gets the offer, declines it, and the rider can book again.
4. Rider books again. The driver accepts, arrives, starts and completes. Each step shows on the other phone and on the admin site.
5. Rider and driver chat during the trip, text and a voice note. Both still see the chat after the trip ends.
6. Rider sends an SOS during a trip. The admin site sounds the alert, and the admin can take it up and close it.
7. Driver's Earnings show the completed trip, both Today and All completed trips.
8. Rider opens the receipt from Trips.
9. Driver uploads a document photo and a PDF from Profile, Documents. The admin sees both, opens the PDF, downloads it, and approves it with an expiry date.
10. Admin uploads a document for the driver through the new picker: choose a file, then try Cancel and Escape.
11. With the driver offline, the rider books and closes the app within a minute. The driver goes online. The rider reopens the app after 16 minutes: the search should end with "no driver available" rather than find the driver. (Run this before the block test: once the rider blocks the driver, the search can't find the driver anyway, so a broken cutoff would look like a pass.)
12. Rider rates the driver and blocks them. The rider's next booking doesn't go to this driver.
13. Admin reports, Archive and Audit log open without errors.
14. During a trip, cut the driver's phone off the local database with `adb -s PHONE_B reverse --remove tcp:54321` (or unplug its cable). Wait 30 seconds, then run `adb -s PHONE_B reverse tcp:54321 tcp:54321` again (or plug back in and run it). The trip comes back as it was. Flight mode alone doesn't test this: `adb reverse` runs over the USB cable, so the phone keeps reaching the local database.

## Afterwards

```powershell
cd $local; npx supabase stop
cd E:\path\to\ArangCada; git worktree remove ..\arangcada-phone-test
```

Nothing here touches the hosted database, and none of it goes live until the migrations are applied there, which waits for your yes.
