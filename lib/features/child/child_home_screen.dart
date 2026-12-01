import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/device_identity_service.dart';
import '../../core/services/rules_sync_service.dart';
import '../../core/services/vpn_service.dart';

class ChildHomeScreen extends ConsumerStatefulWidget {
  const ChildHomeScreen({super.key});

  @override
  ConsumerState<ChildHomeScreen> createState() => _ChildHomeScreenState();
}

class _ChildHomeScreenState extends ConsumerState<ChildHomeScreen> {
  @override
  void initState() {
    super.initState();
    // 아이 기기: Firestore 규칙 실시간 구독 시작
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final identity = ref.read(deviceIdentityServiceProvider);
      ref.read(rulesSyncServiceProvider).start(identity);
    });
  }

  @override
  Widget build(BuildContext context) {
    final vpnRunning = ref.watch(vpnRunningProvider).valueOrNull ?? false;
    final identity = ref.read(deviceIdentityServiceProvider);
    final syncService = ref.watch(rulesSyncServiceProvider);
    final rules = syncService.currentRules;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Family Screen Guard'),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () => _showDeviceInfo(context, identity),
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
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        vpnRunning ? 'DNS 필터 활성' : 'DNS 필터 꺼짐',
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
                          '${rules.blockedDomains.length}개 도메인 차단됨',
                          style: TextStyle(
                            color: vpnRunning
                                ? scheme.onPrimaryContainer.withOpacity(0.8)
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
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
                title: const Text('취침 모드 설정됨'),
                subtitle: Text(
                    '${rules!.bedtime.start} ~ ${rules.bedtime.end}'),
              ),
            ),

          const SizedBox(height: 16),
          const Text(
            '이 기기는 부모의 설정에 따라 관리됩니다.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }

  void _showDeviceInfo(BuildContext context, DeviceIdentityService identity) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('기기 정보'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('기기 ID: ${identity.deviceId ?? '-'}'),
            const SizedBox(height: 4),
            Text('부모 UID: ${identity.parentUid ?? '-'}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
  }
}
