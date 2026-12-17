import 'package:family_screen_guard/core/models/usage_stat.dart';
import 'package:flutter_test/flutter_test.dart';

DailyUsage day(String date, Map<String, int> apps) => DailyUsage(
      date: date,
      apps: [
        for (final e in apps.entries)
          AppUsage(appId: e.key, appName: e.key, minutes: e.value, package: 'pkg.${e.key}'),
      ],
      totalMinutes: apps.values.fold(0, (a, b) => a + b),
    );

void main() {
  test('lastUsageDays lists every calendar day, oldest first, with gaps empty', () {
    final days = lastUsageDays(
      [day('2026-12-17', {'a': 30}), day('2026-12-15', {'a': 10})],
      DateTime(2026, 12, 17, 20),
      3,
    );
    expect(days.map((d) => d.key), ['2026-12-15', '2026-12-16', '2026-12-17']);
    expect(days.map((d) => d.minutes), [10, 0, 30]);
    expect(days[1].usage, isNull);
  });

  test('lastUsageDays crosses month and year boundaries', () {
    final days = lastUsageDays([], DateTime(2027, 1, 1), 3);
    expect(days.map((d) => d.key), ['2026-12-30', '2026-12-31', '2027-01-01']);
  });

  test('combinedAppUsage sums per app across days, most used first', () {
    final days = lastUsageDays(
      [day('2026-12-16', {'a': 30, 'b': 5}), day('2026-12-17', {'b': 40})],
      DateTime(2026, 12, 17),
      2,
    );
    final combined = combinedAppUsage(days);
    expect(combined.map((a) => (a.appName, a.minutes)), [('b', 45), ('a', 30)]);
  });
}
