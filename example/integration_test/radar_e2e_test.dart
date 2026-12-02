// End-to-end tests: the real plugin, native SDKs and Radar API, on a simulator
// or emulator. Run with scripts/e2e.sh; see example/README.md.
//
// Assertions check meaning and shape (the user we set, coordinates we sent),
// not a project's own content, so any fairly standard project passes. Some
// tests check Radar's global data for fixed points, such as the address and
// regions for the test location. Requests throw RadarException on a failure
// status, so a call that returns succeeded.
//
// Most methods have a test with every optional argument and one with only the
// required ones. Dart leaves out null arguments, so the two exercise different
// bridge code: reading a passed value, and handling a missing one.
//
// This is the only entry point: each file in groups/ declares one feature's
// tests, and main calls them in order. Integration tests on a device build
// and launch each *_test.dart file separately, so one entry point keeps the
// suite to one build. Within a feature, a method with several tests gets its
// own group; otherwise the test name starts with the method, so
// `--plain-name <method>` finds every test for it.

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_radar_example/environment.dart' show setRadarHosts;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'groups/address_validation.dart';
import 'groups/context.dart';
import 'groups/events.dart';
import 'groups/geocoding.dart';
import 'groups/initialize.dart';
import 'groups/platform_specific.dart';
import 'groups/routing.dart';
import 'groups/search.dart';
import 'groups/tracking.dart';
import 'groups/trips.dart';
import 'groups/user_state.dart';
import 'groups/verified_tracking.dart';
import 'support/e2e_config.dart';
import 'support/e2e_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final e2e = E2EContext();

  group('Radar e2e', skip: E2EConfig.skipReason, () {
    setUpAll(() async {
      await setRadarHosts(
        host: E2EConfig.host,
        verifiedHost: E2EConfig.verifiedHost,
      );
      await Radar.initialize(E2EConfig.publishableKey);
      await Radar.setLogLevel(RadarLogLevel.debug);
      await Radar.setAnonymousTrackingEnabled(false);
      await Radar.setUserId(e2e.runId);
      await Radar.setDescription(e2e.description);
      await Radar.setMetadata(e2e.metadata);
      // ignore: avoid_print
      print('flutter_radar e2e userId: ${e2e.runId}');

      // On a cold Android emulator, a request at medium accuracy (the
      // default) gets no location until a high-accuracy request has gotten
      // one, so tests that use the device location would fail with
      // ERROR_LOCATION when run alone.
      if (await hasLocationPermission()) {
        await Radar.getLocation(
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
        );
      }

      await e2e.loadGeofences();
    });

    tearDownAll(() async {
      await Radar.stopTracking();
    });

    userStateTests(e2e);
    trackingTests(e2e);
    verifiedTrackingTests(e2e);
    geocodingTests(e2e);
    searchTests(e2e);
    contextTests(e2e);
    routingTests(e2e);
    eventsTests(e2e);
    addressValidationTests(e2e);
    platformSpecificTests(e2e);
    tripsTests(e2e);
    // Late: see mockTrackingTests.
    mockTrackingTests(e2e);
    // Last: see initializeTests.
    initializeTests(e2e);
  });
}
