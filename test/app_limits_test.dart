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

  test('normalizeDomain cleans pasted links and rejects junk', () {
    expect(normalizeDomain('https://www.Roblox.com/home?x=1'), 'roblox.com');
    expect(normalizeDomain('  naver.com. '), 'naver.com');
    expect(normalizeDomain('http://user@m.youtube.com:443/watch'), 'm.youtube.com');
    expect(normalizeDomain('kids.example.co.kr'), 'kids.example.co.kr');
    expect(normalizeDomain(''), isNull);
    expect(normalizeDomain('com'), isNull);
    expect(normalizeDomain('not a site'), isNull);
    expect(normalizeDomain('exa_mple.com'), isNull);
  });

  test('presetBlockedBy matches the site and its subdomains only', () {
    expect(presetBlockedBy('youtube.com')?.name, 'YouTube');
    expect(presetBlockedBy('m.youtube.com')?.name, 'YouTube');
    expect(presetBlockedBy('com'), isNull);
    expect(presetBlockedBy('notyoutube.com'), isNull);
  });

  test('browsers preset covers known browsers and has no website', () {
    expect(presetIdForPackage('com.android.chrome'), 'browsers');
    expect(presetIdForPackage('com.sec.android.app.sbrowser'), 'browsers');
    expect(limitPresets['browsers']!.packages, contains(allBrowsersMarker));
    expect(limitPresets['browsers']!.mainDomain, isNull);
    expect(expandBlocklist(['example.com']), ['example.com']);
  });

  test('LimitStatus counts down and reports time up', () {
    const s = LimitStatus(name: 'YouTube', minutes: 60, used: 25);
    expect(s.left, 35);
    expect(s.label, '35m left');
    expect(const LimitStatus(name: 'YouTube', minutes: 60, used: 75).label,
        "Time's up. Opens again tomorrow");
    expect(const LimitStatus(name: 'YouTube', minutes: 60, used: 75).left, 0);
    expect(const LimitStatus(name: 'TikTok', minutes: 0, used: 3).label, 'Blocked today');
    expect(const LimitStatus(name: 'YouTube', minutes: 90).label, '1h 30m a day');
    expect(LimitStatus.fromMap({'name': 'X', 'minutes': 30, 'used': -1}).used, isNull);
  });
}
