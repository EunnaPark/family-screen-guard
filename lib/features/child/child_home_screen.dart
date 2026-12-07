import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/notification_settings.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/child_session.dart';
import '../../core/services/device_guard_service.dart';
import '../../core/services/device_identity_service.dart';
import '../../core/services/firestore_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/rules_sync_service.dart';
import '../../core/services/usage_service.dart';
import '../../core/services/vpn_service.dart';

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
  bool _usageAllowed = true;
  bool _protected = false;
  Timer? _usageTimer;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _usageTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Re-check after returning from the usage access settings screen.
    _reportUsage();
    _refreshProtected();
    ref.read(rulesSyncServiceProvider).onResumed();
  }

  Future<void> _refreshProtected() async {
    final level = await ref
        .read(deviceGuardServiceProvider)
        .level()
        .catchError((_) => ProtectionLevel.none);
    final protected = level != ProtectionLevel.none;
    if (mounted && protected != _protected) setState(() => _protected = protected);
  }

  Future<void> _reportUsage() async {
    final identity = ref.read(deviceIdentityServiceProvider);
    final usage = ref.read(usageServiceProvider);
    final allowed = await usage.hasPermission();
    if (mounted && allowed != _usageAllowed) setState(() => _usageAllowed = allowed);
    if (!allowed || identity.parentUid == null || identity.deviceId == null) return;
    try {
      await usage.report(parentUid: identity.parentUid!, deviceId: identity.deviceId!);
    } catch (e) {
      debugPrint('[Usage] report failed: $e');
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _usageTimer = Timer.periodic(const Duration(minutes: 5), (_) => _reportUsage());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final identity = ref.read(deviceIdentityServiceProvider);
      // Phones paired before anonymous sign-in existed claim their device on first run.
      if (FirebaseAuth.instance.currentUser == null &&
          identity.parentUid != null &&
          identity.deviceId != null) {
        try {
          await claimChildDevice(
              parentUid: identity.parentUid!, deviceId: identity.deviceId!);
        } catch (e) {
          debugPrint('[Child] claim failed: $e');
        }
      }
      if (!mounted) return;
      _reportUsage();
      _refreshProtected();
      // 규칙 실시간 구독 시작
      ref.read(rulesSyncServiceProvider).start(identity);
      // FCM 권한 요청 + 토큰 저장
      final notif = ref.read(notificationServiceProvider);
      final granted = await notif.requestPermission();
      if (granted && identity.deviceId != null && identity.parentUid != null) {
        await notif.saveFcmToken(
          parentUid: identity.parentUid!,
          deviceId: identity.deviceId!,
        );
      }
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
          if (!_usageAllowed) ...[
            Card(
              color: scheme.errorContainer,
              child: ListTile(
                leading: Icon(Icons.bar_chart_rounded, color: scheme.onErrorContainer),
                title: const Text('Allow usage access'),
                subtitle: const Text(
                    'Tap, find Family Screen Guard, and turn on "Permit usage access" so your parent can see screen time.'),
                onTap: () => ref.read(usageServiceProvider).openSettings(),
              ),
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

          if (!_protected && rules?.uninstallProtection != false) ...[
            Card(
              color: scheme.errorContainer,
              child: ListTile(
                leading: Icon(Icons.lock_open_rounded, color: scheme.onErrorContainer),
                title: const Text('Turn on protection'),
                subtitle: const Text(
                    'For your parent: tap, then "Activate" so the app can\'t be removed.'),
                onTap: () => ref.read(deviceGuardServiceProvider).requestAdmin(),
              ),
            ),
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
    await _refreshProtected();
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
