import 'package:cloud_firestore/cloud_firestore.dart';

class AppUsage {
  final String appId;
  final String appName;
  final int minutes;
  /// Real package name ([appId] has dots replaced by underscores).
  final String package;

  const AppUsage({
    required this.appId,
    required this.appName,
    required this.minutes,
    required this.package,
  });

  factory AppUsage.fromMap(String id, Map<String, dynamic> m) => AppUsage(
        appId: id,
        appName: m['name'] as String? ?? id,
        minutes: m['minutes'] as int? ?? 0,
        // Older reports had no package field; underscores are rare in package names.
        package: m['package'] as String? ?? id.replaceAll('_', '.'),
      );
}

class DailyUsage {
  final String date; // 'yyyy-MM-dd'
  final List<AppUsage> apps;
  final int totalMinutes;

  const DailyUsage({
    required this.date,
    required this.apps,
    required this.totalMinutes,
  });

  factory DailyUsage.fromFirestore(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    final appsMap = Map<String, dynamic>.from(d['apps'] ?? {});
    final apps = appsMap.entries
        .map((e) => AppUsage.fromMap(e.key, Map<String, dynamic>.from(e.value as Map)))
        .toList()
      ..sort((a, b) => b.minutes.compareTo(a.minutes));

    return DailyUsage(
      date: doc.id,
      apps: apps,
      totalMinutes: d['totalMinutes'] as int? ?? 0,
    );
  }
}

/// 'yyyy-MM-dd' in local time: the id of a day's usage doc.
String usageDayKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// One calendar day in the history; [usage] is null when the phone sent nothing that day.
class UsageDay {
  const UsageDay(this.date, this.usage);

  final DateTime date;
  final DailyUsage? usage;

  String get key => usageDayKey(date);
  int get minutes => usage?.totalMinutes ?? 0;
}

/// The [days] calendar days ending [today], oldest first, matched with their reports.
List<UsageDay> lastUsageDays(List<DailyUsage> reports, DateTime today, int days) {
  final byKey = {for (final r in reports) r.date: r};
  return [
    for (var i = days - 1; i >= 0; i--)
      // Calendar arithmetic, so daylight-saving changes don't skip or repeat a day.
      DateTime(today.year, today.month, today.day - i),
  ].map((d) => UsageDay(d, byKey[usageDayKey(d)])).toList();
}

/// Per-app totals across [days], most used first.
List<AppUsage> combinedAppUsage(Iterable<UsageDay> days) {
  final totals = <String, AppUsage>{};
  for (final day in days) {
    for (final app in day.usage?.apps ?? const <AppUsage>[]) {
      final prev = totals[app.package];
      totals[app.package] = AppUsage(
        appId: app.appId,
        appName: app.appName,
        package: app.package,
        minutes: (prev?.minutes ?? 0) + app.minutes,
      );
    }
  }
  return totals.values.toList()..sort((a, b) => b.minutes.compareTo(a.minutes));
}
