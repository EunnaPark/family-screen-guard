import 'package:cloud_firestore/cloud_firestore.dart';

class Device {
  final String id;
  final String name;
  final String platform; // 'android' | 'ios'
  final String? fcmToken;
  final bool isActive;
  final DateTime linkedAt;
  /// Reported by the child phone: true while uninstall protection is in force.
  final bool protectionActive;
  /// Last check-in from the child phone (every 15 min while the filter runs).
  final DateTime? lastSeen;
  /// When protection was switched off on the phone itself, and how
  /// ('admin_disabled' or 'vpn_off').
  final DateTime? tamperedAt;
  final String? tamperReason;

  const Device({
    required this.id,
    required this.name,
    required this.platform,
    this.fcmToken,
    required this.isActive,
    required this.linkedAt,
    this.protectionActive = false,
    this.lastSeen,
    this.tamperedAt,
    this.tamperReason,
  });

  factory Device.fromFirestore(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>;
    return Device(
      id: doc.id,
      name: d['name'] as String,
      platform: d['platform'] as String,
      fcmToken: d['fcmToken'] as String?,
      isActive: d['isActive'] as bool? ?? true,
      linkedAt: (d['linkedAt'] as Timestamp).toDate(),
      protectionActive: d['protectionActive'] as bool? ?? false,
      lastSeen: (d['lastSeen'] as Timestamp?)?.toDate(),
      tamperedAt: (d['tamperedAt'] as Timestamp?)?.toDate(),
      tamperReason: d['tamperReason'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'platform': platform,
        'fcmToken': fcmToken,
        'isActive': isActive,
        'linkedAt': Timestamp.fromDate(linkedAt),
      };
}

/// Something the parent should look at, or null if the phone looks fine.
/// [filterExpected]: the filter or bedtime is on, so the phone should be checking in.
/// [protectionWanted]: the parent's Uninstall Protection switch is on.
String? deviceWarning(
  Device device, {
  required bool filterExpected,
  required bool protectionWanted,
  DateTime? now,
}) {
  now ??= DateTime.now();
  final tampered = device.tamperedAt;
  if (tampered != null && now.difference(tampered) < const Duration(days: 7)) {
    // Cleared once the filter checks in again / protection is back on.
    if (device.tamperReason == 'vpn_off' && filterExpected && _seenBefore(device.lastSeen, tampered)) {
      return 'The filter was switched off on the phone (${_ago(tampered, now)})';
    }
    if (device.tamperReason == 'admin_disabled' && protectionWanted && !device.protectionActive) {
      return 'Uninstall protection was switched off on the phone (${_ago(tampered, now)})';
    }
  }
  final seen = device.lastSeen;
  if (filterExpected && seen != null && now.difference(seen) > const Duration(hours: 2)) {
    return "Phone hasn't checked in for ${_ago(seen, now).replaceAll(' ago', '')} — "
        'it may be off or offline, or the app was removed';
  }
  return null;
}

// A VPN switch-off stays a warning until the phone checks in again with the filter back on.
bool _seenBefore(DateTime? lastSeen, DateTime tamperedAt) =>
    lastSeen == null || !lastSeen.isAfter(tamperedAt.add(const Duration(minutes: 1)));

String _ago(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 48) return '${d.inHours} h ago';
  return '${d.inDays} days ago';
}
