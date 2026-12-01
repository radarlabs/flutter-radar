// Shared fixtures and helpers for the e2e groups in ../groups.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import 'e2e_config.dart';

// The point scripts/e2e.sh sets as the simulated device location.
const nyc = RadarLocation(latitude: 40.7342, longitude: -73.9911, accuracy: 10);

// Kilometers from the test location and the geofences, so tracking here puts
// the user outside them.
const brooklyn = RadarLocation(
  latitude: 40.7039,
  longitude: -73.9867,
  accuracy: 10,
);

const jfk = RadarLocation(latitude: 40.64189, longitude: -73.78779);

const callbackTimeout = Duration(seconds: 15);

const androidSearchPlacesWithoutChains =
    'Known bug (FENCE-3261): the Android bridge throws NullPointerException '
    'when searchPlaces is called without chains.';

/// State shared by every group: the user the suite runs as, and the geofence
/// fixtures, loaded once in the suite's setUpAll.
class E2EContext {
  E2EContext()
    : runId =
          'flutter-e2e-${Platform.isIOS ? 'ios' : 'android'}-'
              '${DateTime.now().millisecondsSinceEpoch}';

  /// The user ID the suite runs as. Unique per run, so the dashboard shows
  /// each run's users and events separately.
  final String runId;

  final String description = 'flutter_radar e2e';

  late final Map<String, dynamic> metadata = {'e2e': true, 'runId': runId};

  /// The tag of the geofence fixtures. See example/README.md.
  final String geofenceTag = E2EConfig.geofenceTag;

  /// The geofences tagged [geofenceTag] near [nyc], sorted by external ID.
  List<RadarGeofence> geofences = const [];

  /// Loads [geofences]. Called from the suite's setUpAll.
  Future<void> loadGeofences() async {
    final result = await Radar.searchGeofences(
      near: nyc,
      radius: 10000,
      limit: 10,
      tags: [geofenceTag],
      metadata: {},
      includeGeometry: false,
    );
    geofences = [...result.geofences]
      ..sort((a, b) => '${a.externalId}'.compareTo('${b.externalId}'));
  }

  /// Marks the test skipped and returns true if there are fewer than [count]
  /// geofence fixtures.
  bool skipWithoutGeofences(int count) {
    if (geofences.length >= count) return false;
    markTestSkipped(
      'Needs $count geofence${count == 1 ? '' : 's'} tagged "$geofenceTag" '
      'within 10 km of the test location; found ${geofences.length}. See '
      'example/README.md.',
    );
    return true;
  }

  /// Switches to a new user for the rest of the test, and back to [runId]
  /// after it. Tests that depend on geofence state use one, so entries and
  /// exits from earlier runs or tests don't interfere.
  Future<void> useNewUser(String name) async {
    addTearDown(() => Radar.setUserId(runId));
    await Radar.setUserId('$runId-$name');
  }
}

/// The center of [geofence], as a location to track.
RadarLocation centerOf(RadarGeofence geofence) {
  final center = geofence.geometry!.center;
  return RadarLocation(
    latitude: center.latitude,
    longitude: center.longitude,
    accuracy: 10,
  );
}

Future<bool> hasLocationPermission() async {
  final status = await Radar.getPermissionsStatus();
  return status == RadarPermissionsStatus.grantedForeground ||
      status == RadarPermissionsStatus.grantedBackground;
}

/// Marks the test skipped and returns true if the app doesn't have location
/// permission, which tests that use the device location need.
Future<bool> skipWithoutLocationPermission() async {
  if (await hasLocationPermission()) return false;
  markTestSkipped(
    'Location permission not granted. scripts/e2e.sh grants it; if running '
    'by hand, grant it on the device first.',
  );
  return true;
}

/// Fails instead of hanging when a bridge never replies.
Future<T> replied<T>(Future<T> call) => call.timeout(callbackTimeout);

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
    final deadline = DateTime.now().add(callbackTimeout);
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
  return start().then((_) => received.future.timeout(callbackTimeout));
}

/// Checks the regions Radar returns for [nyc].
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
/// returns. A map so a failure shows which field differs. Dates are in
/// milliseconds, which is what the channel carries.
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
