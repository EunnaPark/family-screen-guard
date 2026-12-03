import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => NotificationService(),
);

const _channelId = 'family_guard_alerts';
const _channelName = 'Family Screen Guard';

/// 로컬 알림 표시 + FCM 초기화 + Firestore 알림 큐 구독
class NotificationService {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  StreamSubscription<QuerySnapshot>? _alertSub;
  StreamSubscription<QuerySnapshot>? _requestSub;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    if (!kIsWeb) {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        const InitializationSettings(android: androidInit, iOS: iosInit),
      );
    }

    // FCM 포그라운드 메시지 → 로컬 알림으로 표시 (웹은 브라우저 알림 미지원)
    FirebaseMessaging.onMessage.listen((msg) {
      if (kIsWeb) return;
      final title = msg.notification?.title ?? '알림';
      final body = msg.notification?.body ?? '';
      showNotification(title: title, body: body);
    });
  }

  /// 알림 권한 요청 (Android 13+ / iOS)
  Future<bool> requestPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    final granted =
        settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;

    if (granted) {
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    }
    return granted;
  }

  /// FCM 토큰을 Firestore에 저장
  Future<void> saveFcmToken({
    required String parentUid,
    required String deviceId,
  }) async {
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;
      await FirebaseFirestore.instance
          .collection('users')
          .doc(parentUid)
          .collection('devices')
          .doc(deviceId)
          .update({'fcmToken': token});
      debugPrint('[FCM] Token saved');

      // 토큰 갱신 시 자동 업데이트
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) {
        FirebaseFirestore.instance
            .collection('users')
            .doc(parentUid)
            .collection('devices')
            .doc(deviceId)
            .update({'fcmToken': newToken});
      });
    } catch (e) {
      debugPrint('[FCM] Token save failed: $e');
    }
  }

  /// 로컬 알림 표시 (웹은 no-op)
  Future<void> showNotification({
    required String title,
    required String body,
    int id = 0,
  }) async {
    if (kIsWeb) return;
    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      importance: Importance.high,
      priority: Priority.high,
    );
    const iosDetails = DarwinNotificationDetails();
    await _plugin.show(
      id,
      title,
      body,
      const NotificationDetails(android: androidDetails, iOS: iosDetails),
    );
  }

  // ── 아이 기기: Firestore 알림 큐 구독 ──────────────────────────

  /// 부모가 보낸 알림(alerts 컬렉션)을 구독해 로컬 알림으로 표시
  void listenForAlerts({
    required String parentUid,
    required String deviceId,
    required bool notificationsEnabled,
  }) {
    _alertSub?.cancel();
    if (!notificationsEnabled) return;

    final col = FirebaseFirestore.instance
        .collection('users')
        .doc(parentUid)
        .collection('devices')
        .doc(deviceId)
        .collection('alerts')
        .where('read', isEqualTo: false)
        .limit(5);

    _alertSub = col.snapshots().listen((snap) async {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final d = change.doc.data()!;
        await showNotification(
          title: d['title'] as String? ?? '알림',
          body: d['body'] as String? ?? '',
          id: change.doc.id.hashCode,
        );
        await change.doc.reference
            .update({'read': true})
            .catchError((Object e) => debugPrint('[Notif] mark read failed: $e'));
      }
    }, onError: (Object e) => debugPrint('[Notif] listener error: $e'));
  }

  // ── 부모 기기: 연장 요청 구독 ──────────────────────────────────

  /// 아이들이 보낸 연장 요청을 구독해 로컬 알림으로 표시
  void listenForExtensionRequests({
    required String parentUid,
    required bool notificationsEnabled,
  }) {
    _requestSub?.cancel();
    if (!notificationsEnabled) return;

    final col = FirebaseFirestore.instance
        .collection('users')
        .doc(parentUid)
        .collection('extensionRequests')
        .where('read', isEqualTo: false)
        .limit(10);

    _requestSub = col.snapshots().listen((snap) async {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final d = change.doc.data()!;
        await showNotification(
          title: '⏱ 시간 연장 요청',
          body: '${d['deviceName'] ?? '기기'}에서 시간 연장을 요청했어요',
          id: change.doc.id.hashCode,
        );
        await change.doc.reference
            .update({'read': true})
            .catchError((Object e) => debugPrint('[Notif] mark read failed: $e'));
      }
    }, onError: (Object e) => debugPrint('[Notif] listener error: $e'));
  }

  void stopListening() {
    _alertSub?.cancel();
    _requestSub?.cancel();
    _alertSub = null;
    _requestSub = null;
  }
}
