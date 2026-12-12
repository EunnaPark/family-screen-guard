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
