# flutter_radar_example

## End-to-end tests

`integration_test/radar_e2e_test.dart` runs the real plugin, native SDKs and
Radar API on a simulator or emulator. It covers most of the API that works
with a publishable key:

- local state, such as the user fields, product and language
- tracking with an explicit or a device location, including starting and
  stopping tracking with preset and custom options
- the `onLocation`, `onClientLocation` and `onLog` callbacks
- geocoding, search, context, routing, conversions and address validation
- trips
- the platform-specific methods, such as the app lifecycle logs, which only
  check that each call completes
- with geofences in the project: geofence entry and exit events and
  `onEvents`, accepting and rejecting events, and trips to geofence
  destinations, including multi-leg trips

The `trackVerified` tests also run when verified tracking is enabled, and the
geofence tests when the project has geofences tagged `e2e-test` (see Setup).
Methods that need extra hardware or project setup, such as beacons, aren't
covered.

### Setup

1. Create a Radar project to test against, or pick an existing one, and set it
   up as described in [Project setup](#project-setup).
2. Copy `.env.e2e.example` to `.env.e2e` (gitignored) and set
   `RADAR_PUBLISHABLE_KEY` to the project's publishable key. A test key is
   recommended. To test against staging or a local server, set `RADAR_HOST` and
   `RADAR_VERIFIED_HOST` too.
3. To run the verified tracking tests, set `RADAR_E2E_VERIFIED=true`. The hosts
   must be production: the bundled fraud SDK can't yet override its payload
   encryption key for other servers.
4. To build the example app for iOS, use Flutter 3.50 or later. With an older
   version, the checkout folder must be named `flutter_radar`
   (`git clone <url> flutter_radar`), or the build fails with a Swift package
   error. This only affects the example app in this repo, not apps that install
   the plugin from pub.dev.
5. Boot an iOS simulator or Android emulator.

#### Project setup

Most tests pass on any project. The tests in this table need specific project
settings, a plan or geofences:

| Requirement | Needed by | Without it |
| -- | -- | -- |
| `useLocationMetadata` setting | `motion activity` tests | They **fail**: the server leaves `activityType` out of the response |
| `fraud` setting | `verified tracking` tests | Leave `RADAR_E2E_VERIFIED=false` to skip them; with it `true`, they fail |
| `enableRevealRiskEndpoint` setting, along with `fraud` | `revealRisk` test | Skipped |
| `enableMultipleDestinationTrips` setting, and the geofences below | Multi-leg trip tests | Skipped |
| Enterprise plan or trial | `address validation` tests | Skipped |
| No remote tracking options | `startTracking` test `with every option changed` | Skipped: remote options replace the ones the test sets |
| Two geofences (see below) | Geofence event, geofence filter and trip destination tests | Skipped |

For the geofences, create two circle geofences in Manhattan, each with a 100
meter radius, the tag `e2e-test` and its own `externalId`. For example:

- Washington Square Park: 40.7308, -73.9973
- Madison Square Park: 40.7423, -73.9880

Other places work too, as long as the centers are within 10 km of the test
location (40.7342, -73.9911, near Union Square) and at least 500 meters from it
and from each other. To use a different tag, set `RADAR_E2E_GEOFENCE_TAG`.

When a new test depends on a project setting, add it to the table.

### Running

From the repo root:

```sh
scripts/e2e.sh ios <simulator-udid>       # xcrun simctl list devices booted
scripts/e2e.sh android <emulator-serial>  # adb devices, e.g. emulator-5554
```

The script grants the example app location permission and sets the simulated
location (installing the app first if needed), then runs `flutter test` with
`--dart-define-from-file=.env.e2e`. Extra arguments go to `flutter test`, e.g.
`--plain-name trackVerified`.

Without a publishable key, every test is skipped. Without location permission,
only the tests that need device location are skipped.

### Running from VS Code

With the repo root open in VS Code, the Run and Debug links in
`radar_e2e_test.dart` run the whole suite. The tests are in
`integration_test/groups`, but run through `radar_e2e_test.dart`, which has the
`main()` and the shared setup. To run or debug one test, run the suite once,
then pick the test in VS Code's Test view. `.vscode/launch.json` adds
`--dart-define-from-file=example/.env.e2e` and `--no-uninstall` to tests under
`example/integration_test`. Run `scripts/e2e.sh` once per simulator or emulator
first, so the app is installed with location permission and the simulated
location is set. Then pick the same device in VS Code's status bar.

Each run uses a new user ID, `flutter-e2e-<platform>-<epoch ms>`, printed at the
start of the run. Search for it in the dashboard to see the run's tracks, trips
and conversions.

On a simulator or emulator, `trackVerified` returns a token, but `passed` is
usually `false` because attestation fails there. The tests accept either value,
and check that a token that didn't pass has `failureReasons`.

The suite sets the API host with `setRadarHosts` from `lib/environment.dart`,
the same code the app's Settings page uses. It writes the storage keys the
native SDKs read the host from; there is no public SDK API for it. A run
overwrites the host the app last saved; the app rewrites it on its next launch.
