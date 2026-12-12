import 'package:family_screen_guard/core/models/device_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('app limits survive a Firestore round trip', () {
    final rules = DeviceRules.fromMap({
      'dailyLimits': {'youtube': 60},
      'appLimits': [
        {'package': 'com.roblox.client', 'name': 'Roblox', 'minutes': 30},
      ],
    });
    expect(rules.appLimits.single.package, 'com.roblox.client');
    expect(rules.appLimits.single.minutes, 30);
    final again = DeviceRules.fromMap(rules.toMap());
    expect(again.appLimits.single.name, 'Roblox');
    expect(again.dailyLimits['youtube'], 60);
  });

  test('the filter runs while any limit is set', () {
    expect(DeviceRules.fromMap({}).filterRuns, isFalse);
    expect(
      DeviceRules.fromMap({
        'appLimits': [
          {'package': 'a.b', 'name': 'A', 'minutes': 15},
        ],
      }).filterRuns,
      isTrue,
    );
  });
}
