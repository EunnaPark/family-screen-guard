import 'package:cloud_firestore/cloud_firestore.dart';

class NotificationSettings {
  final bool enabled;
  final bool bedtimeAlert;     // 취침 모드 시작 시 아이 기기에 알림
  final bool extensionRequest; // 아이가 시간 연장 요청 버튼을 사용할 수 있음

  const NotificationSettings({
    required this.enabled,
    required this.bedtimeAlert,
    required this.extensionRequest,
  });

  factory NotificationSettings.defaults() => const NotificationSettings(
        enabled: true,
        bedtimeAlert: true,
        extensionRequest: true,
      );

  factory NotificationSettings.fromMap(Map<String, dynamic> m) =>
      NotificationSettings(
        enabled: m['enabled'] as bool? ?? true,
        bedtimeAlert: m['bedtimeAlert'] as bool? ?? true,
        extensionRequest: m['extensionRequest'] as bool? ?? true,
      );

  factory NotificationSettings.fromFirestore(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    return NotificationSettings.fromMap(d);
  }

  Map<String, dynamic> toMap() => {
        'enabled': enabled,
        'bedtimeAlert': bedtimeAlert,
        'extensionRequest': extensionRequest,
      };

  NotificationSettings copyWith({
    bool? enabled,
    bool? bedtimeAlert,
    bool? extensionRequest,
  }) =>
      NotificationSettings(
        enabled: enabled ?? this.enabled,
        bedtimeAlert: bedtimeAlert ?? this.bedtimeAlert,
        extensionRequest: extensionRequest ?? this.extensionRequest,
      );
}
