<p align="center">
  <img src="apps/mobile/assets/branding/arangcada_app_icon_organic.svg" width="112" height="112" alt="ArangCada app icon">
</p>

<h1 align="center">ArangCada</h1>

<p align="center">
  <strong>Tricycle booking and dispatch for Calamba City, Philippines.</strong><br>
  Check the fare, request a ride and share your trip with someone you trust.
</p>

<p align="center">
  <img alt="built with Flutter" src="https://img.shields.io/badge/built_with-Flutter-1262D0?logo=flutter&amp;logoColor=white">
  <img alt="app Dart" src="https://img.shields.io/badge/app-Dart-0175C2?logo=dart&amp;logoColor=white">
  <img alt="functions TypeScript" src="https://img.shields.io/badge/functions-TypeScript-3178C6?logo=typescript&amp;logoColor=white">
  <img alt="web JavaScript" src="https://img.shields.io/badge/web-JavaScript-F7DF1E?logo=javascript&amp;logoColor=white">
  <img alt="database SQL" src="https://img.shields.io/badge/database-SQL-4169E1?logo=postgresql&amp;logoColor=white">
</p>

<p align="center">
  <a href="https://arangcada.app/download">Android builds</a> ·
  <a href="#features">Features</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="ARCHITECTURE.md">Architecture</a> ·
  <a href="https://github.com/10yukine/ArangCada/releases">Releases</a>
</p>

ArangCada connects commuters, tricycle drivers and local transport administrators
from the first ride request to drop-off. It began as a self-funded capstone at
National University Laguna and is intended for donation to Calamba City.

> **Internal testing only.** ArangCada is an independent project without City Hall sponsorship.

## Features

| For | Capabilities |
| --- | --- |
| Commuters | Pickup and destination search, fare previews, ride requests, driver tracking, trip chat, trip history and safety reports |
| Drivers | Availability controls, ride offers, pickup and trip updates, commuter chat and trip records |
| Administrators | Driver verification, transport-area management, dispatch oversight, trip records and safety-report review |
| Shared-link viewers | Browser-based tracking for a shared ride, without installing the mobile app |

### Sample fare

Two passengers request an **Espesyal** (private) trip. For a distance of
**2.4 km**, the [fare calculator](apps/mobile/lib/domain/fare/fare_calculator.dart)
rounds up to the 3 km row of the [Calamba fare matrix](apps/mobile/lib/domain/fare/fare_matrix.dart).
At the full rate, the fare is **₱68 for both passengers together** before
any app or pickup charges.

Bookings currently support **1–4 passengers** and **cash only**. Digital
payments are disabled. Safety reports go to transport administrators and
do not contact emergency services.

## Built with

| Component | Technologies |
| --- | --- |
| [Android app](apps/mobile) and [admin console](apps/admin_web) | Flutter, Dart, Riverpod and go_router |
| [Backend](supabase) | Supabase Auth, PostgreSQL with PostGIS and row-level security, Realtime, Storage and TypeScript Edge Functions |
| Maps and routing | MapLibre, MapTiler, OpenStreetMap and openrouteservice, with optional Google Maps and Routes support |
| Push notifications | Firebase Cloud Messaging |
| [Ride tracking](apps/track_web) and [public pages](apps/web) | HTML, CSS and JavaScript |

## Getting started

Clone the repository with Git.

```sh
git clone https://github.com/10yukine/ArangCada.git
cd ArangCada
```

Start each example below from the repository root.

### Check ride tracking without credentials

With Node.js 24 and npm installed, run the tracking tests. They cover how
the page refreshes and displays a shared trip. No package install is needed.

```sh
cd apps/track_web
npm test
```

See the [tracking guide](apps/track_web/README.md) to serve the page locally.

### Run the Android app

1. Install Flutter with Dart 3.12.2 or a compatible 3.x release and the Android
   SDK. Connect a device or start an emulator, then run `flutter doctor`.
2. Follow the [mobile handover guide](apps/mobile/HANDOVER.md) to configure
   your own Supabase project, maps, routing, sign-in and Firebase services.
   Place your Firebase configuration in `apps/mobile/android/app/google-services.json`.
3. Copy [the mobile template](apps/mobile/env.json.example) to
   `apps/mobile/env.json` and fill in the client values. Then run the app.

```sh
cd apps/mobile
flutter pub get
flutter run --dart-define-from-file=env.json
```

To test dispatch, sign in as an approved driver on one device and go online.
On a second device, sign in as a commuter, choose a pickup in the driver's
service area, select a destination and confirm the request. Accept the offer
on the driver device and check that both devices show the trip updates.

### Run the admin console

Use Flutter with Chrome. Copy [the admin template](apps/admin_web/env.json.example)
to `apps/admin_web/env.json` and enter your project's public client values.
Sign in with an account that has an administrator profile in that project.

```sh
cd apps/admin_web
flutter pub get
flutter run -d chrome --web-port 58080 --dart-define-from-file=env.json
```

## Configuration and handover

Recipients must provide their **own service accounts, API keys, billing,
notification configuration and signing credentials**. Personal developer accounts,
service credits and ongoing hosting or support are not included in the source handover.

Keep secrets and real service configuration out of Git. Never place a Supabase
service-role key in a mobile or public web client. Compile-time client keys can
be extracted from a built app; handover builds must use recipient-owned configuration.

- [Mobile handover and acceptance checklist](apps/mobile/HANDOVER.md)
- [Security boundaries](SECURITY.md)
- [System architecture](ARCHITECTURE.md)
- [Setup and verification scripts](scripts)

## My contribution

I developed the concept for ArangCada and led the visual design. I made the
final decisions about how the app looks and works, integrated the code and
verified the implementation.

I used AI assistants to help write and refine code, troubleshoot issues,
review changes and prepare tests and documentation.

## Acknowledgments

ArangCada builds on the open-source libraries and services listed in its
component manifests. Map data is provided by OpenStreetMap contributors, with
map and routing services supplied by the configured providers. Third-party
licenses and required attribution remain applicable.

## License and branding

This repository does not include a general source code license.

The ArangCada logo is © 2026 Joshua Gabriel C. Adia. All rights reserved.
No license is granted to use the logo or the ArangCada name outside this
project, including in forks or copies of this repository.
