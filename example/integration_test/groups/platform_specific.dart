import 'dart:ui' show Color;

import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// Methods that do little or nothing on one platform, or have no observable
/// result. Each test checks only that the call completes. On the other
/// platform, the platform-only methods return without calling native.
void platformSpecificTests(E2EContext e2e) {
  group('platform-specific methods complete', () {
    test('logBackgrounding and logResigningActive', () async {
      await replied(Radar.logBackgrounding());
      await replied(Radar.logResigningActive());
    });

    test('logTermination', () async {
      await replied(Radar.logTermination());
    });

    test('setPushNotificationToken sets and clears', () async {
      await replied(Radar.setPushNotificationToken('flutter-e2e-token'));
      await replied(Radar.setPushNotificationToken(null));
    });

    group('setNotificationOptions', () {
      test('with every field', () async {
        await replied(
          Radar.setNotificationOptions(
            const RadarNotificationOptions(
              iconString: 'ic_launcher',
              iconColor: Color(0xFF000000),
              foregroundServiceIconString: 'ic_launcher',
              foregroundServiceIconColor: Color(0xFF112233),
              eventIconString: 'ic_launcher',
              eventIconColor: Color(0xFF445566),
              deepLink: 'flutterradar://e2e',
            ),
          ),
        );
      });

      test('with no fields', () async {
        await replied(
          Radar.setNotificationOptions(const RadarNotificationOptions()),
        );
      });
    });

    group('setForegroundServiceOptions', () {
      test('with every field', () async {
        // Tracking isn't started with the foreground service, so the
        // notification is never shown.
        await replied(
          Radar.setForegroundServiceOptions(
            const RadarForegroundServiceOptions(
              text: 'Tracking for the e2e suite',
              title: 'flutter_radar e2e',
              icon: 1,
              iconString: 'ic_launcher',
              iconColor: Color(0xFF000000),
              updatesOnly: true,
              activity: 'io.radar.example.MainActivity',
              importance: 2,
              id: 4242,
              channelName: 'flutter_radar e2e',
              deepLink: 'flutterradar://e2e',
            ),
          ),
        );
      });

      test('with no fields', () async {
        await replied(
          Radar.setForegroundServiceOptions(
            const RadarForegroundServiceOptions(),
          ),
        );
      });
    });
  });
}
