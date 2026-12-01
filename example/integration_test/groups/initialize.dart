import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_config.dart';
import '../support/e2e_support.dart';

/// Initializing with options. Runs last, since initializing again can change
/// how later calls behave.
void initializeTests(E2EContext e2e) {
  group('initialize', () {
    test('with every option', () async {
      // None of the options can be read back, so this checks that initialize
      // completes and the SDK still works. The values are the SDK defaults,
      // so the run ends with the SDK as the suite's setUpAll left it.
      await replied(
        Radar.initialize(
          E2EConfig.publishableKey,
          options: const RadarInitializeOptions(
            fraud: false,
            silentPush: false,
            trackVerifiedAutoFailover: true,
            networkTimeout: Duration(seconds: 10),
            ipChangeDebounceInterval: Duration(seconds: 10),
            autoLogNotificationConversions: false,
            autoHandleNotificationDeepLinks: false,
          ),
        ),
      );
      expect(await Radar.isInitialized(), isTrue);
      final result = await Radar.trackOnce(location: nyc);
      expect(result.user?.userId, e2e.runId);
    });
  });
}
