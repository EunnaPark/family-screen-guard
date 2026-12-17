import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../models/app_limits.dart';
import '../models/device_rules.dart';
import '../models/notification_settings.dart';
import '../models/usage_stat.dart';
import 'auth_service.dart';

final firestoreServiceProvider = Provider<FirestoreService>((ref) {
  // Rebuild on sign-in/out so streams re-subscribe with the current user.
  ref.watch(authStateProvider);
  return FirestoreService(ref.watch(authServiceProvider));
});

final devicesProvider = StreamProvider<List<Device>>((ref) {
  final user = ref.watch(authStateProvider).valueOrNull;
  if (user == null) return Stream.value(const []);
  return ref.watch(firestoreServiceProvider).devicesStream();
});

final rulesProvider = StreamProvider.autoDispose.family<DeviceRules, String>(
  (ref, deviceId) => ref.watch(firestoreServiceProvider).rulesStream(deviceId),
);

final todayUsageProvider = StreamProvider.autoDispose.family<DailyUsage?, String>(
  (ref, deviceId) => ref.watch(firestoreServiceProvider).todayUsageStream(deviceId),
);

/// The last [days] daily usage reports (today included), in no particular order.
final usageHistoryProvider = StreamProvider.autoDispose
    .family<List<DailyUsage>, ({String deviceId, int days})>(
  (ref, arg) => ref.watch(firestoreServiceProvider).usageHistoryStream(arg.deviceId, arg.days),
);

/// Apps installed on the child's phone (empty until the phone reports them).
final installedAppsProvider =
    StreamProvider.autoDispose.family<List<InstalledApp>, String>(
  (ref, deviceId) => ref.watch(firestoreServiceProvider).installedAppsStream(deviceId),
);

final notificationSettingsProvider =
    StreamProvider.autoDispose.family<NotificationSettings, String>(
  (ref, deviceId) =>
      ref.watch(firestoreServiceProvider).notificationSettingsStream(deviceId),
);

class FirestoreService {
  FirestoreService(this._auth);

  final AuthService _auth;
  final _db = FirebaseFirestore.instance;

  String get _uid => _auth.currentUser!.uid;

  CollectionReference get _devicesCol =>
      _db.collection('users').doc(_uid).collection('devices');

  // ── Devices ──────────────────────────────────────────────

  Stream<List<Device>> devicesStream() => _devicesCol
      .orderBy('linkedAt', descending: true)
      .snapshots()
      .map((s) => s.docs.map(Device.fromFirestore).toList());

  /// Creates the rules doc too: on the child, a missing rules doc means "device deleted".
  Future<void> addDevice(Device device) {
    final ref = _devicesCol.doc(device.id);
    return (_db.batch()
          ..set(ref, device.toMap())
          ..set(ref.collection('config').doc('rules'), DeviceRules.empty().toMap()))
        .commit();
  }

  static const pairingCodeLifetime = Duration(minutes: 15);

  /// Makes a fresh one-time pairing code (`parentUid:deviceId:token`) for the QR.
  /// The token is random, readable only by the parent, valid for 15 minutes and used up
  /// by the first phone that scans it. Showing a new code cancels the previous one.
  Future<String> createPairingCode(String deviceId) async {
    final random = Random.secure();
    final token = base64UrlEncode(List.generate(24, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    await _devicesCol.doc(deviceId).update({
      'pairingToken': token,
      'pairingExpiresAt':
          Timestamp.fromDate(DateTime.now().add(pairingCodeLifetime)),
    });
    return '$_uid:$deviceId:$token';
  }

  /// Firestore doesn't cascade deletes, so subcollections are removed explicitly.
  Future<void> deleteDevice(String deviceId) async {
    final device = _devicesCol.doc(deviceId);
    // Delete the rules first, on their own: the child still has access at this point,
    // sees the rules disappear and switches its filter off.
    await device.collection('config').doc('rules').delete();

    final batch = _db.batch();
    for (final name in const ['config', 'usageStats', 'alerts', 'deviceInfo']) {
      final docs = await device.collection(name).get();
      for (final doc in docs.docs) {
        batch.delete(doc.reference);
      }
    }
    batch.delete(device);
    await batch.commit();
  }

  // ── Rules ─────────────────────────────────────────────────

  Stream<DeviceRules> rulesStream(String deviceId) => _devicesCol
      .doc(deviceId)
      .collection('config')
      .doc('rules')
      .snapshots()
      .map(DeviceRules.fromFirestore);

  Future<void> updateRules(String deviceId, DeviceRules rules) => _devicesCol
      .doc(deviceId)
      .collection('config')
      .doc('rules')
      .set(rules.toMap());

  Future<void> setFilterEnabled(String deviceId, bool enabled) =>
      _devicesCol.doc(deviceId).collection('config').doc('rules').set(
        {'filterEnabled': enabled},
        SetOptions(merge: true),
      );

  Future<void> setUninstallProtection(String deviceId, bool enabled) =>
      _devicesCol.doc(deviceId).collection('config').doc('rules').set(
        {'uninstallProtection': enabled},
        SetOptions(merge: true),
      );

  Stream<List<InstalledApp>> installedAppsStream(String deviceId) => _devicesCol
      .doc(deviceId)
      .collection('deviceInfo')
      .doc('apps')
      .snapshots()
      .map((s) => [
            for (final m in (s.data()?['apps'] as List? ?? const []))
              InstalledApp.fromMap(Map<String, dynamic>.from(m as Map)),
          ]);

  /// Rule for a preset app: [minutes] null = allowed, 0 = blocked, else a daily limit.
  /// [replacesDomains]: Block-tab entries that blocked this app before; they're removed
  /// so the app's select box is the only place that controls it.
  Future<void> setDailyLimit(
    String deviceId,
    String presetId,
    int? minutes, {
    List<String> replacesDomains = const [],
  }) =>
      _devicesCol.doc(deviceId).collection('config').doc('rules').set(
        {
          'dailyLimits': {presetId: minutes ?? FieldValue.delete()},
          if (replacesDomains.isNotEmpty)
            'blockedDomains': FieldValue.arrayRemove(replacesDomains),
        },
        SetOptions(merge: true),
      );

  /// Sets ([minutes]) or removes (null) the limit on one app, given the current list.
  Future<void> setAppLimit(
    String deviceId,
    List<AppLimit> current, {
    required String package,
    required String name,
    int? minutes,
  }) {
    final updated = [
      for (final l in current)
        if (l.package != package) l,
      if (minutes != null) AppLimit(package: package, name: name, minutes: minutes),
    ];
    return _devicesCol.doc(deviceId).collection('config').doc('rules').set(
      {'appLimits': [for (final l in updated) l.toMap()]},
      SetOptions(merge: true),
    );
  }

  /// Adds a site and turns website blocking on, since adding one means "block it".
  /// For a preset app's site (e.g. youtube.com) any time limit for that app is cleared:
  /// the site blocks the app all day, so a leftover limit would contradict it.
  Future<void> addBlockedDomain(String deviceId, String domain, {String? presetId}) =>
      _devicesCol.doc(deviceId).collection('config').doc('rules').set(
        {
          'blockedDomains': FieldValue.arrayUnion([domain]),
          'filterEnabled': true,
          if (presetId != null) 'dailyLimits': {presetId: FieldValue.delete()},
        },
        SetOptions(merge: true),
      );

  Future<void> removeBlockedDomain(String deviceId, String domain) =>
      _devicesCol.doc(deviceId).collection('config').doc('rules').set(
        {'blockedDomains': FieldValue.arrayRemove([domain])},
        SetOptions(merge: true),
      );

  // ── Notification settings ─────────────────────────────────

  Stream<NotificationSettings> notificationSettingsStream(String deviceId) =>
      _devicesCol
          .doc(deviceId)
          .collection('config')
          .doc('notificationSettings')
          .snapshots()
          .map((s) => s.exists
              ? NotificationSettings.fromFirestore(s)
              : NotificationSettings.defaults());

  Future<void> updateNotificationSettings(
    String deviceId,
    NotificationSettings settings,
  ) =>
      _devicesCol
          .doc(deviceId)
          .collection('config')
          .doc('notificationSettings')
          .set(settings.toMap());

  /// 부모가 아이 기기에 알림 전송 (Firestore 큐 방식)
  Future<void> sendAlertToDevice({
    required String deviceId,
    required String title,
    required String body,
  }) =>
      _devicesCol.doc(deviceId).collection('alerts').add({
        'title': title,
        'body': body,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

  /// 아이가 부모에게 연장 요청 전송
  Future<void> sendExtensionRequest({
    required String parentUid,
    required String deviceId,
    required String deviceName,
  }) =>
      FirebaseFirestore.instance
          .collection('users')
          .doc(parentUid)
          .collection('extensionRequests')
          .add({
        'deviceId': deviceId,
        'deviceName': deviceName,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

  // ── Usage stats ───────────────────────────────────────────

  Future<DailyUsage?> getTodayUsage(String deviceId) async {
    final today = _todayKey();
    final doc = await _devicesCol
        .doc(deviceId)
        .collection('usageStats')
        .doc(today)
        .get();
    if (!doc.exists) return null;
    return DailyUsage.fromFirestore(doc);
  }

  Stream<DailyUsage?> todayUsageStream(String deviceId) {
    final today = _todayKey();
    return _devicesCol
        .doc(deviceId)
        .collection('usageStats')
        .doc(today)
        .snapshots()
        .map((doc) => doc.exists ? DailyUsage.fromFirestore(doc) : null);
  }

  Stream<List<DailyUsage>> usageHistoryStream(String deviceId, int days) {
    final now = DateTime.now();
    final from = usageDayKey(DateTime(now.year, now.month, now.day - (days - 1)));
    return _devicesCol
        .doc(deviceId)
        .collection('usageStats')
        .where(FieldPath.documentId, isGreaterThanOrEqualTo: from)
        .snapshots()
        .map((s) => s.docs.map(DailyUsage.fromFirestore).toList());
  }

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }
}
