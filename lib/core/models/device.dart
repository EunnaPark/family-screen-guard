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

  const Device({
    required this.id,
    required this.name,
    required this.platform,
    this.fcmToken,
    required this.isActive,
    required this.linkedAt,
    this.protectionActive = false,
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
