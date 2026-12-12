import 'package:family_screen_guard/core/models/app_limits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final tiktok = limitPresets['tiktok']!;

  test('blocking a known site blocks the whole app', () {
    final list = expandBlocklist(['tiktok.com', 'example.com']);
    expect(list, containsAll(['tiktok.com', 'tiktokv.com', 'tiktokcdn.com', 'example.com']));
    expect(expandBlocklist(['example.com']), ['example.com']);
  });

  test('Block tab and Daily Limits agree', () {
    expect(presetBlockedAllDay(tiktok, filterEnabled: true, blockedDomains: ['tiktok.com']),
        isTrue);
    expect(presetBlockedAllDay(tiktok, filterEnabled: true, blockedDomains: ['TikTok.com']),
        isTrue);
    expect(presetBlockedAllDay(tiktok, filterEnabled: false, blockedDomains: ['tiktok.com']),
        isFalse, reason: 'filter off: the Block tab does nothing');
    expect(presetBlockedAllDay(tiktok, filterEnabled: true, blockedDomains: ['youtube.com']),
        isFalse);
  });

  test('known apps map to their preset', () {
    expect(presetIdForPackage('com.google.android.youtube'), 'youtube');
    expect(presetIdForPackage('com.roblox.client'), isNull);
  });
}
