import 'package:fl_chart/fl_chart.dart';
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
    final rulesAsync = ref.watch(rulesProvider(deviceId));

    return rulesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (rules) => ListView(
        children: [
          _WarningBanner(deviceId: deviceId, rules: rules),
          _ProtectionToggle(deviceId: deviceId, rules: rules),
          const Divider(height: 1),
          _AppsSection(deviceId: deviceId, rules: rules),
          const Divider(height: 1),
          _WebsitesSection(deviceId: deviceId, rules: rules),
        ],
      ),
    );
  }
}

/// Shows a snackbar instead of failing silently.
Future<void> _save(BuildContext context, Future<void> Function() write) async {
  try {
    await write();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
    }
  }
}

/// The rule for an app package (null = allowed, 0 = blocked, else daily minutes),
/// whether it comes from a preset, an old Block-tab site entry, or a custom app rule.
int? _ruleForPackage(DeviceRules rules, String package) {
  final presetId = presetIdForPackage(package);
  if (presetId != null) return _presetRule(rules, presetId);
  return rules.appLimits.where((l) => l.package == package).firstOrNull?.minutes;
}

int? _presetRule(DeviceRules rules, String presetId) =>
    rules.dailyLimits[presetId] ??
    (presetBlockedAllDay(limitPresets[presetId]!,
            filterEnabled: rules.filterEnabled, blockedDomains: rules.blockedDomains)
        ? blockedAllDayMinutes
        : null);

/// Block-tab site entries that cover a preset app (e.g. tiktok.com for TikTok).
List<String> _presetSites(DeviceRules rules, String presetId) => [
      for (final d in rules.blockedDomains)
        if (presetBlockedBy(d) == limitPresets[presetId]) d,
    ];

class _AppsSection extends ConsumerWidget {
  const _AppsSection({required this.deviceId, required this.rules});
  final String deviceId;
  final DeviceRules rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final apps = ref.watch(todayUsageProvider(deviceId)).valueOrNull?.apps ?? const <AppUsage>[];
    final installed = ref.watch(installedAppsProvider(deviceId)).valueOrNull ?? const [];
    final fs = ref.read(firestoreServiceProvider);

    int usedBy(Iterable<String> packages) => apps
        .where((a) => packages.contains(a.package))
        .fold(0, (sum, a) => sum + a.minutes);

    Future<void> setPreset(String id, int? minutes) => _save(context,
        () => fs.setDailyLimit(deviceId, id, minutes, replacesDomains: _presetSites(rules, id)));

    Future<void> setApp(String package, String name, int? minutes) => _save(context,
        () => fs.setAppLimit(deviceId, rules.appLimits,
            package: package, name: name, minutes: minutes));

    final tiles = [
      for (final MapEntry(key: id, value: preset) in limitPresets.entries)
        if (_presetRule(rules, id) case final rule?)
          _AppRuleTile(
            name: preset.name,
            note: preset.note,
            rule: rule,
            usedMinutes: usedBy(preset.packages),
            onChanged: (m) => setPreset(id, m),
          ),
      for (final l in rules.appLimits)
        _AppRuleTile(
          name: l.name,
          rule: l.minutes,
          usedMinutes: usedBy([l.package]),
          onChanged: (m) => setApp(l.package, l.name, m),
        ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Apps', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
              FilledButton.tonalIcon(
                onPressed: () async {
                  final choice = await showDialog<_AppChoice>(
                    context: context,
                    builder: (_) => _AppPickerDialog(
                      rules: rules,
                      installed: installed,
                      usedToday: apps,
                    ),
                  );
                  if (choice == null || !context.mounted) return;
                  final rule = await _pickRule(context, choice.name, null);
                  if (rule == null || rule.minutes == null) return;
                  if (choice.presetId case final id?) {
                    await setPreset(id, rule.minutes);
                  } else {
                    await setApp(choice.package!, choice.name, rule.minutes);
                  }
                },
                icon: const Icon(Icons.add),
                label: const Text('Add app'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Block an app all day, or give it a daily time limit. When the time is used up, '
            'the app loses internet until midnight.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          if (tiles.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No app rules yet.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            )
          else
            ...tiles,
        ],
      ),
    );
  }
}

/// A picked app: a preset (YouTube, ...) or any installed app.
typedef _AppChoice = ({String? presetId, String? package, String name});

/// Lists apps without a rule yet: presets first, then the child's installed apps.
class _AppPickerDialog extends StatefulWidget {
  const _AppPickerDialog({
    required this.rules,
    required this.installed,
    required this.usedToday,
  });

  final DeviceRules rules;
  final List<InstalledApp> installed;
  final List<AppUsage> usedToday;

  @override
  State<_AppPickerDialog> createState() => _AppPickerDialogState();
}

class _AppPickerDialogState extends State<_AppPickerDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final rules = widget.rules;
    final presetPackages = {for (final p in limitPresets.values) ...p.packages};
    final taken = {for (final l in rules.appLimits) l.package};
    // Phones on older app versions don't report installed apps; fall back to today's usage.
    final others = widget.installed.isNotEmpty
        ? [for (final a in widget.installed) (package: a.package, name: a.name)]
        : [for (final a in widget.usedToday) (package: a.package, name: a.appName)];

    final choices = <_AppChoice>[
      for (final MapEntry(key: id, value: p) in limitPresets.entries)
        if (_presetRule(rules, id) == null) (presetId: id, package: null, name: p.name),
      for (final a in others)
        if (!presetPackages.contains(a.package) && !taken.contains(a.package))
          (presetId: null, package: a.package, name: a.name),
    ].where((c) {
      final q = _query.toLowerCase();
      final note = c.presetId == null ? '' : limitPresets[c.presetId]!.note;
      return c.name.toLowerCase().contains(q) || note.toLowerCase().contains(q);
    }).toList();

    return AlertDialog(
      title: const Text('Add app'),
      content: SizedBox(
        width: 360,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search apps',
                border: OutlineInputBorder(),
              ),
              onChanged: (q) => setState(() => _query = q),
            ),
            const SizedBox(height: 8),
            if (widget.installed.isEmpty)
              Text(
                "Showing apps used today. The full list appears once the child's phone "
                'has the latest app version.',
                style: TextStyle(
                    fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            Expanded(
              child: choices.isEmpty
                  ? const Center(child: Text('No apps to add'))
                  : ListView.builder(
                      itemCount: choices.length,
                      itemBuilder: (context, i) {
                        final c = choices[i];
                        return ListTile(
                          leading: Icon(c.presetId != null
                              ? Icons.star_rounded
                              : Icons.apps_rounded),
                          title: Text(c.name),
                          subtitle: c.presetId != null
                              ? Text(limitPresets[c.presetId]!.note)
                              : null,
                          onTap: () => Navigator.pop(context, c),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ],
    );
  }
}

class _WebsitesSection extends ConsumerWidget {
  const _WebsitesSection({required this.deviceId, required this.rules});
  final String deviceId;
  final DeviceRules rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final fs = ref.read(firestoreServiceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              const Expanded(
                child:
                    Text('Websites', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
              TextButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => _AddDomainDialog(
                    onAdd: (domain) {
                      // A known app's site (youtube.com) stays in this list, says it also
                      // blocks the app, and shows as Blocked under Apps.
                      final preset = presetBlockedBy(domain);
                      final id = limitPresets.entries
                          .where((e) => e.value == preset)
                          .firstOrNull
                          ?.key;
                      return fs.addBlockedDomain(deviceId, domain, presetId: id);
                    },
                  ),
                ),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add site'),
              ),
            ],
          ),
        ),
        _VpnToggle(deviceId: deviceId, rules: rules),
        if (rules.blockedDomains.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('No websites blocked.',
                textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
          )
        else
          for (final domain in rules.blockedDomains)
            ListTile(
              leading: const Icon(Icons.block_rounded, color: Colors.red),
              title: Text(domain),
              subtitle: switch (presetBlockedBy(domain)) {
                final app? => Text('Also blocks the ${app.name} app'),
                null => null,
              },
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _save(context, () => fs.removeBlockedDomain(deviceId, domain)),
              ),
            ),
        const SizedBox(height: 16),
      ],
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
                  vpnRunning ? 'Website blocking on' : 'Website blocking off',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: vpnRunning ? scheme.primary : scheme.onSurface,
                  ),
                ),
                Text(
                  vpnRunning
                      ? 'Blocking ${rules.blockedDomains.length} site(s) on the child\'s phone'
                      : 'The sites below are not blocked',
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

class _AddDomainDialog extends StatefulWidget {
  const _AddDomainDialog({required this.onAdd});
  final Future<void> Function(String) onAdd;

  @override
  State<_AddDomainDialog> createState() => _AddDomainDialogState();
}

class _AddDomainDialogState extends State<_AddDomainDialog> {
  final _ctrl = TextEditingController();
  bool _loading = false;

  // Apps like YouTube go under Apps; these are common sites without a preset.
  static const _presets = [
    'x.com', 'facebook.com', 'snapchat.com', 'reddit.com', 'discord.com',
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String? _error;

  Future<void> _add(String input) async {
    if (_loading) return;
    final d = normalizeDomain(input);
    if (d == null) {
      setState(() => _error = input.trim().isEmpty
          ? 'Type a website, e.g. example.com'
          : "That doesn't look like a website. Try something like example.com");
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onAdd(d);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = "Couldn't save: $e";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Block a website'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Website',
              hintText: 'example.com or a full link',
              border: const OutlineInputBorder(),
              errorText: _error,
              errorMaxLines: 3,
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

class _UsageTab extends ConsumerStatefulWidget {
  const _UsageTab({required this.deviceId});
  final String deviceId;

  @override
  ConsumerState<_UsageTab> createState() => _UsageTabState();
}

class _UsageTabState extends ConsumerState<_UsageTab> {
  int _days = 7;

  /// The day whose apps are listed; null = totals for the whole period.
  String? _selected = usageDayKey(DateTime.now());

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _dayLabel(DateTime d) {
    final today = DateTime.now();
    if (usageDayKey(d) == usageDayKey(today)) return 'Today';
    if (usageDayKey(d) == usageDayKey(DateTime(today.year, today.month, today.day - 1))) {
      return 'Yesterday';
    }
    return '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final history = ref.watch(usageHistoryProvider((deviceId: widget.deviceId, days: _days)));
    final rules = ref.watch(rulesProvider(widget.deviceId)).valueOrNull;

    return history.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (reports) {
        final days = lastUsageDays(reports, DateTime.now(), _days);
        final selectedDay = days.where((d) => d.key == _selected).firstOrNull;
        final reported = days.where((d) => d.usage != null).toList();
        final periodTotal = days.fold(0, (sum, d) => sum + d.minutes);
        final average = reported.isEmpty ? 0 : periodTotal ~/ reported.length;
        final apps = selectedDay != null
            ? selectedDay.usage?.apps ?? const <AppUsage>[]
            : combinedAppUsage(days);
        final listTotal = selectedDay?.minutes ?? periodTotal;
        final isToday = selectedDay?.key == usageDayKey(DateTime.now());

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        selectedDay != null
                            ? _dayLabel(selectedDay.date)
                            : 'Last $_days days',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(formatMinutes(listTotal),
                          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                      Text(
                        reported.isEmpty
                            ? 'No usage reported yet'
                            : 'Average ${formatMinutes(average)} a day',
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 7, label: Text('7 days')),
                    ButtonSegment(value: 30, label: Text('30 days')),
                  ],
                  selected: {_days},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _days = v.first),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 180,
              child: _UsageChart(
                days: days,
                selected: _selected,
                dayLabel: _dayLabel,
                onSelect: (key) =>
                    setState(() => _selected = key == _selected ? null : key),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: selectedDay == null
                    ? null
                    : () => setState(() => _selected = null),
                child: Text(selectedDay == null
                    ? 'Tap a bar to see that day'
                    : 'Show all $_days days'),
              ),
            ),
            if (apps.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text('No usage for this day',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant)),
              )
            else
              for (final app in apps)
                _AppUsageRow(
                  app: app,
                  total: listTotal,
                  // Limits are per day, so they're compared only with today's usage.
                  rule: isToday && rules != null ? _ruleForPackage(rules, app.package) : null,
                ),
            const SizedBox(height: 8),
            Text('Set app limits and blocks on the Block tab.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
        );
      },
    );
  }
}

/// Daily screen time as bars; the selected day is solid, the rest muted. Tap to select.
class _UsageChart extends StatelessWidget {
  const _UsageChart({
    required this.days,
    required this.selected,
    required this.dayLabel,
    required this.onSelect,
  });

  final List<UsageDay> days;
  final String? selected;
  final String Function(DateTime) dayLabel;
  final ValueChanged<String> onSelect;

  static const _initials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxMinutes = days.fold(0, (m, d) => d.minutes > m ? d.minutes : m);
    // Grid every hour (every 2 h on long days), never fewer than 1 h of headroom.
    final step = maxMinutes > 360 ? 120.0 : 60.0;
    final top = ((maxMinutes / step).ceil().clamp(1, 1000)) * step;
    final narrow = days.length > 10;

    return BarChart(
      BarChartData(
        maxY: top,
        alignment: BarChartAlignment.spaceAround,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: scheme.outlineVariant.withValues(alpha: 0.5), strokeWidth: 1),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 32,
              interval: step,
              getTitlesWidget: (v, meta) => v == 0
                  ? const SizedBox.shrink()
                  : Text('${v ~/ 60}h',
                      style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              getTitlesWidget: (v, meta) {
                final i = v.toInt();
                if (i < 0 || i >= days.length) return const SizedBox.shrink();
                final d = days[i].date;
                // 30 days: label weekly, counting back from today so today is labelled.
                if (narrow && (days.length - 1 - i) % 7 != 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(narrow ? '${d.month}/${d.day}' : _initials[d.weekday - 1],
                      style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                );
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          // The whole column, and the space beside a thin bar, counts as a tap on it.
          allowTouchBarBackDraw: true,
          touchExtraThreshold: EdgeInsets.symmetric(horizontal: narrow ? 6 : 24),
          touchCallback: (event, response) {
            final i = response?.spot?.touchedBarGroupIndex;
            if (event is FlTapUpEvent && i != null) onSelect(days[i].key);
          },
          touchTooltipData: BarTouchTooltipData(
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipColor: (_) => scheme.inverseSurface,
            getTooltipItem: (group, _, rod, __) {
              final day = days[group.x];
              return BarTooltipItem(
                '${dayLabel(day.date)}\n',
                TextStyle(color: scheme.onInverseSurface, fontSize: 12),
                children: [
                  TextSpan(
                    text: day.usage == null ? 'No data' : formatMinutes(day.minutes),
                    style: TextStyle(
                        color: scheme.onInverseSurface,
                        fontWeight: FontWeight.bold,
                        fontSize: 13),
                  ),
                ],
              );
            },
          ),
        ),
        barGroups: [
          for (final (i, day) in days.indexed)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: day.minutes.toDouble(),
                  width: narrow ? 6 : 18,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  backDrawRodData: BackgroundBarChartRodData(
                      show: true, toY: top, color: Colors.transparent),
                  color: selected == null || selected == day.key
                      ? scheme.primary
                      : scheme.primary.withValues(alpha: 0.35),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _AppUsageRow extends StatelessWidget {
  const _AppUsageRow({required this.app, required this.total, required this.rule});

  final AppUsage app;
  final int total;
  final int? rule;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rule = this.rule;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(app.appName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w500)),
              ),
              if (rule != null)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    rule == blockedAllDayMinutes ? 'Blocked' : '${formatMinutes(rule)} limit',
                    style: TextStyle(
                      fontSize: 12,
                      color: rule == blockedAllDayMinutes || app.minutes >= rule
                          ? scheme.error
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              Text(formatMinutes(app.minutes),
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
    );
  }
}

/// Wraps the picked value so "Allowed" (null minutes) differs from a dismissed dialog.
typedef _RuleChoice = ({int? minutes});

/// Rule picker for a newly added app: blocked all day, or a daily limit.
Future<_RuleChoice?> _pickRule(BuildContext context, String appName, int? current) {
  return showDialog<_RuleChoice>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(appName),
      children: [
        for (final m in [blockedAllDayMinutes, ...limitChoices])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, (minutes: m)),
            child: Row(
              children: [
                Icon(
                  m == blockedAllDayMinutes ? Icons.block_rounded : Icons.timer_outlined,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Text(m == blockedAllDayMinutes ? 'Block all day' : 'Limit to ${ruleLabel(m)}'),
              ],
            ),
          ),
      ],
    ),
  );
}

/// One app with its select box: Allowed / daily limits / Blocked.
class _AppRuleTile extends StatelessWidget {
  const _AppRuleTile({
    required this.name,
    required this.rule,
    required this.usedMinutes,
    required this.onChanged,
    this.note,
  });

  final String name;
  final String? note;
  final int rule; // 0 = blocked all day
  final int usedMinutes;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final blocked = rule == blockedAllDayMinutes;
    final reached = !blocked && usedMinutes >= rule;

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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (note != null)
                        Text(note!,
                            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                DropdownButton<int?>(
                  value: rule,
                  underline: const SizedBox.shrink(),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('Allowed')),
                    for (final m in {...limitChoices, if (!blocked) rule}.toList()..sort())
                      DropdownMenuItem<int?>(value: m, child: Text(ruleLabel(m))),
                    DropdownMenuItem<int?>(
                      value: blockedAllDayMinutes,
                      child: Text('Blocked', style: TextStyle(color: scheme.error)),
                    ),
                  ],
                  onChanged: onChanged,
                ),
              ],
            ),
            if (blocked)
              Text('Blocked all day — no internet for this app',
                  style: TextStyle(fontSize: 12, color: scheme.error))
            else ...[
              const SizedBox(height: 4),
              LinearProgressIndicator(
                value: (usedMinutes / rule).clamp(0.0, 1.0),
                color: reached ? scheme.error : null,
                borderRadius: BorderRadius.circular(4),
                minHeight: 6,
              ),
              const SizedBox(height: 4),
              Text(
                reached
                    ? 'Time is up — offline until midnight (${formatMinutes(usedMinutes)} used)'
                    : '${formatMinutes(usedMinutes)} of ${formatMinutes(rule)} used today · '
                        '${formatMinutes(rule - usedMinutes)} left',
                style: TextStyle(
                  fontSize: 12,
                  color: reached ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ],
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
