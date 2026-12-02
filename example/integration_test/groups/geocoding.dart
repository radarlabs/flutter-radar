import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// Forward, reverse and IP geocoding, and autocomplete.
void geocodingTests(E2EContext e2e) {
  group('geocoding', () {
    test('geocode returns the address', () async {
      final addresses = await Radar.geocode('20 Jay St, Brooklyn, NY');
      expect(addresses, isNotEmpty);
      final address = addresses.first;
      expect(address.city, 'Brooklyn');
      expect(address.postalCode, '11201');
      expect(address.layer, 'address');
      expect(address.coordinate?.latitude, closeTo(40.70409, 0.002));
      expect(address.coordinate?.longitude, closeTo(-73.98669, 0.002));
    });

    group('reverseGeocode', () {
      test('with a location returns the address', () async {
        final addresses = await Radar.reverseGeocode(location: nyc);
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

      test('with a location and layers', () async {
        expect(
          await Radar.reverseGeocode(
            location: nyc,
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

      test('without a location', () async {
        if (await skipWithoutLocationPermission()) return;
        expect(await Radar.reverseGeocode(), isNotEmpty);
      });
    });

    test('ipGeocode returns a country', () async {
      final result = await Radar.ipGeocode();
      expect(result.address.countryCode, isNotNull);
    });

    group('autocomplete', () {
      test('with near and limit', () async {
        final addresses = await Radar.autocomplete(
          query: '20 Jay St',
          near: nyc,
          limit: 5,
        );
        expect(addresses, isNotEmpty);
      });

      test('with every argument', () async {
        final addresses = await Radar.autocomplete(
          query: '20 Jay St',
          near: nyc,
          limit: 5,
          country: 'US',
          layers: ['address'],
          mailable: true,
        );
        expect(addresses, isNotEmpty);
        expect(addresses.map((a) => a.countryCode), everyElement('US'));
        expect(addresses.map((a) => a.layer), everyElement('address'));
      });

      test('with only a query', () async {
        expect(await Radar.autocomplete(query: '20 Jay St'), isNotEmpty);
      });
    });
  });
}
