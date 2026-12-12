import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/app_limits.dart';
import '../../core/models/device.dart';
import '../../core/models/device_rules.dart';
import '../../core/models/notification_settings.dart';
import '../../core/models/usage_stat.dart';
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
      return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    }

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(device.name),
          actions: [
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: 'Delete Device',
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('Delete Device?'),
                    content: Text(device.protectionActive
                        ? 'Remove "${device.name}" from your account? Uninstall protection on '
                            'the phone is lifted the next time it goes online.'
                        : 'Remove "${device.name}" from your account?'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await ref.read(firestoreServiceProvider).deleteDevice(deviceId);
                  if (context.mounted) Navigator.of(context).pop();
                }
              },
            ),
          ],
          bottom: const TabBar(tabs: [
            Tab(text: 'Block'),
            Tab(text: 'Bedtime'),
            Tab(text: 'Usage'),
            Tab(text: 'Notifications'),
          ]),
        ),
        body: TabBarView(children: [
          _BlocklistTab(deviceId: deviceId),
          _BedtimeTab(deviceId: deviceId),
          _UsageTab(deviceId: deviceId),
          _NotificationTab(deviceId: deviceId),
        ]),
      ),
    );
  }
}

// ── 차단 목록 탭 ─────────────────────────────────────────────

class _BlocklistTab extends ConsumerWidget {
  const _BlocklistTab({required this.deviceId});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rulesAsync = ref.watch(
      rulesProvider(deviceId),
    );

    return rulesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (rules) => Column(
        children: [
          _WarningBanner(deviceId: deviceId, rules: rules),
          _VpnToggle(deviceId: deviceId, rules: rules),
          const Divider(height: 1),
          _ProtectionToggle(deviceId: deviceId, rules: rules),
          const Divider(height: 1),
          Expanded(
            child: rules.blockedDomains.isEmpty
                ? _EmptyBlocklist(onAdd: () => _showAddDialog(context, ref))
                : ListView.builder(
                    itemCount: rules.blockedDomains.length + 1,
                    itemBuilder: (ctx, i) {
                      if (i == 0) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Blocked Domains (${rules.blockedDomains.length})',
                                  style: const TextStyle(fontWeight: FontWeight.bold)),
                              TextButton.icon(
                                onPressed: () => _showAddDialog(context, ref),
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Add'),
                              ),
                            ],
                          ),
                        );
                      }
                      final domain = rules.blockedDomains[i - 1];
                      final app = presetBlockedBy(domain);
                      return ListTile(
                        leading: const Icon(Icons.block_rounded, color: Colors.red),
                        title: Text(domain),
                        subtitle: app == null
                            ? null
                            : Text('Also blocks the ${app.name} app'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => ref
                              .read(firestoreServiceProvider)
                              .removeBlockedDomain(deviceId, domain),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  void _showAddDialog(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (_) => _AddDomainDialog(
        onAdd: (domain) => ref
            .read(firestoreServiceProvider)
            .addBlockedDomain(deviceId, domain),
      ),
    );
  }
}

class _VpnToggle extends ConsumerWidget {
  const _VpnToggle({
    required this.deviceId,
    required this.rules,
  });

  final String deviceId;
  final DeviceRules rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final vpnRunning = rules.filterEnabled;

    return Container(
      color: vpnRunning
          ? scheme.primaryContainer.withOpacity(0.4)
          : scheme.surfaceContainerHighest.withOpacity(0.3),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(
            vpnRunning ? Icons.shield_rounded : Icons.shield_outlined,
            color: vpnRunning ? scheme.primary : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  vpnRunning ? 'DNS Filter Active' : 'DNS Filter Off',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: vpnRunning ? scheme.primary : scheme.onSurface,
                  ),
                ),
                Text(
                  vpnRunning
                      ? 'Blocking ${rules.blockedDomains.length} domain(s) on the child\'s phone'
                      : 'Filtering is disabled',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Switch(
            value: vpnRunning,
            onChanged: (on) async {
              try {
                await ref
                    .read(firestoreServiceProvider)
                    .setFilterEnabled(deviceId, on);
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Failed: $e')),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }
}

class _WarningBanner extends ConsumerWidget {
  const _WarningBanner({required this.deviceId, required this.rules});

  final String deviceId;
  final DeviceRules rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final device = ref
        .watch(devicesProvider)
        .valueOrNull
        ?.where((d) => d.id == deviceId)
        .firstOrNull;
    if (device == null) return const SizedBox.shrink();
    final warning = deviceWarning(
      device,
      filterExpected: rules.filterRuns,
      protectionWanted: rules.uninstallProtection,
    );
    if (warning == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: scheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(warning, style: TextStyle(color: scheme.onErrorContainer)),
          ),
        ],
      ),
    );
  }
}

class _ProtectionToggle extends ConsumerWidget {
  const _ProtectionToggle({required this.deviceId, required this.rules});

  final String deviceId;
  final DeviceRules rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final device = ref
        .watch(devicesProvider)
        .valueOrNull
        ?.where((d) => d.id == deviceId)
        .firstOrNull;
    final active = device?.protectionActive ?? false;
    final String status;
    if (active) {
      status = "On — the app can't be uninstalled, and switching protection off alerts you here";
    } else if (rules.uninstallProtection) {
      status = 'Not on yet — on the child\'s phone, open the app and tap "Turn on protection"';
    } else {
      status = 'Off — the app can be uninstalled';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(
            active ? Icons.lock_rounded : Icons.lock_open_rounded,
            color: active ? scheme.primary : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Uninstall Protection',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                Text(status,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Switch(
            value: rules.uninstallProtection,
            onChanged: (on) async {
              if (!on && active) {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('Turn off uninstall protection?'),
                    content: const Text(
                        'The app on the child\'s phone can then be uninstalled. To turn it '
                        'back on, tap "Turn on protection" on the phone again (or repeat the '
                        'computer setup if you used it).'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Cancel')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Turn off')),
                    ],
                  ),
                );
                if (confirmed != true) return;
              }
              try {
                await ref
                    .read(firestoreServiceProvider)
                    .setUninstallProtection(deviceId, on);
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Failed: $e')),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }
}

class _EmptyBlocklist extends StatelessWidget {
  const _EmptyBlocklist({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.block_rounded, size: 56,
              color: Theme.of(context).colorScheme.outlineVariant),
          const SizedBox(height: 12),
          const Text('No domains blocked',
              style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('Add domains to block',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Add Domain'),
          ),
        ],
      ),
    );
  }
}

class _AddDomainDialog extends StatefulWidget {
  const _AddDomainDialog({required this.onAdd});
  final Future<void> Function(String) onAdd;

  @override
  State<_AddDomainDialog> createState() => _AddDomainDialogState();
}

class _AddDomainDialogState extends State<_AddDomainDialog> {
  final _ctrl = TextEditingController();
  bool _loading = false;

  static const _presets = [
    'tiktok.com', 'instagram.com', 'youtube.com',
    'twitter.com', 'facebook.com', 'snapchat.com',
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _add(String domain) async {
    final d = domain.trim().toLowerCase().replaceAll('www.', '');
    if (d.isEmpty) return;
    setState(() => _loading = true);
    await widget.onAdd(d);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Block a Domain'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Domain',
              hintText: 'tiktok.com',
              border: OutlineInputBorder(),
            ),
            onSubmitted: _add,
          ),
          const SizedBox(height: 12),
          const Text('Quick add:', style: TextStyle(fontSize: 12)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _presets.map((p) => ActionChip(
              label: Text(p, style: const TextStyle(fontSize: 12)),
              onPressed: () => _add(p),
            )).toList(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _loading ? null : () => _add(_ctrl.text),
          child: const Text('Add'),
        ),
      ],
    );
  }
}

// ── 취침 모드 탭 ─────────────────────────────────────────────

class _BedtimeTab extends ConsumerWidget {
  const _BedtimeTab({required this.deviceId});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rulesAsync = ref.watch(
      rulesProvider(deviceId),
    );

    return rulesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (rules) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: const Text('Bedtime Mode',
                style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              rules.bedtime.enabled
                  ? '${rules.bedtime.start} – ${rules.bedtime.end} blocked'
                  : 'Disabled',
            ),
            value: rules.bedtime.enabled,
            onChanged: (v) {
              final updated = rules.toMap();
              updated['bedtime'] = rules.bedtime.copyWith(enabled: v).toMap();
              ref.read(firestoreServiceProvider).updateRules(
                    deviceId,
                    DeviceRules.fromMap(updated),
                  );
            },
          ),
          const Divider(),
          _TimeTile(
            label: 'Start time',
            time: rules.bedtime.start,
            onChanged: (t) {
              final updated = rules.toMap();
              updated['bedtime'] = rules.bedtime.copyWith(start: t).toMap();
              ref.read(firestoreServiceProvider).updateRules(
                    deviceId,
                    DeviceRules.fromMap(updated),
                  );
            },
          ),
          _TimeTile(
            label: 'End time',
            time: rules.bedtime.end,
            onChanged: (t) {
              final updated = rules.toMap();
              updated['bedtime'] = rules.bedtime.copyWith(end: t).toMap();
              ref.read(firestoreServiceProvider).updateRules(
                    deviceId,
                    DeviceRules.fromMap(updated),
                  );
            },
          ),
        ],
      ),
    );
  }
}

class _TimeTile extends StatelessWidget {
  const _TimeTile({required this.label, required this.time, required this.onChanged});
  final String label;
  final String time;
  final void Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    final parts = time.split(':');
    final tod = TimeOfDay(
      hour: int.tryParse(parts[0]) ?? 0,
      minute: int.tryParse(parts.elementAtOrNull(1) ?? '0') ?? 0,
    );

    return ListTile(
      title: Text(label),
      trailing: Text(time,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      onTap: () async {
        final picked = await showTimePicker(context: context, initialTime: tod);
        if (picked != null) {
          onChanged(
            '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}',
          );
        }
      },
    );
  }
}

// ── 사용량 탭 ─────────────────────────────────────────────────

class _UsageTab extends ConsumerWidget {
  const _UsageTab({required this.deviceId});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final usage = ref.watch(todayUsageProvider(deviceId)).valueOrNull;
    final rules = ref.watch(rulesProvider(deviceId)).valueOrNull;
    final apps = usage?.apps ?? const <AppUsage>[];
    final total = usage?.totalMinutes ?? 0;
    final appLimits = rules?.appLimits ?? const <AppLimit>[];
    final fs = ref.read(firestoreServiceProvider);

    Future<void> save(Future<void> Function() write) async {
      try {
        await write();
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
        }
      }
    }

    Future<void> setAppLimit(String package, String name, int? minutes) =>
        save(() => fs.setAppLimit(deviceId, appLimits,
            package: package, name: name, minutes: minutes));

    int usedBy(Iterable<String> packages) => apps
        .where((a) => packages.contains(a.package))
        .fold(0, (sum, a) => sum + a.minutes);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Daily Limits', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(
          'When the time is used up, the app loses internet until midnight. '
          'Add any app with the ⏱ button in the list below.',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        for (final MapEntry(key: id, value: preset) in limitPresets.entries)
          _LimitTile(
            name: preset.name,
            limit: rules?.dailyLimits[id],
            usedMinutes: usedBy(preset.packages),
            blockedAllDay: rules != null &&
                presetBlockedAllDay(preset,
                    filterEnabled: rules.filterEnabled,
                    blockedDomains: rules.blockedDomains),
            onChanged: (m) => save(() => fs.setDailyLimit(deviceId, id, m)),
          ),
        for (final l in appLimits)
          _LimitTile(
            name: l.name,
            limit: l.minutes,
            usedMinutes: usedBy([l.package]),
            onChanged: (m) => setAppLimit(l.package, l.name, m),
          ),
        const Divider(height: 32),
        if (apps.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text('No usage data today')),
          )
        else ...[
          const Text('Total screen time today', style: TextStyle(fontWeight: FontWeight.bold)),
          Text(
            formatMinutes(total),
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          for (final app in apps)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(app.appName,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w500)),
                            ),
                            Text('${app.minutes}m',
                                style: const TextStyle(fontWeight: FontWeight.w600)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: total > 0 ? app.minutes / total : 0,
                          borderRadius: BorderRadius.circular(4),
                          minHeight: 6,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.timer_outlined),
                    tooltip: 'Set daily limit',
                    onPressed: () async {
                      // Known apps (YouTube, ...) use their preset, so they never
                      // show up twice under Daily Limits.
                      final presetId = presetIdForPackage(app.package);
                      final current = presetId != null
                          ? rules?.dailyLimits[presetId]
                          : appLimits
                              .where((l) => l.package == app.package)
                              .firstOrNull
                              ?.minutes;
                      final choice = await _pickLimit(context, app.appName, current);
                      if (choice == null) return;
                      if (presetId != null) {
                        await save(() => fs.setDailyLimit(deviceId, presetId, choice.minutes));
                      } else {
                        await setAppLimit(app.package, app.appName, choice.minutes);
                      }
                    },
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// Wraps the picked value so "No limit" (null minutes) differs from a dismissed dialog.
typedef _LimitChoice = ({int? minutes});

Future<_LimitChoice?> _pickLimit(BuildContext context, String appName, int? current) {
  return showDialog<_LimitChoice>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text('Daily limit for $appName'),
      children: [
        for (final m in [null, ...limitChoices])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, (minutes: m)),
            child: Row(
              children: [
                Icon(
                  m == current ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Text(m == null ? 'No limit' : '${formatMinutes(m)} / day'),
              ],
            ),
          ),
      ],
    ),
  );
}

class _LimitTile extends StatelessWidget {
  const _LimitTile({
    required this.name,
    required this.limit,
    required this.usedMinutes,
    required this.onChanged,
    this.blockedAllDay = false,
  });

  final String name;
  final int? limit;
  final int usedMinutes;
  final ValueChanged<int?> onChanged;
  /// Blocked outright on the Block tab, so a time limit doesn't apply.
  final bool blockedAllDay;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final limit = this.limit;
    final reached = limit != null && usedMinutes >= limit;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                if (blockedAllDay)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                    child: Text('Blocked', style: TextStyle(color: scheme.error)),
                  )
                else
                  DropdownButton<int?>(
                    value: limit,
                    underline: const SizedBox.shrink(),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('No limit')),
                      for (final m in {...limitChoices, if (limit != null) limit}.toList()..sort())
                        DropdownMenuItem<int?>(value: m, child: Text('${formatMinutes(m)} / day')),
                    ],
                    onChanged: onChanged,
                  ),
              ],
            ),
            if (blockedAllDay)
              Text(
                'Blocked all day on the Block tab — remove it there to use a time limit instead.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              )
            else if (limit != null) ...[
              LinearProgressIndicator(
                value: (usedMinutes / limit).clamp(0.0, 1.0),
                color: reached ? scheme.error : null,
                borderRadius: BorderRadius.circular(4),
                minHeight: 6,
              ),
              const SizedBox(height: 4),
              Text(
                reached
                    ? 'Time is up — offline until midnight (${formatMinutes(usedMinutes)} used)'
                    : '${formatMinutes(usedMinutes)} of ${formatMinutes(limit)} used today',
                style: TextStyle(
                  fontSize: 12,
                  color: reached ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ] else
              Text(
                usedMinutes > 0 ? '${formatMinutes(usedMinutes)} today' : 'Not used today',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

// ── 알림 설정 탭 ──────────────────────────────────────────────

class _NotificationTab extends ConsumerWidget {
  const _NotificationTab({required this.deviceId});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(notificationSettingsProvider(deviceId));

    return settingsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (settings) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 마스터 on/off
          _NotifToggleCard(
            icon: settings.enabled
                ? Icons.notifications_active_rounded
                : Icons.notifications_off_rounded,
            title: 'Notifications',
            subtitle: settings.enabled ? 'On' : 'Off',
            value: settings.enabled,
            isMain: true,
            onChanged: (v) => _update(ref, settings.copyWith(enabled: v)),
          ),
          const SizedBox(height: 8),

          // 개별 알림 설정 (마스터 꺼짐이면 비활성)
          Opacity(
            opacity: settings.enabled ? 1.0 : 0.4,
            child: Column(
              children: [
                _NotifToggleCard(
                  icon: Icons.bedtime_rounded,
                  title: 'Bedtime Alert',
                  subtitle: "Send a notification to the child's device at bedtime",
                  value: settings.bedtimeAlert,
                  onChanged: settings.enabled
                      ? (v) => _update(ref, settings.copyWith(bedtimeAlert: v))
                      : null,
                ),
                const SizedBox(height: 8),
                _NotifToggleCard(
                  icon: Icons.timer_outlined,
                  title: 'Time Extension Request',
                  subtitle: 'Allow the child to request more screen time from the parent',
                  value: settings.extensionRequest,
                  onChanged: settings.enabled
                      ? (v) =>
                          _update(ref, settings.copyWith(extensionRequest: v))
                      : null,
                ),
              ],
            ),
          ),

          const Divider(height: 32),

          // 즉시 알림 보내기
          OutlinedButton.icon(
            onPressed: settings.enabled
                ? () => _showSendAlertDialog(context, ref)
                : null,
            icon: const Icon(Icons.send_rounded),
            label: const Text('Send Notification Now'),
          ),
        ],
      ),
    );
  }

  void _update(WidgetRef ref, NotificationSettings settings) {
    ref
        .read(firestoreServiceProvider)
        .updateNotificationSettings(deviceId, settings);
  }

  void _showSendAlertDialog(BuildContext context, WidgetRef ref) {
    final bodyCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Send Notification'),
        content: TextField(
          controller: bodyCtrl,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Message',
            hintText: 'e.g. Have you finished your homework?',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final msg = bodyCtrl.text.trim();
              if (msg.isEmpty) return;
              await ref.read(firestoreServiceProvider).sendAlertToDevice(
                    deviceId: deviceId,
                    title: 'Message from Parent',
                    body: msg,
                  );
              if (context.mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Notification sent')),
                );
              }
            },
            child: const Text('Send'),
          ),
        ],
      ),
    );
  }
}

class _NotifToggleCard extends StatelessWidget {
  const _NotifToggleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.isMain = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool isMain;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: isMain && value ? scheme.primaryContainer.withAlpha(80) : null,
      child: SwitchListTile(
        secondary: Icon(icon,
            color: value ? scheme.primary : scheme.onSurfaceVariant),
        title: Text(title,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}
