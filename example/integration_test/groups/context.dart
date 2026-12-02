import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// The context for a location.
void contextTests(E2EContext e2e) {
  group('context', () {
    group('getContext', () {
      test('with a location returns the location and the regions', () async {
        final result = await Radar.getContext(nyc);
        // Both native SDKs pass the request location back unchanged.
        expect(result.location.latitude, nyc.latitude);
        expect(result.location.longitude, nyc.longitude);
        final context = result.context;
        expectNycRegions(
          country: context.country,
          state: context.state,
          dma: context.dma,
          postalCode: context.postalCode,
        );
      });

      test('without a location', () async {
        if (await skipWithoutLocationPermission()) return;
        final result = await Radar.getContext();
        expect(result.location.latitude, closeTo(nyc.latitude, 0.1));
        expect(result.context.country?.code, 'US');
      });

      test('at a geofence includes the geofence', () async {
        if (e2e.skipWithoutGeofences(1)) return;
        final geofence = e2e.geofences.first;
        final result = await Radar.getContext(centerOf(geofence));
        expect(
          result.context.geofences.map((g) => g.id),
          contains(geofence.id),
        );
      });
    });
  });
}
