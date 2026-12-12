import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_limits.dart';
import '../models/device_rules.dart';
import '../models/notification_settings.dart';
import 'device_guard_service.dart';
import 'device_identity_service.dart';
import 'notification_service.dart';
import 'vpn_service.dart';

final rulesSyncServiceProvider = Provider<RulesSyncService>((ref) {
  final sync = RulesSyncService(
    vpnService: ref.watch(vpnServiceProvider),
    notificationService: ref.watch(notificationServiceProvider),
    guard: ref.watch(deviceGuardServiceProvider),
  );
  ref.onDispose(sync.stop);
  return sync;
});

/// Firestore 규칙 변경을 감지해 VPN 차단 목록을 실시간으로 업데이트
class RulesSyncService {
  RulesSyncService({
    required this.vpnService,
    required this.notificationService,
    required this.guard,
  });

  final VpnService vpnService;
  final NotificationService notificationService;
  final DeviceGuardService guard;
  DocumentReference? _deviceRef;
  bool? _reportedProtection;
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

    _deviceRef = base;
    guard
        .setIdentity(parentUid: parentUid, deviceId: deviceId)
        .catchError((Object e) => debugPrint('[RulesSync] setIdentity failed: $e'));

    // 규칙 구독
    _rulesSub?.cancel();
    _rulesSub = base.collection('config').doc('rules').snapshots().listen(
      (snap) async {
        // The parent deleted this device (the rules doc is created with the device and
        // only the parent can delete it). Don't leave the phone locked to a dead account.
        if (!snap.exists && !snap.metadata.isFromCache) {
          await _releaseProtection();
        }
        final rules = snap.exists
            ? DeviceRules.fromFirestore(snap)
            : DeviceRules.empty();
        _lastRules = rules;
        debugPrint('[RulesSync] Rules updated — '
            '${rules.blockedDomains.length} domains blocked');
        await _apply(rules);
      },
      onError: (Object e) async {
        debugPrint('[RulesSync] Error: $e');
        // Same as above when the phone was offline during the delete: the device doc is
        // gone, so the child no longer has read access.
        if (e is FirebaseException && e.code == 'permission-denied') {
          await _releaseProtection();
        }
      },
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
    final limits = [
      for (final MapEntry(key: id, value: minutes) in rules.dailyLimits.entries)
        if (limitPresets[id] case final preset?)
          <String, Object>{
            'name': preset.name,
            'packages': preset.packages,
            'domains': preset.domains,
            'minutes': minutes,
          },
      for (final l in rules.appLimits)
        <String, Object>{
          'name': l.name,
          'packages': [l.package],
          'domains': const <String>[],
          'minutes': l.minutes,
        },
    ];
    // Time limits are enforced by the filter too, so it runs while any is set.
    final shouldRun =
        rules.filterEnabled || rules.bedtime.enabled || limits.isNotEmpty;
    final blocklist = rules.filterEnabled
        ? expandBlocklist(rules.blockedDomains)
        : const <String>[];

    try {
      final isRunning = await vpnService.isRunning();
      if (shouldRun && !isRunning) {
        // The consent dialog can only be shown while the app is on screen, and
        // re-asking every minute after a decline would nag the child endlessly.
        final inForeground =
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
        if (inForeground && !_startDeclined) {
          final started = await vpnService
              .startVpn(blocklist,
                  bedtimeStart: bedStart, bedtimeEnd: bedEnd, limits: limits)
              .timeout(const Duration(minutes: 2), onTimeout: () => false);
          if (!started) _startDeclined = true;
        }
      } else if (shouldRun && isRunning) {
        await vpnService.updateBlocklist(blocklist,
            bedtimeStart: bedStart, bedtimeEnd: bedEnd, limits: limits);
      } else if (!shouldRun && isRunning) {
        await vpnService.stopVpn();
      }
    } catch (e) {
      debugPrint('[RulesSync] VPN error: $e');
    }

    await _checkBedtime(rules);
    await _syncProtection(rules);
  }

  Future<void> _syncProtection(DeviceRules rules) async {
    try {
      final level = await guard.level();
      if (!rules.uninstallProtection) {
        if (level != ProtectionLevel.none) await guard.releaseProtection();
        await _reportProtection(false);
      } else if (level == ProtectionLevel.owner) {
        await _reportProtection(await guard.applyProtection());
      } else {
        await _reportProtection(level == ProtectionLevel.admin);
      }
    } catch (e) {
      debugPrint('[RulesSync] protection error: $e');
    }
  }

  Future<void> _releaseProtection() async {
    try {
      await guard.releaseProtection();
    } catch (e) {
      debugPrint('[RulesSync] release error: $e');
    }
  }

  /// Lets the parent dashboard show whether protection is really on. Written only on change.
  Future<void> _reportProtection(bool active) async {
    final ref = _deviceRef;
    if (ref == null || _reportedProtection == active) return;
    try {
      await ref.update({'protectionActive': active});
      _reportedProtection = active;
    } catch (e) {
      debugPrint('[RulesSync] protection report failed: $e');
    }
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
