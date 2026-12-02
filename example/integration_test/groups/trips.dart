import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// Trips, including trips to the geofence fixtures and multi-leg trips.
void tripsTests(E2EContext e2e) {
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

    test('startTrip, updateTrip and completeTrip', () async {
      final externalId = '${e2e.runId}-complete';
      final started = await Radar.startTrip(
        tripOptions: RadarTripOptions(
          externalId: externalId,
          metadata: {'runId': e2e.runId},
        ),
      );
      expect(started.trip.externalId, externalId);
      expect((await Radar.getTripOptions())?.externalId, externalId);

      await Radar.updateTrip(
        options: RadarTripOptions(
          externalId: externalId,
          metadata: {'runId': e2e.runId, 'updated': true},
        ),
        status: RadarTripStatus.approaching,
      );

      final completed = await Radar.completeTrip();
      expect(completed.trip.status, RadarTripStatus.completed);
    });

    test('startTrip and cancelTrip', () async {
      final externalId = '${e2e.runId}-cancel';
      await Radar.startTrip(
        tripOptions: RadarTripOptions(externalId: externalId),
      );
      final canceled = await Radar.cancelTrip();
      expect(canceled.trip.status, RadarTripStatus.canceled);
    });

    test('getTrip returns the active trip', () async {
      final externalId = '${e2e.runId}-get';
      await Radar.startTrip(
        tripOptions: RadarTripOptions(externalId: externalId),
      );
      final trip = await Radar.getTrip();
      expect(trip?.externalId, externalId);
    });

    test('startTrip with every option', () async {
      final scheduledArrivalAt = DateTime.now().add(const Duration(hours: 1));
      final options = RadarTripOptions(
        externalId: '${e2e.runId}-every-option',
        metadata: {'runId': e2e.runId},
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
      expect(started.trip.metadata, containsPair('runId', e2e.runId));

      final current = await Radar.getTripOptions();
      expect(current?.externalId, options.externalId);
      expect(current?.mode, options.mode);
      // In milliseconds, which is what the channel carries; this also checks
      // the SDKs keep them.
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

    test('startTrip to a geofence destination', () async {
      if (e2e.skipWithoutGeofences(1)) return;
      final geofence = e2e.geofences.first;
      final externalId = '${e2e.runId}-destination';
      await e2e.useNewUser('trip-destination');
      await Radar.trackOnce(location: brooklyn);

      final started = await Radar.startTrip(
        tripOptions: RadarTripOptions(
          externalId: externalId,
          destinationGeofenceTag: e2e.geofenceTag,
          destinationGeofenceExternalId: geofence.externalId,
          mode: RadarRouteMode.car,
        ),
      );
      expect(started.trip.destinationGeofenceTag, e2e.geofenceTag);
      expect(started.trip.destinationGeofenceExternalId, geofence.externalId);
      // The ETA comes from a track during the trip, not from startTrip.
      final onTheWay = await Radar.trackOnce(location: brooklyn);
      expect(onTheWay.user?.trip?.externalId, externalId);
      expect(onTheWay.user?.trip?.etaDistance, greaterThan(0));
      expect(onTheWay.user?.trip?.etaDuration, greaterThan(Duration.zero));

      final arrived = await Radar.trackOnce(location: centerOf(geofence));
      eventOf(arrived, RadarEventType.userArrivedAtTripDestination);
      expect(arrived.user?.trip?.externalId, externalId);
    });

    /// Starts a two-leg trip, reorders its legs and updates the new first
    /// leg. With [passTripId], passes the trip's ID to reorderTripLegs and
    /// updateTripLeg; without it, they target the current trip.
    Future<void> reorderAndUpdateLegs({required bool passTripId}) async {
      if (e2e.skipWithoutGeofences(2)) return;
      final name = passTripId ? 'trip-legs-id' : 'trip-legs';
      await e2e.useNewUser(name);
      final started = await Radar.startTrip(
        tripOptions: RadarTripOptions(
          externalId: '${e2e.runId}-$name',
          mode: RadarRouteMode.car,
          metadata: {'runId': e2e.runId},
          legs: [
            for (final geofence in e2e.geofences.take(2))
              RadarTripLeg.geofence(
                tag: e2e.geofenceTag,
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
      expect(started.trip.metadata, containsPair('runId', e2e.runId));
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

    test(
      'reorderTripLegs, updateTripLeg and updateCurrentTripLeg on a multi-leg '
      'trip',
      () => reorderAndUpdateLegs(passTripId: false),
    );

    test(
      'reorderTripLegs, updateTripLeg and updateCurrentTripLeg on a multi-leg '
      'trip, by trip ID',
      () => reorderAndUpdateLegs(passTripId: true),
    );
  });
}
