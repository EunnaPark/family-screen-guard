import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/device_identity_service.dart';
import '../../core/services/firestore_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/rules_sync_service.dart';
import '../../core/services/vpn_service.dart';

class ChildHomeScreen extends ConsumerStatefulWidget {
  const ChildHomeScreen({super.key});

  @override
  ConsumerState<ChildHomeScreen> createState() => _ChildHomeScreenState();
}

class _ChildHomeScreenState extends ConsumerState<ChildHomeScreen> {
  bool _requestSent = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final identity = ref.read(deviceIdentityServiceProvider);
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
                .watch(
                  StreamProvider((r) => r
                      .watch(firestoreServiceProvider)
                      .notificationSettingsStream(identity.deviceId ?? '')),
                )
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
            onPressed: () => _confirmUnregister(context, identity),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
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

  Future<void> _confirmUnregister(BuildContext context, DeviceIdentityService identity) async {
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
    if (confirmed == true) {
      await identity.clearChildDevice();
    }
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
