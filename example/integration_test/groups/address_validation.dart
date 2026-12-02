import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// Address validation. Needs an Enterprise plan or trial; without one, the
/// tests are skipped.
void addressValidationTests(E2EContext e2e) {
  group('address validation', () {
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
        markTestSkipped(
          'Address validation needs an Enterprise plan or trial '
          '(ERROR_PAYMENT_REQUIRED).',
        );
      }
    }

    group('validateStreetAddress', () {
      test('with only the required fields', () async {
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

      test('with a unit', () async {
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
    });

    group('validateAddressLabel', () {
      test('with only the required fields', () async {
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

      test('with a unit', () async {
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
  });
}
