import 'package:flutter_radar/flutter_radar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/e2e_support.dart';

/// Setters and getters for the SDK's local state, set up in the suite's
/// setUpAll or here.
void userStateTests(E2EContext e2e) {
  group('user state', () {
    test('isInitialized and sdkVersion', () async {
      expect(await Radar.isInitialized(), isTrue);
      expect(await Radar.sdkVersion(), isNotEmpty);
    });

    test('setUserId, setDescription and setMetadata round-trip', () async {
      expect(await Radar.getUserId(), e2e.runId);
      expect(await Radar.getDescription(), e2e.description);
      expect(await Radar.getMetadata(), e2e.metadata);
    });

    test('setTags, addTags and removeTags round-trip', () async {
      await Radar.setTags(['e2e', 'flutter']);
      expect(await Radar.getTags(), unorderedEquals(['e2e', 'flutter']));
      await Radar.addTags(['extra']);
      expect(await Radar.getTags(), contains('extra'));
      await Radar.removeTags(['extra']);
      expect(await Radar.getTags(), isNot(contains('extra')));
    });

    test('setProduct and setUserLanguage round-trip', () async {
      await Radar.setProduct('flutter-e2e');
      expect(await Radar.getProduct(), 'flutter-e2e');
      await Radar.setUserLanguage('en');
      expect(await Radar.getUserLanguage(), 'en');
    });

    test('setProduct and setUserLanguage clear with null', () async {
      await Radar.setProduct('flutter-e2e');
      await Radar.setProduct(null);
      expect(await Radar.getProduct(), isNull);
      await Radar.setUserLanguage('en');
      await Radar.setUserLanguage(null);
      expect(await Radar.getUserLanguage(), isNull);
    });

    test('setExpectedJurisdiction sets and clears', () async {
      // There's no getter; the verified tracking group checks that the
      // jurisdiction reaches the server.
      await replied(
        Radar.setExpectedJurisdiction(countryCode: 'US', stateCode: 'NY'),
      );
      await replied(Radar.setExpectedJurisdiction());
    });

    test('setExpectedAddress sets and clears', () async {
      // There's no getter; the verified tracking group checks that the
      // address reaches the server.
      await replied(
        Radar.setExpectedAddress('841 Broadway, New York, NY 10003'),
      );
      await replied(Radar.setExpectedAddress(null));
    });
  });
}
