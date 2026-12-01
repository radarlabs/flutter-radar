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

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show Color;

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_radar_example/environment.dart' show setRadarHosts;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_android/shared_preferences_android.dart';

import 'support/e2e_config.dart';

// The point scripts/e2e.sh sets as the simulated device location.
const _nyc = RadarLocation(
  latitude: 40.7342,
  longitude: -73.9911,
  accuracy: 10,
);
// Kilometers from the test location and the geofences, so tracking here puts
// the user outside them.
const _brooklyn = RadarLocation(
  latitude: 40.7039,
  longitude: -73.9867,
  accuracy: 10,
);
const _jfk = RadarLocation(latitude: 40.64189, longitude: -73.78779);

const _callbackTimeout = Duration(seconds: 15);

Future<bool> hasLocationPermission() async {
  final status = await Radar.getPermissionsStatus();
  return status == RadarPermissionsStatus.grantedForeground ||
      status == RadarPermissionsStatus.grantedBackground;
}

const _noPermission =
    'Location permission not granted. scripts/e2e.sh grants it; if running '
    'by hand, grant it on the device first.';

const _paymentRequired =
    'Address validation needs an Enterprise plan or trial '
    '(ERROR_PAYMENT_REQUIRED).';

const _androidSearchPlacesWithoutChains =
    'Known bug (FENCE-3261): the Android bridge throws NullPointerException '
    'when searchPlaces is called without chains.';

/// Checks the regions Radar returns for [_nyc].
void expectNycRegions({
  RadarRegion? country,
  RadarRegion? state,
  RadarRegion? dma,
  RadarRegion? postalCode,
}) {
  expect(country?.code, 'US');
  expect(state?.code, 'NY');
  expect(dma?.code, '501');
  expect(postalCode?.code, '10003');
}

/// Checks that [route] has a distance in [units] and a duration.
void expectRoute(RadarRoute? route, RadarRouteUnits units) {
  expect(route, isNotNull);
  expect(route!.distance!.value, greaterThan(0));
  expect(
    route.distance!.text,
    endsWith(units == RadarRouteUnits.imperial ? ' mi' : ' km'),
  );
  expect(route.duration!.value, greaterThan(Duration.zero));
}

/// The fields of [options], for comparing what was set with what native
/// returns. A map so a failure shows which field differs.
Map<String, Object?> trackingFields(RadarTrackingOptions options) => {
  'desiredStoppedUpdateInterval': options.desiredStoppedUpdateInterval,
  'desiredMovingUpdateInterval': options.desiredMovingUpdateInterval,
  'desiredSyncInterval': options.desiredSyncInterval,
  'desiredAccuracy': options.desiredAccuracy,
  'stopDuration': options.stopDuration,
  'stopDistance': options.stopDistance,
  'replay': options.replay,
  'syncLocations': options.syncLocations,
  'useStoppedGeofence': options.useStoppedGeofence,
  'stoppedGeofenceRadius': options.stoppedGeofenceRadius,
  'useMovingGeofence': options.useMovingGeofence,
  'movingGeofenceRadius': options.movingGeofenceRadius,
  'syncGeofences': options.syncGeofences,
  'beacons': options.beacons,
  'useMotion': options.useMotion,
  'usePressure': options.usePressure,
  'startTrackingAfter': options.startTrackingAfter?.millisecondsSinceEpoch,
  'stopTrackingAfter': options.stopTrackingAfter?.millisecondsSinceEpoch,
  'batchInterval': options.batchInterval,
  'batchSize': options.batchSize,
  if (Platform.isAndroid) ...{
    'fastestStoppedUpdateInterval': options.fastestStoppedUpdateInterval,
    'fastestMovingUpdateInterval': options.fastestMovingUpdateInterval,
    'syncGeofencesLimit': options.syncGeofencesLimit,
    'foregroundServiceEnabled': options.foregroundServiceEnabled,
  },
  if (Platform.isIOS) ...{
    'showBlueBar': options.showBlueBar,
    'useVisits': options.useVisits,
    'useSignificantLocationChanges': options.useSignificantLocationChanges,
    'useIndoorScan': options.useIndoorScan,
  },
};

/// Waits for a location from [Radar.mockTracking], failing after the timeout.
/// A track the SDK started earlier, such as the device-location track iOS
/// sends on startTrip, can arrive first, so this skips other sources.
Future<RadarLocationUpdate> nextMockedLocation(Future<void> Function() start) {
  final received = Completer<RadarLocationUpdate>();
  Radar.onLocation((update) {
    if (!received.isCompleted &&
        update.user.source == RadarLocationSource.mockLocation) {
      received.complete(update);
    }
  });
  addTearDown(Radar.offLocation);
  return start().then((_) => received.future.timeout(_callbackTimeout));
}

/// Fails instead of hanging when a bridge never replies.
Future<T> replied<T>(Future<T> call) => call.timeout(_callbackTimeout);

/// The event of [type] in [result], failing the test if there isn't one.
RadarEvent eventOf(RadarTrackResult result, RadarEventType type) {
  expect(result.events.map((e) => e.type), contains(type));
  return result.events.firstWhere((event) => event.type == type);
}

/// Collects every event delivered to [Radar.onEvents], from any track.
class DeliveredEvents {
  DeliveredEvents() {
    Radar.onEvents((update) => _events.addAll(update.events));
    addTearDown(Radar.offEvents);
  }

  final _events = <RadarEvent>[];

  /// Waits for an event of [type] for the geofence with [geofenceId].
  Future<RadarEvent> waitFor(RadarEventType type, String geofenceId) async {
    final deadline = DateTime.now().add(_callbackTimeout);
    while (true) {
      for (final event in _events) {
        if (event.type == type && event.geofence?.id == geofenceId) {
          return event;
        }
      }
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'No ${type.name} event for geofence $geofenceId was delivered '
          'to onEvents. Delivered: ${_events.map((e) => e.type).toList()}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final platform = Platform.isIOS ? 'ios' : 'android';
  final runId =
      'flutter-e2e-$platform-${DateTime.now().millisecondsSinceEpoch}';
  const description = 'flutter_radar e2e';
  final metadata = <String, dynamic>{'e2e': true, 'runId': runId};

  group('Radar e2e', skip: E2EConfig.skipReason, () {
    setUpAll(() async {
      await setRadarHosts(
        host: E2EConfig.host,
        verifiedHost: E2EConfig.verifiedHost,
      );
      await Radar.initialize(E2EConfig.publishableKey);
      await Radar.setLogLevel(RadarLogLevel.debug);
      await Radar.setAnonymousTrackingEnabled(false);
      await Radar.setUserId(runId);
      await Radar.setDescription(description);
      await Radar.setMetadata(metadata);
      // ignore: avoid_print
      print('flutter_radar e2e userId: $runId');
    });

    tearDownAll(() async {
      await Radar.stopTracking();
    });

    group('local state', () {
      test('isInitialized and sdkVersion', () async {
        expect(await Radar.isInitialized(), isTrue);
        expect(await Radar.sdkVersion(), isNotEmpty);
      });

      test('user fields round-trip', () async {
        expect(await Radar.getUserId(), runId);
        expect(await Radar.getDescription(), description);
        expect(await Radar.getMetadata(), metadata);
      });

      test('tags round-trip', () async {
        await Radar.setTags(['e2e', 'flutter']);
        expect(await Radar.getTags(), unorderedEquals(['e2e', 'flutter']));
        await Radar.addTags(['extra']);
        expect(await Radar.getTags(), contains('extra'));
        await Radar.removeTags(['extra']);
        expect(await Radar.getTags(), isNot(contains('extra')));
      });

      test('product and language round-trip', () async {
        await Radar.setProduct('flutter-e2e');
        expect(await Radar.getProduct(), 'flutter-e2e');
        await Radar.setUserLanguage('en');
        expect(await Radar.getUserLanguage(), 'en');
      });

      test('product and language clear with null', () async {
        await Radar.setProduct('flutter-e2e');
        await Radar.setProduct(null);
        expect(await Radar.getProduct(), isNull);
        await Radar.setUserLanguage('en');
        await Radar.setUserLanguage(null);
        expect(await Radar.getUserLanguage(), isNull);
      });

      test('setExpectedJurisdiction sets and clears', () async {
        // There's no getter; the trackVerified group checks that the
        // jurisdiction reaches the server.
        await replied(
          Radar.setExpectedJurisdiction(countryCode: 'US', stateCode: 'NY'),
        );
        await replied(Radar.setExpectedJurisdiction());
      });

      test('setExpectedAddress sets and clears', () async {
        // There's no getter, so this checks that both calls complete.
        await replied(
          Radar.setExpectedAddress('841 Broadway, New York, NY 10003'),
        );
        await replied(Radar.setExpectedAddress(null));
      });
    });

    group('trackOnce with an explicit location', () {
      test('returns the location and the user we set', () async {
        final result = await Radar.trackOnce(location: _nyc);

        // The SDKs return the location they were given, unchanged.
        expect(result.location.latitude, _nyc.latitude);
        expect(result.location.longitude, _nyc.longitude);
        expect(result.user?.userId, runId);
        expect(result.user?.description, description);
      });

      test('returns the source and the regions for the location', () async {
        final user = (await Radar.trackOnce(location: _nyc)).user!;
        expect(user.source, RadarLocationSource.manualLocation);
        expectNycRegions(
          country: user.country,
          state: user.state,
          dma: user.dma,
          postalCode: user.postalCode,
        );
      });

      test(
        'returns the user metadata we set',
        skip:
            Platform.isIOS
                ? 'Known native iOS SDK bug (FENCE-3218): RadarAPIClient replaces '
                    'user.metadata in the track response with its '
                    'locationMetadata, so custom metadata never reaches the app.'
                : null,
        () async {
          final result = await Radar.trackOnce(location: _nyc);
          expect(result.user?.metadata, containsPair('runId', runId));
        },
      );

      test('delivers onLocation to Dart', () async {
        final received = Completer<RadarLocationUpdate>();
        Radar.onLocation((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(Radar.offLocation);

        await Radar.trackOnce(location: _nyc);

        final update = await received.future.timeout(_callbackTimeout);
        expect(update.user.userId, runId);
        expect(update.location, isNotNull);
      });

      test('delivers onLog to Dart at debug level', () async {
        final received = Completer<RadarLogUpdate>();
        Radar.onLog((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(Radar.offLog);

        await Radar.trackOnce(location: _nyc);

        final update = await received.future.timeout(_callbackTimeout);
        expect(update.message, isNotEmpty);
      });
    });

    group('device location', () {
      setUpAll(() async {
        // On a cold Android emulator, a request at medium accuracy (the
        // default) gets no location until a high-accuracy request has gotten
        // one, so tests run alone would fail with ERROR_LOCATION.
        if (await hasLocationPermission()) {
          await Radar.getLocation(
            desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
          );
        }
      });

      test('getLocation', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final result = await Radar.getLocation(
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
        );
        expect(result.location.latitude, closeTo(_nyc.latitude, 0.1));
        expect(result.location.longitude, closeTo(_nyc.longitude, 0.1));
      });

      test('getLocation without a desired accuracy', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final result = await Radar.getLocation();
        expect(result.location.latitude, closeTo(_nyc.latitude, 0.1));
        expect(result.location.longitude, closeTo(_nyc.longitude, 0.1));
      });

      test('trackOnce with a desired accuracy and beacons', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final result = await Radar.trackOnce(
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
          beacons: false,
        );
        expect(result.user?.userId, runId);
        expect(result.location.latitude, closeTo(_nyc.latitude, 0.1));
      });

      test('getContext without a location', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final result = await Radar.getContext();
        expect(result.location.latitude, closeTo(_nyc.latitude, 0.1));
        expect(result.context.country?.code, 'US');
      });

      test('getDistance without an origin', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final routes = await Radar.getDistance(
          destination: _brooklyn,
          modes: {RadarRouteMode.car},
          units: RadarRouteUnits.metric,
        );
        expectRoute(routes.car, RadarRouteUnits.metric);
      });

      test('searchPlaces without near', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final result = await Radar.searchPlaces(chains: ['starbucks']);
        expect(result.location.latitude, closeTo(_nyc.latitude, 0.1));
      });

      test('trackOnce without a location delivers onClientLocation', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final received = Completer<RadarClientLocationUpdate>();
        Radar.onClientLocation((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(Radar.offClientLocation);

        final result = await Radar.trackOnce();
        expect(result.user?.userId, runId);
        expect(result.user?.source, RadarLocationSource.foregroundLocation);

        final update = await received.future.timeout(_callbackTimeout);
        expect(update.location, isNotNull);
        expect(update.source, RadarLocationSource.foregroundLocation);
      });

      test('reverseGeocode without a location', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        expect(await Radar.reverseGeocode(), isNotEmpty);
      });

      test('startTracking, isTracking, stopTracking', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        await Radar.startTracking(RadarTrackingOptions.responsive);
        expect(await Radar.isTracking(), isTrue);
        expect(await Radar.getTrackingOptions(), isNotNull);
        await Radar.stopTracking();
        expect(await Radar.isTracking(), isFalse);
      });

      test('startTracking with adjusted options', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        // Change one field from a preset to check that the options reach
        // native.
        const interval = Duration(seconds: 170);
        await replied(
          Radar.startTracking(
            RadarTrackingOptions.responsive.copyWith(
              desiredStoppedUpdateInterval: interval,
            ),
          ),
        );
        expect(await Radar.isTracking(), isTrue);
        expect(await Radar.isUsingRemoteTrackingOptions(), isA<bool>());
        expect(
          (await Radar.getTrackingOptions())?.desiredStoppedUpdateInterval,
          interval,
        );
        await Radar.stopTracking();
        expect(await Radar.isTracking(), isFalse);
      });

      test('startTracking with every option changed', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        addTearDown(Radar.stopTracking);
        // trackingFields compares dates in milliseconds, which is what the
        // channel carries, so this also checks the SDKs keep them.
        final now = DateTime.now();
        // Every field differs from the responsive preset, except beacons,
        // useMotion, foregroundServiceEnabled and useIndoorScan, which need
        // Bluetooth, a motion permission prompt, a foreground service
        // notification or the indoors add-on.
        final options = RadarTrackingOptions.responsive.copyWith(
          desiredStoppedUpdateInterval: const Duration(seconds: 200),
          desiredMovingUpdateInterval: const Duration(seconds: 160),
          desiredSyncInterval: const Duration(seconds: 25),
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
          stopDuration: const Duration(seconds: 150),
          stopDistance: 80,
          replay: RadarTrackingOptionsReplay.all,
          syncLocations: RadarTrackingOptionsSyncLocations.stopsAndExits,
          useStoppedGeofence: false,
          stoppedGeofenceRadius: 150,
          useMovingGeofence: false,
          movingGeofenceRadius: 150,
          syncGeofences: false,
          usePressure: true,
          // Already started and not yet stopped, so tracking runs.
          startTrackingAfter: now.subtract(const Duration(hours: 1)),
          stopTrackingAfter: now.add(const Duration(days: 1)),
          batchInterval: const Duration(seconds: 30),
          batchSize: 5,
          fastestStoppedUpdateInterval:
              Platform.isAndroid ? const Duration(seconds: 60) : null,
          fastestMovingUpdateInterval:
              Platform.isAndroid ? const Duration(seconds: 40) : null,
          syncGeofencesLimit: Platform.isAndroid ? 20 : null,
          showBlueBar: Platform.isIOS ? true : null,
          useVisits: Platform.isIOS ? false : null,
          useSignificantLocationChanges: Platform.isIOS ? false : null,
        );

        await replied(Radar.startTracking(options));
        expect(await Radar.isTracking(), isTrue);
        if (await Radar.isUsingRemoteTrackingOptions() ?? false) {
          return markTestSkipped(
            'The project has remote tracking options, which replace the '
            'options set here.',
          );
        }
        final current = await Radar.getTrackingOptions();
        expect(trackingFields(current!), trackingFields(options));
      });
    });

    // Needs the project's useLocationMetadata setting; without it, the server
    // leaves activityType out of the response. Simulators and emulators never
    // report a motion activity, so these tests seed the last one the native
    // SDK stores, which it sends with each track: scripts/e2e.sh seeds it on
    // iOS, and setUp seeds it on Android.
    group('motion activity', () {
      /// The Android SDK's own SharedPreferences file, through the legacy
      /// backend so the key isn't prefixed. Android only.
      SharedPreferencesAsync androidSdkPrefs() => SharedPreferencesAsync(
        options: const SharedPreferencesAsyncAndroidOptions(
          backend: SharedPreferencesAndroidBackendLibrary.SharedPreferences,
          originalSharedPreferencesOptions:
              AndroidSharedPreferencesStoreOptions(fileName: 'RadarSDK'),
        ),
      );
      const androidMotionActivityKey = 'last_motion_activity';

      setUp(() async {
        if (Platform.isAndroid) {
          // The SDK reads the type in lowercase.
          await androidSdkPrefs().setString(
            androidMotionActivityKey,
            '{"type": "car", "dateTime": 0}',
          );
        }
        await Radar.startTracking(
          RadarTrackingOptions.responsive.copyWith(useMotion: true),
        );
      });

      tearDown(() async {
        await Radar.stopTracking();
        if (Platform.isAndroid) {
          await androidSdkPrefs().remove(androidMotionActivityKey);
        }
      });

      test('trackOnce returns the activity type', () async {
        final result = await Radar.trackOnce(location: _nyc);
        expect(result.user?.activityType, RadarActivityType.car);
      });

      test('delivers the activity type to onLocation', () async {
        final received = Completer<RadarLocationUpdate>();
        Radar.onLocation((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(Radar.offLocation);

        await Radar.trackOnce(location: _nyc);

        final update = await received.future.timeout(_callbackTimeout);
        expect(update.user.activityType, RadarActivityType.car);
      });
    });

    group('trackVerified', skip: E2EConfig.verifiedSkipReason, () {
      test('returns a token for the user and delivers onToken', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final received = Completer<RadarTokenUpdate>();
        Radar.onToken((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(Radar.offToken);

        final token = await Radar.trackVerified(
          reason: 'e2e',
          transactionId: runId,
        );

        expect(token.token, isNotEmpty);
        // Simulators and emulators fail attestation, so passed is usually
        // false here; the typed field being parsed is what's checked.
        expect(token.expiresAt, isNotNull);
        expect(token.expiresIn, greaterThan(Duration.zero));
        expect(token.id, isNotEmpty);
        expect(token.user?.userId, runId);
        expect(token.user?.fraud, isNotNull);
        if (!token.passed) expect(token.failureReasons, isNotEmpty);

        final update = await received.future.timeout(_callbackTimeout);
        expect(update.token.token, isNotEmpty);
      });

      test('trackVerified with beacons and a desired accuracy', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final token = await Radar.trackVerified(
          beacons: false,
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
        );
        expect(token.token, isNotEmpty);
      });

      test('returns the expected address and jurisdiction', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        // Only trackVerified checks these; trackOnce returns no
        // expectedAddress, and expected is false on its regions.
        await Radar.setExpectedAddress('841 Broadway, New York, NY 10003');
        await Radar.setExpectedJurisdiction(countryCode: 'US', stateCode: 'NY');
        addTearDown(() async {
          await Radar.setExpectedAddress(null);
          await Radar.setExpectedJurisdiction();
        });

        final user = (await Radar.trackVerified()).user!;
        expect(user.expectedAddress?.atAddress, isTrue);
        expect(user.country?.expected, isTrue);
        expect(user.state?.expected, isTrue);
      });

      test('startTrackingVerified and stopTrackingVerified', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        addTearDown(Radar.stopTrackingVerified);
        await replied(
          Radar.startTrackingVerified(const Duration(minutes: 20), false),
        );
        expect(await Radar.isTrackingVerified(), isTrue);
        await replied(Radar.stopTrackingVerified());
        expect(await Radar.isTrackingVerified(), isFalse);
      });

      test('revealRisk returns a token', () async {
        try {
          final token = await Radar.revealRisk();
          expect(token.id, isNotEmpty);
        } on RadarException catch (e) {
          switch (e.status) {
            case RadarStatus.errorNotFound:
              markTestSkipped(
                'The project has the reveal risk endpoint turned off '
                '(enableRevealRiskEndpoint), so the API returns 404.',
              );
            case RadarStatus.errorRateLimit:
              // The endpoint allows about one request a second, and the
              // verified calls before this one can use it up.
              markTestSkipped('revealRisk was rate limited.');
            default:
              rethrow;
          }
        }
      });

      test('getVerifiedLocationToken returns a token', () async {
        if (!await hasLocationPermission()) {
          return markTestSkipped(_noPermission);
        }
        final token = await Radar.getVerifiedLocationToken();
        expect(token.token, isNotEmpty);
      });

      test('clearVerifiedLocationToken and isTrackingVerified', () async {
        await Radar.clearVerifiedLocationToken();
        expect(await Radar.isTrackingVerified(), isFalse);
      });
    });

    group('network APIs', () {
      test('geocode', () async {
        final addresses = await Radar.geocode('20 Jay St, Brooklyn, NY');
        expect(addresses, isNotEmpty);
        final address = addresses.first;
        expect(address.city, 'Brooklyn');
        expect(address.postalCode, '11201');
        expect(address.layer, 'address');
        expect(address.coordinate?.latitude, closeTo(40.70409, 0.002));
        expect(address.coordinate?.longitude, closeTo(-73.98669, 0.002));
      });

      test('reverseGeocode with a location', () async {
        final addresses = await Radar.reverseGeocode(location: _nyc);
        expect(addresses, isNotEmpty);
        final address = addresses.first;
        expect(address.number, '841');
        expect(address.street, 'Broadway');
        expect(address.city, 'New York');
        expect(address.stateCode, 'NY');
        expect(address.postalCode, '10003');
        expect(address.countryCode, 'US');
        expect(address.layer, 'address');
        expect(address.timeZone?.id, 'America/New_York');
      });

      test('reverseGeocode with a location and layers', () async {
        expect(
          await Radar.reverseGeocode(
            location: _nyc,
            layers: [
              'address',
              'postalCode',
              'locality',
              'county',
              'state',
              'country',
            ],
          ),
          isNotEmpty,
        );
      });

      test('ipGeocode', () async {
        final result = await Radar.ipGeocode();
        expect(result.address.countryCode, isNotNull);
      });

      test('autocomplete', () async {
        final addresses = await Radar.autocomplete(
          query: '20 Jay St',
          near: _nyc,
          limit: 5,
        );
        expect(addresses, isNotEmpty);
      });

      test('autocomplete with every argument', () async {
        final addresses = await Radar.autocomplete(
          query: '20 Jay St',
          near: _nyc,
          limit: 5,
          country: 'US',
          layers: ['address'],
          mailable: true,
        );
        expect(addresses, isNotEmpty);
        expect(addresses.map((a) => a.countryCode), everyElement('US'));
        expect(addresses.map((a) => a.layer), everyElement('address'));
      });

      test('autocomplete with only a query', () async {
        expect(await Radar.autocomplete(query: '20 Jay St'), isNotEmpty);
      });

      test('searchPlaces with chains', () async {
        final result = await Radar.searchPlaces(
          near: _nyc,
          radius: 1000,
          chains: ['starbucks'],
          limit: 5,
        );
        expect(result.places, isNotEmpty);
        expect(
          result.places.map((p) => p.chain?.slug),
          everyElement('starbucks'),
        );
      });

      test('searchPlaces with chain metadata and country codes', () async {
        // Chain metadata filters on the project's own chain data, so an empty
        // list is fine.
        await Radar.searchPlaces(
          near: _nyc,
          radius: 1000,
          chains: ['starbucks'],
          chainMetadata: {'flutterE2E': 'true'},
          countryCodes: ['US'],
          limit: 5,
        );
      });

      test(
        'searchPlaces with categories',
        skip: Platform.isAndroid ? _androidSearchPlacesWithoutChains : null,
        () async {
          final result = await Radar.searchPlaces(
            near: _nyc,
            radius: 1000,
            categories: ['cafe'],
            limit: 5,
          );
          expect(result.places, isNotEmpty);
          expect(
            result.places.map((p) => p.categories),
            everyElement(contains('cafe')),
          );
        },
      );

      test(
        'searchPlaces with groups',
        skip: Platform.isAndroid ? _androidSearchPlacesWithoutChains : null,
        () async {
          // There may be no places in the group nearby, so an empty list is
          // fine.
          await Radar.searchPlaces(
            near: _nyc,
            radius: 1000,
            groups: ['airport'],
            limit: 5,
          );
        },
      );

      test('searchGeofences with every argument', () async {
        // The project may have no geofences nearby, so an empty list is fine.
        await Radar.searchGeofences(
          near: _nyc,
          radius: 1000,
          limit: 10,
          tags: [],
          metadata: {},
          includeGeometry: false,
        );
      });

      test('searchGeofences with only near, radius and limit', () async {
        await Radar.searchGeofences(near: _nyc, radius: 1000, limit: 10);
      });

      test('getContext', () async {
        final result = await Radar.getContext(_nyc);
        // Both native SDKs pass the request location back unchanged.
        expect(result.location.latitude, _nyc.latitude);
        expect(result.location.longitude, _nyc.longitude);
        final context = result.context;
        expectNycRegions(
          country: context.country,
          state: context.state,
          dma: context.dma,
          postalCode: context.postalCode,
        );
      });

      for (final units in RadarRouteUnits.values) {
        test('getDistance returns a route for each requested mode, '
            'in ${units.name} units', () async {
          final routes = await Radar.getDistance(
            origin: _nyc,
            destination: _brooklyn,
            modes: {RadarRouteMode.car, RadarRouteMode.foot},
            units: units,
          );
          expectRoute(routes.car, units);
          expectRoute(routes.foot, units);
        });

        test('getMatrix in ${units.name} units', () async {
          final matrix = await Radar.getMatrix(
            origins: [_nyc, _brooklyn],
            destinations: [_jfk],
            mode: RadarRouteMode.car,
            units: units,
          );
          expect(matrix.rows, hasLength(2));
          for (final row in matrix.rows) {
            expect(row, hasLength(1));
            expectRoute(row.single, units);
          }
        });
      }

      test('logConversion', () async {
        final event = await Radar.logConversion(
          name: 'flutter_e2e',
          revenue: 1.5,
          metadata: {'runId': runId},
        );
        expect(event.id, isNotEmpty);
        expect(event.type, RadarEventType.conversion);
        // The SDKs return revenue in the metadata.
        expect(event.metadata, containsPair('runId', runId));
        expect(event.metadata, containsPair('revenue', 1.5));
      });

      test(
        'logConversion returns the conversion name',
        skip:
            'Known bug (FENCE-3262): the native SDKs leave the conversion '
            'name out when they serialize an event.',
        () async {
          final event = await Radar.logConversion(name: 'flutter_e2e');
          expect(event.conversionName, 'flutter_e2e');
        },
      );

      test('logConversion with only a name', () async {
        final event = await Radar.logConversion(name: 'flutter_e2e');
        expect(event.type, RadarEventType.conversion);
      });

      /// Checks the address [request] validates, or skips the test if the
      /// project's plan doesn't include address validation.
      Future<void> expectValidated(
        Future<RadarValidateAddressResult> request,
      ) async {
        try {
          final result = await request;
          expect(result.address.countryCode, 'US');
        } on RadarException catch (e) {
          if (e.status != RadarStatus.errorPaymentRequired) rethrow;
          markTestSkipped(_paymentRequired);
        }
      }

      test('validateStreetAddress', () async {
        await expectValidated(
          Radar.validateStreetAddress(
            street: 'BROADWAY',
            number: '841',
            city: 'NEW YORK',
            stateCode: 'NY',
            postalCode: '10003',
            countryCode: 'US',
          ),
        );
      });

      test('validateStreetAddress with a unit', () async {
        await expectValidated(
          Radar.validateStreetAddress(
            street: 'BROADWAY',
            number: '841',
            unit: '1',
            city: 'NEW YORK',
            stateCode: 'NY',
            postalCode: '10003',
            countryCode: 'US',
          ),
        );
      });

      test('validateAddressLabel', () async {
        await expectValidated(
          Radar.validateAddressLabel(
            addressLabel: '841 BROADWAY',
            city: 'NEW YORK',
            stateCode: 'NY',
            postalCode: '10003',
            countryCode: 'US',
          ),
        );
      });

      test('validateAddressLabel with a unit', () async {
        await expectValidated(
          Radar.validateAddressLabel(
            addressLabel: '841 BROADWAY',
            unit: '1',
            city: 'NEW YORK',
            stateCode: 'NY',
            postalCode: '10003',
            countryCode: 'US',
          ),
        );
      });
    });

    // Methods that do little or nothing on one platform, or have no observable
    // result. Each test checks only that the call completes. On the other
    // platform, the platform-only methods return without calling native.
    group('platform-specific methods complete', () {
      test('logBackgrounding and logResigningActive', () async {
        await replied(Radar.logBackgrounding());
        await replied(Radar.logResigningActive());
      });

      test('logTermination', () async {
        await replied(Radar.logTermination());
      });

      test('setPushNotificationToken', () async {
        await replied(Radar.setPushNotificationToken('flutter-e2e-token'));
        await replied(Radar.setPushNotificationToken(null));
      });

      test('setNotificationOptions with every field', () async {
        await replied(
          Radar.setNotificationOptions(
            const RadarNotificationOptions(
              iconString: 'ic_launcher',
              iconColor: Color(0xFF000000),
              foregroundServiceIconString: 'ic_launcher',
              foregroundServiceIconColor: Color(0xFF112233),
              eventIconString: 'ic_launcher',
              eventIconColor: Color(0xFF445566),
              deepLink: 'flutterradar://e2e',
            ),
          ),
        );
      });

      test('setNotificationOptions with no fields', () async {
        await replied(
          Radar.setNotificationOptions(const RadarNotificationOptions()),
        );
      });

      test('setForegroundServiceOptions with every field', () async {
        // Tracking isn't started with the foreground service, so the
        // notification is never shown.
        await replied(
          Radar.setForegroundServiceOptions(
            const RadarForegroundServiceOptions(
              text: 'Tracking for the e2e suite',
              title: 'flutter_radar e2e',
              icon: 1,
              iconString: 'ic_launcher',
              iconColor: Color(0xFF000000),
              updatesOnly: true,
              activity: 'io.radar.example.MainActivity',
              importance: 2,
              id: 4242,
              channelName: 'flutter_radar e2e',
              deepLink: 'flutterradar://e2e',
            ),
          ),
        );
      });

      test('setForegroundServiceOptions with no fields', () async {
        await replied(
          Radar.setForegroundServiceOptions(
            const RadarForegroundServiceOptions(),
          ),
        );
      });
    });

    group('trips', () {
      tearDown(() async {
        // Leave no active trip behind if an assertion failed midway. With no
        // active trip this throws, which is fine.
        try {
          await Radar.cancelTrip();
        } on RadarException {
          // No active trip.
        }
        await Radar.stopTracking();
      });

      test('start, update, complete', () async {
        final externalId = '$runId-complete';
        final started = await Radar.startTrip(
          tripOptions: RadarTripOptions(
            externalId: externalId,
            metadata: {'runId': runId},
          ),
        );
        expect(started.trip.externalId, externalId);
        expect((await Radar.getTripOptions())?.externalId, externalId);

        await Radar.updateTrip(
          options: RadarTripOptions(
            externalId: externalId,
            metadata: {'runId': runId, 'updated': true},
          ),
          status: RadarTripStatus.approaching,
        );

        final completed = await Radar.completeTrip();
        expect(completed.trip.status, RadarTripStatus.completed);
      });

      test('getTrip returns the active trip', () async {
        final externalId = '$runId-get';
        await Radar.startTrip(
          tripOptions: RadarTripOptions(externalId: externalId),
        );
        final trip = await Radar.getTrip();
        expect(trip?.externalId, externalId);
      });

      test('start, cancel', () async {
        final externalId = '$runId-cancel';
        await Radar.startTrip(
          tripOptions: RadarTripOptions(externalId: externalId),
        );
        final canceled = await Radar.cancelTrip();
        expect(canceled.trip.status, RadarTripStatus.canceled);
      });

      test('start with every option', () async {
        final scheduledArrivalAt = DateTime.now().add(const Duration(hours: 1));
        final options = RadarTripOptions(
          externalId: '$runId-every-option',
          metadata: {'runId': runId},
          mode: RadarRouteMode.foot,
          scheduledArrivalAt: scheduledArrivalAt,
          approachingThreshold: const Duration(minutes: 5),
          startTracking: false,
        );
        final started = await Radar.startTrip(
          tripOptions: options,
          trackingOptions: RadarTrackingOptions.continuous,
        );
        expect(started.trip.externalId, options.externalId);
        expect(started.trip.mode, RadarRouteMode.foot);
        expect(started.trip.metadata, containsPair('runId', runId));

        final current = await Radar.getTripOptions();
        expect(current?.externalId, options.externalId);
        expect(current?.mode, options.mode);
        // In milliseconds, which is what the channel carries; this also
        // checks the SDKs keep them.
        expect(
          current?.scheduledArrivalAt?.millisecondsSinceEpoch,
          scheduledArrivalAt.millisecondsSinceEpoch,
        );
        expect(current?.approachingThreshold, options.approachingThreshold);
        expect(current?.startTracking, isFalse);
        // The SDKs start tracking with the trip's tracking options whenever
        // they're passed, whatever startTracking says.
        final tracking = await Radar.getTrackingOptions();
        expect(
          tracking?.desiredMovingUpdateInterval,
          RadarTrackingOptions.continuous.desiredMovingUpdateInterval,
        );
        expect(
          tracking?.desiredAccuracy,
          RadarTrackingOptions.continuous.desiredAccuracy,
        );
      });
    });

    // Needs geofences tagged E2EConfig.geofenceTag near the test location; see
    // example/README.md. Each test that depends on geofence state uses a new
    // user, so entries and exits from earlier runs or tests don't interfere.
    group('geofences', () {
      final tag = E2EConfig.geofenceTag;
      var geofences = <RadarGeofence>[];

      setUpAll(() async {
        final result = await Radar.searchGeofences(
          near: _nyc,
          radius: 10000,
          limit: 10,
          tags: [tag],
          metadata: {},
          includeGeometry: false,
        );
        geofences = [...result.geofences]
          ..sort((a, b) => '${a.externalId}'.compareTo('${b.externalId}'));
      });

      tearDown(() async {
        try {
          await Radar.cancelTrip();
        } on RadarException {
          // No active trip.
        }
        await Radar.setUserId(runId);
      });

      /// Marks the test skipped and returns true if there are fewer than
      /// [count] geofences.
      bool skipWithout(int count) {
        if (geofences.length >= count) return false;
        markTestSkipped(
          'Needs $count geofence${count == 1 ? '' : 's'} tagged "$tag" within '
          '10 km of the test location; found ${geofences.length}. See '
          'example/README.md.',
        );
        return true;
      }

      RadarLocation centerOf(RadarGeofence geofence) {
        final center = geofence.geometry!.center;
        return RadarLocation(
          latitude: center.latitude,
          longitude: center.longitude,
          accuracy: 10,
        );
      }

      Future<void> useNewUser(String name) => Radar.setUserId('$runId-$name');

      test('searchGeofences filters by tag and metadata', () async {
        if (skipWithout(1)) return;
        expect(geofences.map((g) => g.tag), everyElement(tag));

        // An unused tag or metadata value finds nothing, which shows the
        // filters reach the API.
        final otherTag = await Radar.searchGeofences(
          near: _nyc,
          radius: 10000,
          limit: 10,
          tags: ['$tag-unused'],
          metadata: {},
          includeGeometry: false,
        );
        expect(otherTag.geofences, isEmpty);

        final otherMetadata = await Radar.searchGeofences(
          near: _nyc,
          radius: 10000,
          limit: 10,
          tags: [tag],
          metadata: {'flutterE2E': 'unused'},
          includeGeometry: false,
        );
        expect(otherMetadata.geofences, isEmpty);
      });

      test('getContext includes the geofence', () async {
        if (skipWithout(1)) return;
        final result = await Radar.getContext(centerOf(geofences.first));
        expect(
          result.context.geofences.map((g) => g.id),
          contains(geofences.first.id),
        );
      });

      test('entering and exiting generates events and onEvents', () async {
        if (skipWithout(1)) return;
        final geofence = geofences.first;
        await useNewUser('enter-exit');
        final delivered = DeliveredEvents();

        await Radar.trackOnce(location: _brooklyn);

        final entered = await Radar.trackOnce(location: centerOf(geofence));
        expect(entered.user?.geofences.map((g) => g.id), contains(geofence.id));
        final entry = eventOf(entered, RadarEventType.userEnteredGeofence);
        expect(entry.geofence?.id, geofence.id);
        // The event's geofence matches the one from searchGeofences.
        expect(entry.geofence?.tag, geofence.tag);
        expect(entry.geofence?.externalId, geofence.externalId);
        expect(entry.geofence?.description, geofence.description);
        expect(entry.geofence?.geometry?.radius, geofence.geometry?.radius);
        final center = geofence.geometry!.center;
        expect(entry.location?.latitude, closeTo(center.latitude, 0.0001));
        expect(entry.location?.longitude, closeTo(center.longitude, 0.0001));
        expect(entry.replayed, isFalse);
        expect(
          DateTime.now().difference(entry.createdAt).abs(),
          lessThan(const Duration(minutes: 5)),
        );
        final deliveredEntry = await delivered.waitFor(
          RadarEventType.userEnteredGeofence,
          geofence.id,
        );
        expect(deliveredEntry.id, entry.id);

        await Radar.trackOnce(location: _brooklyn);
        // On Android, startTrip, completeTrip and cancelTrip each start a
        // device-location trackOnce, which can resolve seconds later. If one
        // lands after the entry, its track (from the device location, also
        // outside) reports the exit before ours does, so look for the exit in
        // everything delivered to onEvents rather than in our track's result.
        await delivered.waitFor(RadarEventType.userExitedGeofence, geofence.id);
      });

      test('acceptEvent and rejectEvent', () async {
        if (skipWithout(1)) return;
        final geofence = geofences.first;
        await useNewUser('verify');
        final delivered = DeliveredEvents();
        await Radar.trackOnce(location: _brooklyn);
        await Radar.trackOnce(location: centerOf(geofence));
        await Radar.trackOnce(location: _brooklyn);
        final entry = await delivered.waitFor(
          RadarEventType.userEnteredGeofence,
          geofence.id,
        );
        final exit = await delivered.waitFor(
          RadarEventType.userExitedGeofence,
          geofence.id,
        );

        // The native SDKs send these without a callback, so this checks only
        // that the bridge passes them on and replies.
        await replied(Radar.acceptEvent(entry.id));
        // A made-up place ID: the server may reject it, but the SDKs don't
        // report that, so this only checks the bridge.
        await replied(
          Radar.acceptEvent(
            entry.id,
            verifiedPlaceId: '000000000000000000000000',
          ),
        );
        await replied(Radar.rejectEvent(exit.id));
      });

      test('trip to a geofence destination', () async {
        if (skipWithout(1)) return;
        final geofence = geofences.first;
        await useNewUser('trip-destination');
        await Radar.trackOnce(location: _brooklyn);

        final started = await Radar.startTrip(
          tripOptions: RadarTripOptions(
            externalId: '$runId-destination',
            destinationGeofenceTag: tag,
            destinationGeofenceExternalId: geofence.externalId,
            mode: RadarRouteMode.car,
          ),
        );
        expect(started.trip.destinationGeofenceTag, tag);
        expect(started.trip.destinationGeofenceExternalId, geofence.externalId);
        // The ETA comes from a track during the trip, not from startTrip.
        final onTheWay = await Radar.trackOnce(location: _brooklyn);
        expect(onTheWay.user?.trip?.externalId, '$runId-destination');
        expect(onTheWay.user?.trip?.etaDistance, greaterThan(0));
        expect(onTheWay.user?.trip?.etaDuration, greaterThan(Duration.zero));

        final arrived = await Radar.trackOnce(location: centerOf(geofence));
        eventOf(arrived, RadarEventType.userArrivedAtTripDestination);
        expect(arrived.user?.trip?.externalId, '$runId-destination');
      });

      /// Starts a two-leg trip, reorders its legs and updates the new first
      /// leg. With [passTripId], passes the trip's ID to reorderTripLegs and
      /// updateTripLeg; without it, they target the current trip.
      Future<void> reorderAndUpdateLegs({required bool passTripId}) async {
        if (skipWithout(2)) return;
        final name = passTripId ? 'trip-legs-id' : 'trip-legs';
        await useNewUser(name);
        final started = await Radar.startTrip(
          tripOptions: RadarTripOptions(
            externalId: '$runId-$name',
            mode: RadarRouteMode.car,
            metadata: {'runId': runId},
            legs: [
              for (final geofence in geofences.take(2))
                RadarTripLeg.geofence(
                  tag: tag,
                  externalId: geofence.externalId!,
                ),
            ],
          ),
        );
        if (started.trip.legs.isEmpty) {
          // The API ignores legs unless the project allows them.
          return markTestSkipped(
            'The project has multi-destination trips turned off '
            '(enableMultipleDestinationTrips), so the trip has no legs.',
          );
        }
        expect(started.trip.metadata, containsPair('runId', runId));
        final legIds = [for (final leg in started.trip.legs) leg.id!];
        expect(legIds, hasLength(2));

        final tripId = passTripId ? started.trip.id : null;
        final newOrder = legIds.reversed.toList();
        final reordered = await Radar.reorderTripLegs(
          tripId: tripId,
          legIds: newOrder,
        );
        expect(reordered.trip.legs.map((leg) => leg.id), newOrder);

        RadarTripLegStatus? statusOf(RadarTrip trip, String legId) =>
            trip.legs.firstWhere((leg) => leg.id == legId).status;

        // Reordering starts the new first leg, so move it on from there.
        final updated = await Radar.updateTripLeg(
          tripId: tripId,
          legId: newOrder.first,
          status: RadarTripLegStatus.approaching,
        );
        expect(
          statusOf(updated.trip, newOrder.first),
          RadarTripLegStatus.approaching,
        );

        final current = await Radar.updateCurrentTripLeg(
          status: RadarTripLegStatus.arrived,
        );
        expect(
          statusOf(current.trip, newOrder.first),
          RadarTripLegStatus.arrived,
        );
      }

      test('multi-leg trip: reorder and update legs', () async {
        await reorderAndUpdateLegs(passTripId: false);
      });

      test('multi-leg trip: reorder and update legs by trip ID', () async {
        await reorderAndUpdateLegs(passTripId: true);
      });
    });

    group('mock tracking', () {
      test('mockTracking delivers mocked locations', () async {
        final update = await nextMockedLocation(
          () => Radar.mockTracking(
            origin: _nyc,
            destination: _brooklyn,
            mode: RadarRouteMode.car,
            steps: 2,
            interval: const Duration(seconds: 1),
          ),
        );
        expect(update.user.userId, runId);
      });

      test('mockTracking with only an origin and destination', () async {
        final update = await nextMockedLocation(
          () => Radar.mockTracking(origin: _nyc, destination: _brooklyn),
        );
        expect(update.user.userId, runId);
      });
    });

    // Last, since initializing again can change how later calls behave.
    group('initialize options', () {
      test('initialize with every option', () async {
        // None of the options can be read back, so this checks that
        // initialize completes and the SDK still works. The values are the
        // SDK defaults, so the run ends with the SDK as setUpAll left it.
        await replied(
          Radar.initialize(
            E2EConfig.publishableKey,
            options: const RadarInitializeOptions(
              fraud: false,
              silentPush: false,
              trackVerifiedAutoFailover: true,
              networkTimeout: Duration(seconds: 10),
              ipChangeDebounceInterval: Duration(seconds: 10),
              autoLogNotificationConversions: false,
              autoHandleNotificationDeepLinks: false,
            ),
          ),
        );
        expect(await Radar.isInitialized(), isTrue);
        final result = await Radar.trackOnce(location: _nyc);
        expect(result.user?.userId, runId);
      });
    });
  });
}
