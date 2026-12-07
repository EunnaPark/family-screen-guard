import 'package:flutter/material.dart';

import '../../../core/models/device.dart';
import '../../../core/models/usage_stat.dart';

class DeviceCard extends StatelessWidget {
  const DeviceCard({
    super.key,
    required this.device,
    required this.usage,
    required this.onTap,
    required this.onShowCode,
    this.warning,
  });

  /// Tampering / missed check-ins, shown in red.
  final String? warning;
  final Device device;
  final DailyUsage? usage;
  final VoidCallback onTap;
  final VoidCallback onShowCode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalMin = usage?.totalMinutes ?? 0;
    final hours = totalMin ~/ 60;
    final mins = totalMin % 60;
    final usageText = totalMin == 0
        ? 'No usage today'
        : hours > 0
            ? '${hours}h ${mins}m'
            : '${mins}m';

    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  device.platform == 'ios'
                      ? Icons.tablet_mac_rounded
                      : Icons.phone_android_rounded,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Today: $usageText',
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (warning != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.warning_amber_rounded, size: 16, color: scheme.error),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              warning!,
                              style: TextStyle(fontSize: 12, color: scheme.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (usage != null && usage!.apps.isNotEmpty)
                _UsageBar(usage: usage!),
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(Icons.qr_code_rounded, color: scheme.onSurfaceVariant),
                tooltip: 'Pairing code',
                onPressed: onShowCode,
              ),
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _UsageBar extends StatelessWidget {
  const _UsageBar({required this.usage});
  final DailyUsage usage;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final top3 = usage.apps.take(3).toList();
    final total = usage.totalMinutes;
    if (total == 0) return const SizedBox.shrink();

    return SizedBox(
      width: 60,
      height: 36,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: top3.asMap().entries.map((e) {
          final ratio = e.value.minutes / total;
          final colors = [
            scheme.primary,
            scheme.secondary,
            scheme.tertiary,
          ];
          return Padding(
            padding: const EdgeInsets.only(left: 3),
            child: Container(
              width: 12,
              height: 36 * ratio.clamp(0.1, 1.0),
              decoration: BoxDecoration(
                color: colors[e.key % colors.length],
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
