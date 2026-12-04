# Bike Transit

A Seattle-area bike + transit route planner. Compare biking, bus, and light-rail
options by the tradeoff between **speed and strain**, customize estimates to
your riding ability, and follow a selected route with live GPS navigation.

**Try the [web app](https://tkaman23.github.io/bike_transit/).** Android and web
are tested; iOS configuration is present but untested.

Built with Flutter, Google Maps Platform, OneBusAway (Puget Sound), Firebase
Authentication, and Cloud Firestore.

<img width="202" height="451" alt="image" src="https://github.com/user-attachments/assets/3d368738-89b6-48ec-b515-652897c1dad3" />

---

## Contents

1. [Features](#features)
2. [Route generation](#route-generation)
3. [Setup](#setup)
4. [Running](#running)
5. [Project structure](#project-structure)
6. [Cloud data and privacy](#cloud-data-and-privacy)
7. [Platform notes and limitations](#platform-notes-and-limitations)
8. [License](#license)

---

## Features

### Plan and compare
- Search for places, use a map pin, or start from your current location.
- Compare bike-only, bike + transit, and saved-bike-parking options.
- Tune speed, endurance, hill tolerance, transit use, units, and the
  speed-versus-strain ranking. Changes can be saved as defaults to your account.

### Navigate and personalize
- Follow route progress and turn/stop instructions with live GPS tracking.
- See transit stops and live OneBusAway predictions when available.
- Review trip history and riding statistics. During bike sections, the app
  records aggregate speed, moving time, and incline buckets to personalize
  future estimates.

### Account and presentation
- Email/password and Google sign-in, password reset, profile, and sign-out.
- Light/dark themes, saved bike-parking spots, and recent-place suggestions.
- Branded app icon and splash assets for Android, iOS, and web.

For the detailed routing, timing, and ranking model, see
[Route generation](#route-generation). To regenerate the brand assets, see
`tool/generate_brand_assets_test.dart` and the icon/splash commands in
`pubspec.yaml`.

---

## Route generation

Routes use **Google Maps Platform** for planning and optionally use **One
BusAway (OBA)** to enrich transit details:

1. **Google Routes API**, on its own, can already plan transit itineraries with
   real route numbers, boarding and alighting stops, departure times and stop
   counts. Every route works without OBA.
2. **OneBusAway** (Puget Sound) can add **live departure predictions** and the
   **full list of intermediate stops with times**. Set `OBA_API_KEY` in
   `config/keys.json`; the example uses the shared development key `TEST`, which
   may be rate-limited. Calls are rate-limited, retried once, and optional: if
   OBA is unavailable or can't match a trip, the route keeps Google's schedule
   and the route list says so.

Google can't return a single bike-plus-transit route, so the app stitches
candidates together:

| Candidate | How it's built |
|---|---|
| **Bike only** | Google `BICYCLE` with alternatives. |
| **Transit, by bike** | Google `TRANSIT` with alternatives. Each walking part becomes a bike section; parts of 250 m or more are re-routed with `BICYCLE`. Your bike rides along (King County Metro buses have racks; Link light rail allows bikes). |
| **Bike to a better line** | Places Nearby Search finds up to 2 rail/transit **hubs** at least 800 m away, within your biking range (½ your endurance, max 5 km) and in the direction of travel. You bike to the hub, then take `TRANSIT` from there. |
| **Park at destination** | If you saved a parking spot within 400 m of the destination, you bike there and walk the rest. |
| **Park & ride** | You bike to a saved spot within your endurance range, lock up, and ride transit *without* the bike (total walking ≤ 1.5 km). |

Routes with more than **2 transfers** are dropped, duplicates are merged, and
the **top 5** are shown. Each bike or walk section gets an elevation profile
from the **Elevation API**.

### Time and strain model

Each bike section is cut into pieces of about 100 m.

- **Speed** on each piece = your speed × grade factor × fatigue factor:
  - **Grade factor:** uphill `1 / (1 + 9·grade)`; downhill `1 + min(0.35, 4·|grade|)`.
  - **Fatigue factor:** once your total biking passes your endurance distance,
    speed drops gradually, by up to 25%.
  - **Personalization:** after you record rides, your measured speed on each
    incline range is blended in, counting for more the more you've ridden, up
    to 80%.
- **Transit time:** you're ready to board after a 2-minute bike-loading buffer
  (1 minute without a bike), then wait for the departure (OBA live time if
  known). If you'd arrive too late, the route assumes the next vehicle and adds
  15 minutes.
- **Strain** = flat km + climb ÷ 100 m × (1.5 − hill tolerance), multiplied
  once you're past your endurance distance. Walking adds 0.4 per km; transit
  adds nothing.
- **Score** (lower is better), where `w` is your speed-vs-strain setting.
  Strain is measured against your own endurance distance, so effort well
  within your ability costs little:

  ```
  score = w · time / fastestTime  +  (1 − w) · (1 + strain / enduranceKm)
  ```

### APIs used

| API | Used for |
|---|---|
| Maps SDK (Android/iOS/JS) | The map itself |
| Places API (New) | Autocomplete, place details, nearby transit hubs |
| Geocoding API | Typed addresses, naming dropped pins |
| Routes API (`computeRoutes`) | Bike, transit and walking routes |
| Elevation API | Terrain graphs, climb, strain, incline telemetry |
| OBA `stops-for-location`, `arrivals-and-departures-for-stop`, `trip-details` | Live departures and full stop lists |

---

## Setup

### Prerequisites

- Flutter with Dart **3.13.7 or newer** (`pubspec.yaml` sets the Dart SDK
  constraint). The GitHub Pages build currently uses Flutter 3.47.8.
- A Google Cloud project with the Maps, Places, Routes, Geocoding, and
  Elevation APIs enabled and billing configured.
- A Firebase project with Authentication and Cloud Firestore enabled.
- For Android, Android Studio or another Flutter-capable IDE and a connected
  device/emulator. For iOS development, a Mac with Xcode is required.

### 1. API keys

Keys never go in tracked files. Copy the example file and fill it in:

```bash
cp config/keys.example.json config/keys.json
```

```json
{
  "GOOGLE_API_KEY": "Google key for Maps, Routes, Places, Geocoding, Elevation, and Firebase",
  "OBA_API_KEY": "TEST"
}
```

The current app expects one `GOOGLE_API_KEY` for Google Maps SDKs, Routes,
Places, Geocoding, Elevation, and Firebase. Google API requests are made from
the client, so the key is included in web and native builds and must not be
treated as a secret. Restrict it in Google Cloud to only the APIs this app uses,
set quotas and billing alerts, and monitor usage. A single key is shared across
web, native, and REST requests, so a single application restriction may block
some legitimate requests. If you need stronger platform-level restrictions,
split keys by platform/use and update the app configuration before applying
them; do not put privileged server credentials in a client build.

`config/keys.json` is git-ignored, and each platform reads it from there:

- **Dart code:** `--dart-define-from-file=config/keys.json`. VS Code does this
  automatically through `.vscode/launch.json`.
- **Android:** `android/app/build.gradle.kts` puts the key into the manifest
  placeholder `${GOOGLE_API_KEY}`. It also generates the git-ignored
  `android/app/google-services.json` from `google-services.template.json`.
- **iOS:** create `ios/Flutter/Secrets.xcconfig` containing
  `GOOGLE_API_KEY=your-key` (git-ignored). `Info.plist` → `AppDelegate.swift`
  reads it.
- **Web:** the Maps JS script is added at startup from the build-time key.

For live OneBusAway data, email `oba_api_key@soundtransit.org` and replace
`TEST` with your personal `OBA_API_KEY`. OBA is the only service that does not
use `GOOGLE_API_KEY`.

The GitHub Pages workflow reads `GOOGLE_API_KEY` and `OBA_API_KEY` from
repository Actions secrets.

### 2. Firebase / Firestore

- Firebase project: `project-52242ff7-f3b2-4a18-bde`.
- Firestore (Native mode) is created in **us-west1**.
- The security rules in `firestore.rules` let each signed-in user read and
  write only their own `users/{uid}` tree. To redeploy them:

  ```bash
  firebase deploy --only firestore:rules
  ```
- **Google sign-in on Android** also needs your debug/release SHA-1
  registered in the Firebase console (`google-services.json` currently has no
  OAuth client).

### 3. Location

Android location permissions are declared in the manifest, and iOS has
`NSLocationWhenInUseUsageDescription`. On an emulator, put the GPS in Seattle:

```bash
adb emu geo fix -122.3331 47.6097
```

---

## Running

From the repository root, install packages and run the checks:

```bash
flutter pub get
flutter analyze
flutter test
```

Run on a connected Android device/emulator:

```bash
flutter run --dart-define-from-file=config/keys.json
```

Run the web app locally:

```bash
flutter run -d chrome --dart-define-from-file=config/keys.json
```

In VS Code, press **F5** with the **Bike Transit** launch configuration; it
passes the keys file automatically.

---

## Project structure

```
lib/
  main.dart                     Bootstrap, Firebase, providers, routes
  firebase_options.dart         Firebase platform options
  constants/                    API config, route constants, themes, map styles
  models/                       Places, preferences, routes, trips, statistics
  services/                     Google/OBA APIs, routing, auth, cloud, location
    api_client.dart             Shared HTTP client
    web_*                       Web-only Maps/elevation loaders and adapters
  state/                        ChangeNotifier controllers
  utils/                        Geographic and display-format helpers
  views/                        Login, map, bottom sheet, profile
  widgets/                      Search, route cards, options, navigation, auth
test/                           Unit and widget tests
assets/branding/                Source images for app icon and splash screens
tool/                           Brand-asset generation test
android/                        Android app and Google services template
ios/                            iOS app configuration
web/                            Web entry point, manifest, and icons
firestore.rules                 Per-user Firestore security rules
```

## Cloud data and privacy

| Path | Fields |
|---|---|
| `users/{uid}` | `bikeSpeedKph`, `enduranceKm`, `hillTolerance` (0–1), `transitEnabled`, `units` (`imperial`/`metric`), `speedStrainWeight` (0–1), `createdAt` |
| `users/{uid}/bikeParking/{id}` | `name`, `lat`, `lng` |
| `users/{uid}/recentPlaces/{placeKey}` | `name`, `address`, `placeId`, `lat`, `lng`, `lastUsedAt` |
| `users/{uid}/trips/{id}` | `startedAt`, `endedAt`, `origin`, `destination`, `bikeDistanceM`, `transitDistanceM`, `durationS`, `sections`, `ride { movingTimeS, avgSpeedMps, climbM, gradeBuckets[{fromPct, meters, seconds}] }` |

A rider with no `users/{uid}` document is treated as a **new user**. Statistics
are calculated from `trips` rather than stored, and the dark-mode choice is
saved on the device only.

The app requests location access to plan from the rider's current position and
to provide live navigation. Search, geocoding, routing, elevation, and transit
requests send the relevant place/route data to Google Maps Platform and, when
configured, OneBusAway. For signed-in users, Firestore stores preferences,
saved parking, recent places, trip endpoints and summaries, and aggregate
ride telemetry. Live GPS fixes are used for navigation; trip records store
summary data rather than a continuous GPS breadcrumb trail. Firestore rules
limit access to each signed-in user's own data.

The app currently has no in-app account or cloud-data deletion flow. Before
public distribution, provide a privacy policy and a way for riders to request
account and data deletion.

## Platform notes and limitations

- **Android** and **web** are tested; iOS configuration exists but is untested.
- **Web specifics:**
  - Elevation goes through the Maps JavaScript `ElevationService`, because the
    Elevation REST API doesn't allow browser (CORS) requests.
  - Your location and saved parking spots are drawn as colored dots, because
    web maps ignore marker colors.
  - Everything drawn over the map uses `pointer_interceptor`, so clicks don't
    fall through to the map.
  - Google sign-in uses Firebase's popup flow.

## Known limitations

- **Getting back on track:** if you leave the route, navigation keeps snapping
  you to the nearest point of the planned route; it doesn't re-plan.
- **OBA rate limits:** when the shared `TEST` key is used, it may be throttled.
  Routes then fall back to Google's schedule times and the route list says so.
- **Heading-up mode** needs a compass sensor. Emulators usually don't have one,
  and the app tells you so.
- **iOS** setup (the `Secrets.xcconfig` key path) is in place but untested,
  because development happens on Windows.
- **Google sign-in on web** is configured (client ID in `web/index.html`) but
  was not exercised end to end, because the popup needs a person to complete it.

## License

No `LICENSE` file is currently included. If you intend to allow reuse or
contributions under an open-source license, choose and add a license file.
