import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_build.dart';
import '../../core/models/app_limits.dart';
import '../../core/models/notification_settings.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/device_guard_service.dart';
import '../../core/services/device_identity_service.dart';
import '../../core/services/firestore_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/phone_setup_service.dart';
import '../../core/services/rules_sync_service.dart';
import '../../core/services/usage_service.dart';
import '../../core/services/vpn_service.dart';
import 'setup_checklist.dart';

// The child isn't the parent account, so it reads the parent's settings doc by path.
// Watches auth so it re-subscribes once the anonymous sign-in completes.
final _childNotificationSettingsProvider =
    StreamProvider.autoDispose.family<NotificationSettings, String>((ref, path) {
  ref.watch(authStateProvider);
  return FirebaseFirestore.instance.doc(path).snapshots().map((s) =>
      s.exists ? NotificationSettings.fromFirestore(s) : NotificationSettings.defaults());
});

class ChildHomeScreen extends ConsumerStatefulWidget {
  const ChildHomeScreen({super.key});

  @override
  ConsumerState<ChildHomeScreen> createState() => _ChildHomeScreenState();
}

class _ChildHomeScreenState extends ConsumerState<ChildHomeScreen>
    with WidgetsBindingObserver {
  bool _requestSent = false;
  bool _protected = false;
  // Null until the first check, so the checklist doesn't flash on start.
  Set<SetupStep>? _setupDone;
  bool _setupBusy = false;
  Timer? _usageTimer;
  Timer? _timeTimer;
  // Today's time per rule and in total; null until first read.
  List<LimitStatus>? _limits;
  int? _todayMinutes;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _usageTimer?.cancel();
    _timeTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Re-check after returning from a settings screen.
    _reportUsage();
    _refreshTime();
    _refreshSetup();
    ref.read(rulesSyncServiceProvider).onResumed();
  }

  /// Re-checks every setup permission (cheap; runs on start and on every resume).
  Future<void> _refreshSetup() async {
    final setup = ref.read(phoneSetupServiceProvider);
    Future<bool> safe(Future<bool> f) => f.catchError((_) => false);
    final results = await Future.wait([
      safe(setup.hasVpnPermission()),
      safe(ref.read(usageServiceProvider).hasPermission()),
      safe(setup.notificationsEnabled()),
      ref
          .read(deviceGuardServiceProvider)
          .level()
          .then((l) => l != ProtectionLevel.none)
          .catchError((_) => false),
      safe(setup.canShowBlockScreen()),
      safe(setup.isAlwaysOnVpn()),
    ]);
    if (!mounted) return;
    setState(() {
      _protected = results[3];
      _setupDone = {
        for (final (i, step) in SetupStep.values.indexed)
          if (results[i]) step,
      };
    });
  }

  Future<void> _runSetupStep(SetupStep step) async {
    setState(() => _setupBusy = true);
    try {
      switch (step) {
        case SetupStep.filter:
          await ref.read(phoneSetupServiceProvider).requestVpnPermission();
          // Start the filter now if the parent already turned something on.
          ref.read(rulesSyncServiceProvider).onResumed();
        case SetupStep.usage:
          await ref.read(usageServiceProvider).openSettings();
        case SetupStep.notifications:
          await _setupNotifications(ask: true);
        case SetupStep.protection:
          await ref.read(deviceGuardServiceProvider).requestAdmin();
        case SetupStep.blockScreen:
          await ref.read(phoneSetupServiceProvider).openBlockScreenSettings();
        case SetupStep.alwaysOn:
          await ref.read(phoneSetupServiceProvider).openVpnSettings();
      }
    } catch (e) {
      debugPrint('[Setup] $step failed: $e');
    } finally {
      if (mounted) setState(() => _setupBusy = false);
    }
    // Dialog-based steps finish without leaving the app, so no resume event follows.
    await _refreshSetup();
  }

  /// Saves the FCM token. Only shows the permission dialog when [ask] is true
  /// (from the checklist), so the app doesn't pop dialogs on its own at start.
  Future<void> _setupNotifications({required bool ask}) async {
    final identity = ref.read(deviceIdentityServiceProvider);
    if (!ask && !await ref.read(phoneSetupServiceProvider).notificationsEnabled()) return;
    final notif = ref.read(notificationServiceProvider);
    final granted = await notif.requestPermission();
    if (granted && identity.deviceId != null && identity.parentUid != null) {
      await notif.saveFcmToken(parentUid: identity.parentUid!, deviceId: identity.deviceId!);
    }
  }

  /// Re-reads "time left" for the card; cheap, runs every minute while the app is open.
  Future<void> _refreshTime() async {
    final usage = ref.read(usageServiceProvider);
    try {
      final limits = await usage.limitStatus();
      final total = await usage.todayTotalMinutes();
      if (!mounted) return;
      setState(() {
        _limits = limits;
        _todayMinutes = total;
      });
    } catch (e) {
      debugPrint('[Usage] time left failed: $e');
    }
  }

  Future<void> _reportUsage() async {
    final identity = ref.read(deviceIdentityServiceProvider);
    final usage = ref.read(usageServiceProvider);
    final allowed = await usage.hasPermission();
    if (!allowed || identity.parentUid == null || identity.deviceId == null) return;
    try {
      await usage.report(parentUid: identity.parentUid!, deviceId: identity.deviceId!);
      await usage.reportInstalledApps(
          parentUid: identity.parentUid!, deviceId: identity.deviceId!);
    } catch (e) {
      debugPrint('[Usage] report failed: $e');
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _usageTimer = Timer.periodic(const Duration(minutes: 5), (_) => _reportUsage());
    _timeTimer = Timer.periodic(const Duration(minutes: 1), (_) => _refreshTime());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final identity = ref.read(deviceIdentityServiceProvider);
      if (!mounted) return;
      _reportUsage();
      _refreshTime();
      _refreshSetup();
      // 규칙 실시간 구독 시작
      ref.read(rulesSyncServiceProvider).start(identity);
      await _setupNotifications(ask: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final vpnRunning = ref.watch(vpnRunningProvider).valueOrNull ?? false;
    final identity = ref.read(deviceIdentityServiceProvider);
    final syncService = ref.watch(rulesSyncServiceProvider);
    final rules = syncService.currentRules;
    final scheme = Theme.of(context).colorScheme;
    final extensionAllowed = rules == null ||
        ref
                .watch(_childNotificationSettingsProvider(
                    'users/${identity.parentUid}/devices/${identity.deviceId}/config/notificationSettings'))
                .valueOrNull
                ?.extensionRequest !=
            false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Family Screen Guard'),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () => _showDeviceInfo(context, identity),
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Unregister Device',
            onPressed: () => _confirmUnregister(identity),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_setupDone case final done?) ...[
            SetupChecklist(
              steps: [
                SetupStep.filter,
                SetupStep.alwaysOn,
                SetupStep.usage,
                SetupStep.notifications,
                SetupStep.blockScreen,
                if (rules?.uninstallProtection != false) SetupStep.protection,
              ],
              done: done,
              busy: _setupBusy,
              onRun: _runSetupStep,
            ),
            const SizedBox(height: 16),
          ],
          // VPN 상태 카드
          Card(
            color: vpnRunning
                ? scheme.primaryContainer
                : scheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Icon(
                    vpnRunning
                        ? Icons.shield_rounded
                        : Icons.shield_outlined,
                    size: 48,
                    color: vpnRunning
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          vpnRunning ? 'DNS Filter Active' : 'DNS Filter Off',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: vpnRunning
                                ? scheme.onPrimaryContainer
                                : scheme.onSurface,
                          ),
                        ),
                        if (rules != null)
                          Text(
                            '${rules.blockedDomains.length} domain(s) blocked',
                            style: TextStyle(
                              color: vpnRunning
                                  ? scheme.onPrimaryContainer.withAlpha(200)
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (_limits != null && (_limits!.isNotEmpty || _todayMinutes != null)) ...[
            _TodayTimeCard(limits: _limits!, totalMinutes: _todayMinutes),
            const SizedBox(height: 16),
          ],

          if (_protected) ...[
            Card(
              child: ListTile(
                leading: Icon(Icons.lock_rounded, color: scheme.primary),
                title: const Text('Protected by your parent'),
                subtitle: const Text("This app can't be removed or switched off on this phone."),
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 취침 모드 상태
          if (rules?.bedtime.enabled == true)
            Card(
              child: ListTile(
                leading: const Icon(Icons.bedtime_rounded),
                title: const Text('Bedtime Mode Active'),
                subtitle: Text(
                    '${rules!.bedtime.start} ~ ${rules.bedtime.end}'),
              ),
            ),

          const SizedBox(height: 20),

          // 시간 연장 요청 버튼
          if (extensionAllowed)
            _requestSent
                ? Card(
                    child: ListTile(
                      leading:
                          Icon(Icons.check_circle, color: scheme.primary),
                      title: const Text('Request Sent'),
                      subtitle:
                          const Text("We'll let you know when the parent responds"),
                    ),
                  )
                : OutlinedButton.icon(
                    onPressed: () => _sendExtensionRequest(identity),
                    icon: const Icon(Icons.timer_outlined),
                    label: const Text('Request More Time'),
                  ),

          const SizedBox(height: 16),
          Text(
            'This device is managed by your parent\'s settings.',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Future<void> _sendExtensionRequest(DeviceIdentityService identity) async {
    if (identity.parentUid == null || identity.deviceId == null) return;
    try {
      await ref.read(firestoreServiceProvider).sendExtensionRequest(
            parentUid: identity.parentUid!,
            deviceId: identity.deviceId!,
            deviceName: "Child's Device",
          );
      if (mounted) setState(() => _requestSent = true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Request failed: $e')),
        );
      }
    }
  }

  Future<void> _confirmUnregister(DeviceIdentityService identity) async {
    await _refreshSetup();
    if (!mounted) return;
    if (_protected) {
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Protected device'),
          content: const Text(
              'Ask your parent to turn off Uninstall Protection in their dashboard first.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
          ],
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Unregister Device?'),
        content: const Text('This device will no longer be managed. You can re-register anytime.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Unregister')),
        ],
      ),
    );
    if (confirmed != true) return;
    _usageTimer?.cancel();
    ref.read(rulesSyncServiceProvider).stop();
    try {
      await ref.read(vpnServiceProvider).stopVpn();
    } catch (e) {
      debugPrint('[Child] stopVpn failed: $e');
    }
    await identity.clearChildDevice();
    await FirebaseAuth.instance.signOut();
    if (mounted) context.go('/login');
  }

  void _showDeviceInfo(BuildContext context, DeviceIdentityService identity) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Device Info'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Device ID: ${identity.deviceId ?? '-'}'),
            const SizedBox(height: 4),
            Text('Parent UID: ${identity.parentUid ?? '-'}'),
            const SizedBox(height: 4),
            Text(appBuildLabel),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

/// "Today's time": screen time so far and, for each limited app, how much is left.
class _TodayTimeCard extends StatelessWidget {
  const _TodayTimeCard({required this.limits, required this.totalMinutes});

  final List<LimitStatus> limits;
  final int? totalMinutes;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Today's time",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            if (totalMinutes != null)
              Text('${formatMinutes(totalMinutes!)} on the phone today',
                  style: TextStyle(color: scheme.onSurfaceVariant)),
            for (final l in limits) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  Text(
                    l.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      // Red when it's over or nearly over (5 minutes or less).
                      color: l.blocked || l.timeUp || (l.left ?? 99) <= 5
                          ? scheme.error
                          : scheme.primary,
                    ),
                  ),
                ],
              ),
              if (!l.blocked && l.used != null) ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: (l.used! / l.minutes).clamp(0.0, 1.0),
                  color: l.timeUp || (l.left ?? 99) <= 5 ? scheme.error : null,
                  borderRadius: BorderRadius.circular(4),
                  minHeight: 8,
                ),
                const SizedBox(height: 2),
                Text('${formatMinutes(l.used!)} of ${formatMinutes(l.minutes)} used',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ],
            if (limits.any((l) => !l.blocked && l.used == null)) ...[
              const SizedBox(height: 10),
              Text('Allow screen time tracking (setup above) to see time left.',
                  style: TextStyle(fontSize: 12, color: scheme.error)),
            ],
          ],
        ),
      ),
    );
  }
}
