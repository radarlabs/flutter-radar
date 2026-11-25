import 'dart:async';

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_config.dart';
import '../support/e2e_support.dart';

/// Verified tracking and fraud. Needs a project with fraud on and the
/// production hosts; see E2EConfig.verifiedSkipReason.
void verifiedTrackingTests(E2EContext e2e) {
  group('verified tracking', skip: E2EConfig.verifiedSkipReason, () {
    setUp(() async {
      // The verified endpoints allow one request a second per user, and the
      // calls before each test can use it up, which fails with
      // ERROR_RATE_LIMIT.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    });

    test('revealRisk returns a token', () async {
      try {
        final token = await Radar.revealRisk();
        expect(token.id, isNotEmpty);
      } on RadarException catch (e) {
        if (e.status != RadarStatus.errorNotFound) rethrow;
        markTestSkipped(
          'The project has the reveal risk endpoint turned off '
          '(enableRevealRiskEndpoint), so the API returns 404.',
        );
      }
    });

    group('trackVerified', () {
      test('returns a token for the user and delivers onToken', () async {
        if (await skipWithoutLocationPermission()) return;
        final received = Completer<RadarTokenUpdate>();
        final subscription = Radar.onToken.listen((update) {
          if (!received.isCompleted) received.complete(update);
        });
        addTearDown(subscription.cancel);

        final token = await Radar.trackVerified(
          reason: 'e2e',
          transactionId: e2e.runId,
        );

        expect(token.token, isNotEmpty);
        // Simulators and emulators fail attestation, so passed is usually
        // false here; the typed field being parsed is what's checked.
        expect(token.expiresAt, isNotNull);
        expect(token.expiresIn, greaterThan(Duration.zero));
        expect(token.id, isNotEmpty);
        expect(token.user?.userId, e2e.runId);
        expect(token.user?.fraud, isNotNull);
        if (!token.passed) expect(token.failureReasons, isNotEmpty);

        final update = await received.future.timeout(callbackTimeout);
        expect(update.token.token, isNotEmpty);
      });

      test('with beacons and a desired accuracy', () async {
        if (await skipWithoutLocationPermission()) return;
        final token = await Radar.trackVerified(
          beacons: false,
          desiredAccuracy: RadarTrackingOptionsDesiredAccuracy.high,
        );
        expect(token.token, isNotEmpty);
      });

      test('returns the expected address and jurisdiction', () async {
        if (await skipWithoutLocationPermission()) return;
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
    });

    test('startTrackingVerified and stopTrackingVerified', () async {
      if (await skipWithoutLocationPermission()) return;
      addTearDown(Radar.stopTrackingVerified);
      await replied(
        Radar.startTrackingVerified(const Duration(minutes: 20), false),
      );
      expect(await Radar.isTrackingVerified(), isTrue);
      await replied(Radar.stopTrackingVerified());
      expect(await Radar.isTrackingVerified(), isFalse);
    });

    test('getVerifiedLocationToken returns a token', () async {
      if (await skipWithoutLocationPermission()) return;
      final token = await Radar.getVerifiedLocationToken();
      expect(token.token, isNotEmpty);
    });

    test('clearVerifiedLocationToken and isTrackingVerified', () async {
      await Radar.clearVerifiedLocationToken();
      expect(await Radar.isTrackingVerified(), isFalse);
    });
  });
}
