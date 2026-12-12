import 'package:cloud_firestore/cloud_firestore.dart';

class BedtimeSchedule {
  final String start; // e.g. "22:00"
  final String end;   // e.g. "07:00"
  final bool enabled;

  const BedtimeSchedule({
    required this.start,
    required this.end,
    required this.enabled,
  });

  factory BedtimeSchedule.fromMap(Map<String, dynamic> m) => BedtimeSchedule(
        start: m['start'] as String? ?? '22:00',
        end: m['end'] as String? ?? '07:00',
        enabled: m['enabled'] as bool? ?? false,
      );

  Map<String, dynamic> toMap() => {'start': start, 'end': end, 'enabled': enabled};

  BedtimeSchedule copyWith({String? start, String? end, bool? enabled}) =>
      BedtimeSchedule(
        start: start ?? this.start,
        end: end ?? this.end,
        enabled: enabled ?? this.enabled,
      );
}

class DeviceRules {
  final bool filterEnabled;
  /// Parent's switch. Only takes effect on phones set up in device-owner mode.
  final bool uninstallProtection;
  final List<String> blockedDomains;
  final List<String> blockedApps;
  final Map<String, int> dailyLimits; // appId → minutes
  final BedtimeSchedule bedtime;

  const DeviceRules({
    this.filterEnabled = false,
    this.uninstallProtection = true,
    required this.blockedDomains,
    required this.blockedApps,
    required this.dailyLimits,
    required this.bedtime,
  });

  /// The phone's filter runs (and checks in) whenever any of these is on.
  bool get filterRuns => filterEnabled || bedtime.enabled || dailyLimits.isNotEmpty;

  factory DeviceRules.empty() => DeviceRules(
        blockedDomains: const [],
        blockedApps: const [],
        dailyLimits: const {},
        bedtime: const BedtimeSchedule(start: '22:00', end: '07:00', enabled: false),
      );

  factory DeviceRules.fromMap(Map<String, dynamic> d) => DeviceRules(
        filterEnabled: d['filterEnabled'] as bool? ?? false,
        uninstallProtection: d['uninstallProtection'] as bool? ?? true,
        blockedDomains: List<String>.from(d['blockedDomains'] ?? []),
        blockedApps: List<String>.from(d['blockedApps'] ?? []),
        dailyLimits: Map<String, int>.from(d['dailyLimits'] ?? {}),
        bedtime: BedtimeSchedule.fromMap(
            Map<String, dynamic>.from(d['bedtime'] ?? {})),
      );

  factory DeviceRules.fromFirestore(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    return DeviceRules.fromMap(d);
  }

  Map<String, dynamic> toMap() => {
        'filterEnabled': filterEnabled,
        'uninstallProtection': uninstallProtection,
        'blockedDomains': blockedDomains,
        'blockedApps': blockedApps,
        'dailyLimits': dailyLimits,
        'bedtime': bedtime.toMap(),
      };
}
