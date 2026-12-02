import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// Distances and routes.
void routingTests(E2EContext e2e) {
  group('routing', () {
    group('getDistance', () {
      for (final units in RadarRouteUnits.values) {
        test(
          'returns a route for each requested mode, in ${units.name} units',
          () async {
            final routes = await Radar.getDistance(
              origin: nyc,
              destination: brooklyn,
              modes: {RadarRouteMode.car, RadarRouteMode.foot},
              units: units,
            );
            expectRoute(routes.car, units);
            expectRoute(routes.foot, units);
          },
        );
      }

      test('without an origin', () async {
        if (await skipWithoutLocationPermission()) return;
        final routes = await Radar.getDistance(
          destination: brooklyn,
          modes: {RadarRouteMode.car},
          units: RadarRouteUnits.metric,
        );
        expectRoute(routes.car, RadarRouteUnits.metric);
      });
    });

    group('getMatrix', () {
      for (final units in RadarRouteUnits.values) {
        test('in ${units.name} units', () async {
          final matrix = await Radar.getMatrix(
            origins: [nyc, brooklyn],
            destinations: [jfk],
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
    });
  });
}
