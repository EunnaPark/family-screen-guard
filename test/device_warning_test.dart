import 'package:family_screen_guard/core/models/device.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 7, 12);
  Device device({
    bool protectionActive = true,
    DateTime? lastSeen,
    DateTime? tamperedAt,
    String? tamperReason,
  }) =>
      Device(
        id: 'd',
        name: 'Ella',
        platform: 'android',
        isActive: true,
        linkedAt: now,
        protectionActive: protectionActive,
        lastSeen: lastSeen,
        tamperedAt: tamperedAt,
        tamperReason: tamperReason,
      );

  String? warn(Device d, {bool filter = true, bool wanted = true}) =>
      deviceWarning(d, filterExpected: filter, protectionWanted: wanted, now: now);

  test('healthy phone has no warning', () {
    expect(warn(device(lastSeen: now.subtract(const Duration(minutes: 10)))), isNull);
  });

  test('admin switched off warns while protection is still off', () {
    final t = now.subtract(const Duration(minutes: 30));
    final d = device(protectionActive: false, lastSeen: t, tamperedAt: t, tamperReason: 'admin_disabled');
    expect(warn(d), contains('Uninstall protection was switched off'));
    expect(warn(d, wanted: false), isNull, reason: 'parent turned it off on purpose');
  });

  test('admin warning clears once protection is back on', () {
    final t = now.subtract(const Duration(minutes: 30));
    expect(
      warn(device(lastSeen: now, tamperedAt: t, tamperReason: 'admin_disabled')),
      isNull,
    );
  });

  test('vpn switched off warns until the filter checks in again', () {
    final t = now.subtract(const Duration(minutes: 20));
    expect(warn(device(lastSeen: t, tamperedAt: t, tamperReason: 'vpn_off')),
        contains('filter was switched off'));
    expect(warn(device(lastSeen: now, tamperedAt: t, tamperReason: 'vpn_off')), isNull);
  });

  test('stale check-in warns only when the filter should be running', () {
    final d = device(lastSeen: now.subtract(const Duration(hours: 3)));
    expect(warn(d), contains("hasn't checked in for 3 h"));
    expect(warn(d, filter: false), isNull);
  });
}
