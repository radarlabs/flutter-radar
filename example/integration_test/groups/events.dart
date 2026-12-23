import 'dart:io' show Platform;

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_config.dart';
import '../support/e2e_support.dart';

/// Conversion events, and the events tracking generates for the geofence
/// fixtures.
void eventsTests(E2EContext e2e) {
  group('events', () {
    group('logConversion', () {
      test('with every argument', () async {
        final event = await Radar.logConversion(
          name: 'flutter_e2e',
          revenue: 1.5,
          metadata: {'runId': e2e.runId},
        );
        expect(event.id, isNotEmpty);
        expect(event.type, RadarEventType.conversion);
        // The SDKs return revenue in the metadata.
        expect(event.metadata, containsPair('runId', e2e.runId));
        expect(event.metadata, containsPair('revenue', 1.5));
      });

      test(
        'returns the conversion name',
        skip:
            'Known bug (FENCE-3262): the native SDKs leave the conversion '
            'name out when they serialize an event.',
        () async {
          final event = await Radar.logConversion(name: 'flutter_e2e');
          expect(event.conversionName, 'flutter_e2e');
        },
      );

      test('with only a name', () async {
        final event = await Radar.logConversion(name: 'flutter_e2e');
        expect(event.type, RadarEventType.conversion);
      });
    });

    group('geofence events', () {
      test('entering and exiting delivers events and onEvents', () async {
        if (e2e.skipWithoutGeofences(1)) return;
        final geofence = e2e.geofences.first;
        await e2e.useNewUser('enter-exit');
        final delivered = DeliveredEvents();

        await Radar.trackOnce(location: brooklyn);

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
        expect(entry.live, E2EConfig.usesLiveKey);
        expect(entry.replayed, isFalse);
        // Known bug (FENCE-3263): on Android, a track with a manual location
        // can be dated to the device's boot time, so createdAt isn't checked
        // there.
        if (!Platform.isAndroid) {
          expect(
            DateTime.now().difference(entry.createdAt).abs(),
            lessThan(const Duration(minutes: 5)),
          );
        }
        final deliveredEntry = await delivered.waitFor(
          RadarEventType.userEnteredGeofence,
          geofence.id,
        );
        expect(deliveredEntry.id, entry.id);

        await Radar.trackOnce(location: brooklyn);
        // On Android, startTrip, completeTrip and cancelTrip each start a
        // device-location trackOnce, which can resolve seconds later. If one
        // lands after the entry, its track (from the device location, also
        // outside) reports the exit before ours does, so look for the exit in
        // everything delivered to onEvents rather than in our track's result.
        await delivered.waitFor(RadarEventType.userExitedGeofence, geofence.id);
      });

      test('acceptEvent and rejectEvent', () async {
        if (e2e.skipWithoutGeofences(1)) return;
        final geofence = e2e.geofences.first;
        await e2e.useNewUser('verify');
        final delivered = DeliveredEvents();
        await Radar.trackOnce(location: brooklyn);
        await Radar.trackOnce(location: centerOf(geofence));
        await Radar.trackOnce(location: brooklyn);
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
    });
  });
}
