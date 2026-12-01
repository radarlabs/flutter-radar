import 'dart:io' show Platform;

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// Searching for places and geofences.
void searchTests(E2EContext e2e) {
  group('search', () {
    group('searchPlaces', () {
      test('with chains', () async {
        final result = await Radar.searchPlaces(
          near: nyc,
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

      test('with chain metadata and country codes', () async {
        // Chain metadata filters on the project's own chain data, so an empty
        // list is fine.
        await Radar.searchPlaces(
          near: nyc,
          radius: 1000,
          chains: ['starbucks'],
          chainMetadata: {'flutterE2E': 'true'},
          countryCodes: ['US'],
          limit: 5,
        );
      });

      test(
        'with categories',
        skip: Platform.isAndroid ? androidSearchPlacesWithoutChains : null,
        () async {
          final result = await Radar.searchPlaces(
            near: nyc,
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
        'with groups',
        skip: Platform.isAndroid ? androidSearchPlacesWithoutChains : null,
        () async {
          // There may be no places in the group nearby, so an empty list is
          // fine.
          await Radar.searchPlaces(
            near: nyc,
            radius: 1000,
            groups: ['airport'],
            limit: 5,
          );
        },
      );

      test('without near', () async {
        if (await skipWithoutLocationPermission()) return;
        final result = await Radar.searchPlaces(chains: ['starbucks']);
        expect(result.location.latitude, closeTo(nyc.latitude, 0.1));
      });
    });

    group('searchGeofences', () {
      test('with every argument', () async {
        // The project may have no geofences nearby, so an empty list is fine.
        await Radar.searchGeofences(
          near: nyc,
          radius: 1000,
          limit: 10,
          tags: [],
          metadata: {},
          includeGeometry: false,
        );
      });

      test('with only near, radius and limit', () async {
        await Radar.searchGeofences(near: nyc, radius: 1000, limit: 10);
      });

      test('filters by tag and metadata', () async {
        if (e2e.skipWithoutGeofences(1)) return;
        final tag = e2e.geofenceTag;
        expect(e2e.geofences.map((g) => g.tag), everyElement(tag));

        // An unused tag or metadata value finds nothing, which shows the
        // filters reach the API.
        final otherTag = await Radar.searchGeofences(
          near: nyc,
          radius: 10000,
          limit: 10,
          tags: ['$tag-unused'],
          metadata: {},
          includeGeometry: false,
        );
        expect(otherTag.geofences, isEmpty);

        final otherMetadata = await Radar.searchGeofences(
          near: nyc,
          radius: 10000,
          limit: 10,
          tags: [tag],
          metadata: {'flutterE2E': 'unused'},
          includeGeometry: false,
        );
        expect(otherMetadata.geofences, isEmpty);
      });
    });
  });
}
