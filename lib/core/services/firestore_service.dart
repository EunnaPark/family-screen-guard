import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../models/device_rules.dart';
import '../models/usage_stat.dart';
import 'auth_service.dart';

final firestoreServiceProvider = Provider<FirestoreService>(
  (ref) => FirestoreService(ref.watch(authServiceProvider)),
);

final devicesProvider = StreamProvider<List<Device>>((ref) {
  return ref.watch(firestoreServiceProvider).devicesStream();
});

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

  Future<void> addDevice(Device device) =>
      _devicesCol.doc(device.id).set(device.toMap());

  Future<void> deleteDevice(String deviceId) =>
      _devicesCol.doc(deviceId).delete();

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

  Future<void> addBlockedDomain(String deviceId, String domain) =>
      _devicesCol.doc(deviceId).collection('config').doc('rules').update({
        'blockedDomains': FieldValue.arrayUnion([domain]),
      });

  Future<void> removeBlockedDomain(String deviceId, String domain) =>
      _devicesCol.doc(deviceId).collection('config').doc('rules').update({
        'blockedDomains': FieldValue.arrayRemove([domain]),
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

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }
}
