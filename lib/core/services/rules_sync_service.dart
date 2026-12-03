import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device_rules.dart';
import '../models/notification_settings.dart';
import 'device_identity_service.dart';
import 'notification_service.dart';
import 'vpn_service.dart';

final rulesSyncServiceProvider = Provider<RulesSyncService>((ref) {
  final sync = RulesSyncService(
    vpnService: ref.watch(vpnServiceProvider),
    notificationService: ref.watch(notificationServiceProvider),
  );
  ref.onDispose(sync.stop);
  return sync;
});

/// Firestore 규칙 변경을 감지해 VPN 차단 목록을 실시간으로 업데이트
class RulesSyncService {
  RulesSyncService({
    required this.vpnService,
    required this.notificationService,
  });

  final VpnService vpnService;
  final NotificationService notificationService;
  StreamSubscription<DocumentSnapshot>? _rulesSub;
  StreamSubscription<DocumentSnapshot>? _notifSub;
  Timer? _clock;
  Future<void> _applyQueue = Future.value();
  bool _startDeclined = false;

  DeviceRules? _lastRules;
  DeviceRules? get currentRules => _lastRules;

  NotificationSettings _notifSettings = NotificationSettings.defaults();
  bool _wasBedtime = false;

  /// 아이 기기에서 호출 — 부모의 Firestore 규칙을 실시간으로 구독
  void start(DeviceIdentityService identity) {
    final deviceId = identity.deviceId;
    final parentUid = identity.parentUid;
    if (deviceId == null || parentUid == null) return;

    final base = FirebaseFirestore.instance
        .collection('users')
        .doc(parentUid)
        .collection('devices')
        .doc(deviceId);

    // 규칙 구독
    _rulesSub?.cancel();
    _rulesSub = base.collection('config').doc('rules').snapshots().listen(
      (snap) async {
        final rules = snap.exists
            ? DeviceRules.fromFirestore(snap)
            : DeviceRules.empty();
        _lastRules = rules;
        debugPrint('[RulesSync] Rules updated — '
            '${rules.blockedDomains.length} domains blocked');
        await _apply(rules);
      },
      onError: (e) => debugPrint('[RulesSync] Error: $e'),
    );

    // Bedtime starts/ends by the clock, not by a rules change.
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      final rules = _lastRules;
      if (rules != null) _apply(rules);
    });

    // 알림 설정 구독
    _notifSub?.cancel();
    _notifSub = base
        .collection('config')
        .doc('notificationSettings')
        .snapshots()
        .listen((snap) {
      _notifSettings = snap.exists
          ? NotificationSettings.fromFirestore(snap)
          : NotificationSettings.defaults();

      // 알림 설정 변경 시 Firestore 알림 큐 재구독
      notificationService.listenForAlerts(
        parentUid: parentUid,
        deviceId: deviceId,
        notificationsEnabled: _notifSettings.enabled,
      );
    });
  }

  /// Call when the child app comes back to the foreground: retries starting the
  /// filter if the VPN prompt was declined or couldn't be shown in the background.
  void onResumed() {
    _startDeclined = false;
    final rules = _lastRules;
    if (rules != null) _apply(rules);
  }

  // Serialised so the rules listener and the clock can't start the VPN twice at once.
  Future<void> _apply(DeviceRules rules) {
    _applyQueue = _applyQueue
        .then((_) => _applyNow(rules))
        .catchError((Object e) => debugPrint('[RulesSync] apply error: $e'));
    return _applyQueue;
  }

  Future<void> _applyNow(DeviceRules rules) async {
    // The filter enforces the bedtime window itself (blocking every lookup inside it),
    // so it keeps running whenever bedtime is configured.
    final bedStart = rules.bedtime.enabled ? _toMinutes(rules.bedtime.start) : -1;
    final bedEnd = rules.bedtime.enabled ? _toMinutes(rules.bedtime.end) : -1;
    final shouldRun = rules.filterEnabled || rules.bedtime.enabled;
    final blocklist =
        rules.filterEnabled ? rules.blockedDomains : const <String>[];

    try {
      final isRunning = await vpnService.isRunning();
      if (shouldRun && !isRunning) {
        // The consent dialog can only be shown while the app is on screen, and
        // re-asking every minute after a decline would nag the child endlessly.
        final inForeground =
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
        if (inForeground && !_startDeclined) {
          final started = await vpnService
              .startVpn(blocklist, bedtimeStart: bedStart, bedtimeEnd: bedEnd)
              .timeout(const Duration(minutes: 2), onTimeout: () => false);
          if (!started) _startDeclined = true;
        }
      } else if (shouldRun && isRunning) {
        await vpnService.updateBlocklist(blocklist,
            bedtimeStart: bedStart, bedtimeEnd: bedEnd);
      } else if (!shouldRun && isRunning) {
        await vpnService.stopVpn();
      }
    } catch (e) {
      debugPrint('[RulesSync] VPN error: $e');
    }

    await _checkBedtime(rules);
  }

  void stop() {
    _clock?.cancel();
    _clock = null;
    _rulesSub?.cancel();
    _notifSub?.cancel();
    notificationService.stopListening();
    _rulesSub = null;
    _notifSub = null;
  }

  /// 취침 모드: 범위 진입 시 VPN 강제 시작 + 알림
  Future<void> _checkBedtime(DeviceRules rules) async {
    if (!rules.bedtime.enabled) {
      _wasBedtime = false;
      return;
    }

    final now = TimeOfDay.now();
    final inBedtime = _isInBedtime(now, rules.bedtime);

    if (inBedtime &&
        !_wasBedtime &&
        _notifSettings.enabled &&
        _notifSettings.bedtimeAlert) {
      await notificationService.showNotification(
        title: 'Bedtime started',
        body:
            'Internet is off from ${rules.bedtime.start} to ${rules.bedtime.end}.',
        id: 1001,
      );
    }

    _wasBedtime = inBedtime;
  }

  bool _isInBedtime(TimeOfDay now, BedtimeSchedule bedtime) {
    final start = _parseTime(bedtime.start);
    final end = _parseTime(bedtime.end);
    final nowMin = now.hour * 60 + now.minute;
    final startMin = start.hour * 60 + start.minute;
    final endMin = end.hour * 60 + end.minute;

    if (startMin > endMin) {
      return nowMin >= startMin || nowMin < endMin;
    }
    return nowMin >= startMin && nowMin < endMin;
  }

  int _toMinutes(String t) {
    final time = _parseTime(t);
    return time.hour * 60 + time.minute;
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
