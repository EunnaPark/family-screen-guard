import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device_rules.dart';
import 'device_identity_service.dart';
import 'vpn_service.dart';

final rulesSyncServiceProvider = Provider<RulesSyncService>((ref) {
  final sync = RulesSyncService(
    vpnService: ref.watch(vpnServiceProvider),
  );
  ref.onDispose(sync.stop);
  return sync;
});

/// Firestore 규칙 변경을 감지해 VPN 차단 목록을 실시간으로 업데이트
class RulesSyncService {
  RulesSyncService({required this.vpnService});

  final VpnService vpnService;
  StreamSubscription<DocumentSnapshot>? _rulesSub;
  StreamSubscription<DocumentSnapshot>? _bedtimeSub;

  DeviceRules? _lastRules;
  DeviceRules? get currentRules => _lastRules;

  /// 아이 기기에서 호출 — 부모의 Firestore 규칙을 실시간으로 구독
  void start(DeviceIdentityService identity) {
    final deviceId = identity.deviceId;
    final parentUid = identity.parentUid;
    if (deviceId == null || parentUid == null) return;

    final rulesDoc = FirebaseFirestore.instance
        .collection('users')
        .doc(parentUid)
        .collection('devices')
        .doc(deviceId)
        .collection('config')
        .doc('rules');

    _rulesSub?.cancel();
    _rulesSub = rulesDoc.snapshots().listen(
      (snap) async {
        final rules = snap.exists
            ? DeviceRules.fromFirestore(snap)
            : DeviceRules.empty();

        _lastRules = rules;
        debugPrint('[RulesSync] Rules updated — '
            '${rules.blockedDomains.length} domains blocked');

        final isRunning = await vpnService.isRunning();
        if (isRunning) {
          await vpnService.updateBlocklist(rules.blockedDomains);
          debugPrint('[RulesSync] VPN blocklist updated');
        }

        _checkBedtime(rules);
      },
      onError: (e) => debugPrint('[RulesSync] Error: $e'),
    );
  }

  void stop() {
    _rulesSub?.cancel();
    _bedtimeSub?.cancel();
    _rulesSub = null;
    _bedtimeSub = null;
  }

  /// 취침 모드: 현재 시각이 차단 범위 안에 있으면 VPN 강제 시작
  Future<void> _checkBedtime(DeviceRules rules) async {
    if (!rules.bedtime.enabled) return;

    final now = TimeOfDay.now();
    if (_isInBedtime(now, rules.bedtime)) {
      final isRunning = await vpnService.isRunning();
      if (!isRunning) {
        debugPrint('[RulesSync] Bedtime active — starting VPN');
        await vpnService.startVpn(rules.blockedDomains);
      }
    }
  }

  bool _isInBedtime(TimeOfDay now, BedtimeSchedule bedtime) {
    final start = _parseTime(bedtime.start);
    final end = _parseTime(bedtime.end);
    final nowMin = now.hour * 60 + now.minute;
    final startMin = start.hour * 60 + start.minute;
    final endMin = end.hour * 60 + end.minute;

    // 자정 넘기는 범위 처리 (e.g. 22:00 ~ 07:00)
    if (startMin > endMin) {
      return nowMin >= startMin || nowMin < endMin;
    }
    return nowMin >= startMin && nowMin < endMin;
  }

  TimeOfDay _parseTime(String t) {
    final parts = t.split(':');
    return TimeOfDay(
      hour: int.tryParse(parts[0]) ?? 0,
      minute: int.tryParse(parts.elementAtOrNull(1) ?? '0') ?? 0,
    );
  }
}

// flutter/material.dart 없이 TimeOfDay 사용하기 위한 간단 구현
class TimeOfDay {
  const TimeOfDay({required this.hour, required this.minute});
  final int hour;
  final int minute;

  static TimeOfDay now() {
    final dt = DateTime.now();
    return TimeOfDay(hour: dt.hour, minute: dt.minute);
  }
}
