import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/firestore_service.dart';

class DeviceScreen extends ConsumerWidget {
  const DeviceScreen({super.key, required this.deviceId});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devicesAsync = ref.watch(devicesProvider);

    final device = devicesAsync.valueOrNull
        ?.where((d) => d.id == deviceId)
        .firstOrNull;

    if (device == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(device.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionTile(
            icon: Icons.block_rounded,
            title: '차단 목록',
            subtitle: '사이트 및 앱 차단 관리',
            onTap: () {},
          ),
          const SizedBox(height: 10),
          _SectionTile(
            icon: Icons.timer_rounded,
            title: '사용 시간 제한',
            subtitle: '앱별 하루 최대 시간 설정',
            onTap: () {},
          ),
          const SizedBox(height: 10),
          _SectionTile(
            icon: Icons.bedtime_rounded,
            title: '취침 모드',
            subtitle: '지정 시간대 전체 차단',
            onTap: () {},
          ),
          const SizedBox(height: 10),
          _SectionTile(
            icon: Icons.bar_chart_rounded,
            title: '사용 기록',
            subtitle: '오늘 앱별 사용 시간',
            onTap: () {},
          ),
        ],
      ),
    );
  }
}

class _SectionTile extends StatelessWidget {
  const _SectionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: scheme.onPrimaryContainer, size: 20),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
