import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_limits.dart';

final usageServiceProvider = Provider<UsageService>((ref) => UsageService());

/// Reads today's per-app screen time on the child phone and uploads it.
class UsageService {
  static const _channel = MethodChannel('com.guardapp.family_screen_guard/usage');

  Future<bool> hasPermission() async {
    if (kIsWeb) return false;
    return await _channel.invokeMethod<bool>('hasPermission') ?? false;
  }

  Future<void> openSettings() async {
    if (kIsWeb) return;
    await _channel.invokeMethod('openSettings');
  }

  /// Each rule's standing today (used / left), computed on the phone like the blocker does.
  Future<List<LimitStatus>> limitStatus() async {
    if (kIsWeb) return const [];
    final raw = await _channel.invokeListMethod<Map>('limitStatus') ?? [];
    return raw.map(LimitStatus.fromMap).toList();
  }

  /// Total screen time today in minutes (launchable apps), or null if it can't be read.
  Future<int?> todayTotalMinutes() async {
    if (kIsWeb || !await hasPermission()) return null;
    final raw = await _channel.invokeListMethod<Map>('todayUsage') ?? [];
    return raw.fold<int>(0, (total, a) => total + (a['minutes'] as int));
  }

  String? _lastInstalledReport;

  /// Sends the list of home-screen apps for the parent's app picker; skipped when unchanged.
  Future<void> reportInstalledApps({required String parentUid, required String deviceId}) async {
    if (kIsWeb) return;
    final raw = await _channel.invokeListMethod<Map>('installedApps') ?? [];
    final apps = [
      for (final a in raw.take(500)) {'package': a['package'], 'name': a['name']},
    ];
    final signature = apps.map((a) => a['package']).join(',');
    if (signature == _lastInstalledReport) return;
    await FirebaseFirestore.instance
        .doc('users/$parentUid/devices/$deviceId/deviceInfo/apps')
        .set({'apps': apps, 'updatedAt': FieldValue.serverTimestamp()});
    _lastInstalledReport = signature;
  }

  Future<void> report({required String parentUid, required String deviceId}) async {
    if (kIsWeb || !await hasPermission()) return;

    final raw = await _channel.invokeListMethod<Map>('todayUsage') ?? [];
    final apps = <String, Map<String, dynamic>>{};
    var total = 0;
    for (final a in raw) {
      final minutes = a['minutes'] as int;
      // Firestore field names can't hold dots reliably; keep the real name separately.
      apps[(a['package'] as String).replaceAll('.', '_')] = {
        'name': a['name'],
        'package': a['package'],
        'minutes': minutes,
      };
      total += minutes;
    }

    final now = DateTime.now();
    final day =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    await FirebaseFirestore.instance
        .collection('users')
        .doc(parentUid)
        .collection('devices')
        .doc(deviceId)
        .collection('usageStats')
        .doc(day)
        .set({
      'apps': apps,
      'totalMinutes': total,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }
}
