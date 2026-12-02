import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_android/shared_preferences_android.dart';

import '../support/e2e_support.dart';

/// Getting and tracking the location, and the listeners tracking delivers to.
void trackingTests(E2EContext e2e) {
  group('tracking', () {
    group('getLocation', () {
      test('with a desired accuracy', () async {
        if (await skipWithoutLocationPermission()) return;
        final result = await Radar.getLocation(
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
        );
        expect(result.location.latitude, closeTo(nyc.latitude, 0.1));
        expect(result.location.longitude, closeTo(nyc.longitude, 0.1));
      });

      test('without a desired accuracy', () async {
        if (await skipWithoutLocationPermission()) return;
        final result = await Radar.getLocation();
        expect(result.location.latitude, closeTo(nyc.latitude, 0.1));
        expect(result.location.longitude, closeTo(nyc.longitude, 0.1));
      });
    });

    group('trackOnce', () {
      test(
        'with a location returns the location and the user we set',
        () async {
          final result = await Radar.trackOnce(location: nyc);

          // The SDKs return the location they were given, unchanged.
          expect(result.location.latitude, nyc.latitude);
          expect(result.location.longitude, nyc.longitude);
          expect(result.user?.userId, e2e.runId);
          expect(result.user?.description, e2e.description);
        },
      );

      test('with a location returns the source and the regions', () async {
        final user = (await Radar.trackOnce(location: nyc)).user!;
        expect(user.source, RadarLocationSource.manualLocation);
        expectNycRegions(
          country: user.country,
          state: user.state,
          dma: user.dma,
          postalCode: user.postalCode,
        );
      });

      test(
        'with a location returns the user metadata we set',
        skip:
            Platform.isIOS
                ? 'Known native iOS SDK bug (FENCE-3218): RadarAPIClient replaces '
                    'user.metadata in the track response with its '
                    'locationMetadata, so custom metadata never reaches the app.'
                : null,
        () async {
          final result = await Radar.trackOnce(location: nyc);
          expect(result.user?.metadata, containsPair('runId', e2e.runId));
        },
      );

      test('with a desired accuracy and beacons', () async {
        if (await skipWithoutLocationPermission()) return;
        final result = await Radar.trackOnce(
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
          beacons: false,
        );
        expect(result.user?.userId, e2e.runId);
        expect(result.location.latitude, closeTo(nyc.latitude, 0.1));
      });

      test('without a location uses the device location and delivers '
          'onClientLocation', () async {
        if (await skipWithoutLocationPermission()) return;
        final received = Completer<RadarClientLocationUpdate>();
        final subscription = Radar.onClientLocation.listen((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(subscription.cancel);

        final result = await Radar.trackOnce();
        expect(result.user?.userId, e2e.runId);
        expect(result.user?.source, RadarLocationSource.foregroundLocation);

        final update = await received.future.timeout(callbackTimeout);
        expect(update.location, isNotNull);
        expect(update.source, RadarLocationSource.foregroundLocation);
      });

      test('delivers onLocation', () async {
        final received = Completer<RadarLocationUpdate>();
        final subscription = Radar.onLocation.listen((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(subscription.cancel);

        await Radar.trackOnce(location: nyc);

        final update = await received.future.timeout(callbackTimeout);
        expect(update.user.userId, e2e.runId);
        expect(update.location, isNotNull);
      });

      test('delivers onLocation to every listener', () async {
        final first = Completer<RadarLocationUpdate>();
        final second = Completer<RadarLocationUpdate>();
        final firstSubscription = Radar.onLocation.listen((update) {
          if (!first.isCompleted) first.complete(update);
        });
        addTearDown(firstSubscription.cancel);
        final secondSubscription = Radar.onLocation.listen((update) {
          if (!second.isCompleted) second.complete(update);
        });
        addTearDown(secondSubscription.cancel);

        await Radar.trackOnce(location: nyc);

        final updates = await Future.wait([
          first.future,
          second.future,
        ]).timeout(callbackTimeout);
        expect(updates.map((update) => update.user.userId), [
          e2e.runId,
          e2e.runId,
        ]);
      });

      test('delivers onLog at debug level', () async {
        final received = Completer<RadarLogUpdate>();
        final subscription = Radar.onLog.listen((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(subscription.cancel);

        await Radar.trackOnce(location: nyc);

        final update = await received.future.timeout(callbackTimeout);
        expect(update.message, isNotEmpty);
      });
    });

    group('startTracking', () {
      tearDown(Radar.stopTracking);

      test('with a preset, then stopTracking', () async {
        if (await skipWithoutLocationPermission()) return;
        await Radar.startTracking(RadarTrackingOptions.responsive);
        expect(await Radar.isTracking(), isTrue);
        expect(await Radar.getTrackingOptions(), isNotNull);
        await Radar.stopTracking();
        expect(await Radar.isTracking(), isFalse);
      });

      test('with one option changed', () async {
        if (await skipWithoutLocationPermission()) return;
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

      test('with every option changed', () async {
        if (await skipWithoutLocationPermission()) return;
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
        final result = await Radar.trackOnce(location: nyc);
        expect(result.user?.activityType, RadarActivityType.car);
      });

      test('onLocation delivers the activity type', () async {
        final received = Completer<RadarLocationUpdate>();
        final subscription = Radar.onLocation.listen((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(subscription.cancel);

        await Radar.trackOnce(location: nyc);

        final update = await received.future.timeout(callbackTimeout);
        expect(update.user.activityType, RadarActivityType.car);
      });
    });
  });
}

/// Mock tracking, in its own group so it can run late in the suite.
/// [Radar.mockTracking] returns once the simulation starts, and the
/// simulation keeps tracking mocked locations for several seconds after, which
/// would reach the listeners in the tests that follow.
void mockTrackingTests(E2EContext e2e) {
  group('mockTracking', () {
    test('with every argument delivers mocked locations', () async {
      final update = await nextMockedLocation(
        () => Radar.mockTracking(
          origin: nyc,
          destination: brooklyn,
          mode: RadarRouteMode.car,
          steps: 2,
          interval: const Duration(seconds: 1),
        ),
      );
      expect(update.user.userId, e2e.runId);
    });

    test('with only an origin and destination', () async {
      final update = await nextMockedLocation(
        () => Radar.mockTracking(origin: nyc, destination: brooklyn),
      );
      expect(update.user.userId, e2e.runId);
    });
  });
}
