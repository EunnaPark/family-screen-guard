import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/models/device.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/firestore_service.dart';
import '../../../core/services/notification_service.dart';
import '../widgets/device_card.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final uid = ref.read(authServiceProvider).currentUser?.uid;
      if (uid == null) return;
      final notif = ref.read(notificationServiceProvider);
      await notif.requestPermission();
      notif.listenForExtensionRequests(
        parentUid: uid,
        notificationsEnabled: true,
      );
    });
  }

  @override
  void dispose() {
    ref.read(notificationServiceProvider).stopListening();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final devicesAsync = ref.watch(devicesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Family Screen Guard'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Sign Out',
            onPressed: () => ref.read(authServiceProvider).signOut(),
          ),
        ],
      ),
      body: devicesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (devices) => devices.isEmpty
            ? _EmptyState(onAdd: () => _showAddDeviceDialog(context))
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Devices',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  const SizedBox(height: 12),
                  ...devices.map(
                    (device) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _DeviceCardWithUsage(
                        device: device,
                        onTap: () => context.push('/device/${device.id}'),
                        onShowCode: () => _showPairingCode(context, device),
                      ),
                    ),
                  ),
                ],
              ),
      ),
      floatingActionButton: devicesAsync.valueOrNull?.isNotEmpty == true
          ? FloatingActionButton.extended(
              onPressed: () => _showAddDeviceDialog(context),
              icon: const Icon(Icons.add),
              label: const Text('Add Device'),
            )
          : null,
    );
  }

  void _showAddDeviceDialog(BuildContext context) {
    showDialog<Device>(
      context: context,
      builder: (_) => _AddDeviceDialog(ref: ref),
    ).then((device) {
      // Go straight to the QR code: pairing is the next thing the parent has to do.
      if (device != null && mounted) _showPairingCode(this.context, device);
    });
  }

  void _showPairingCode(BuildContext context, Device device) {
    showDialog(
      context: context,
      builder: (_) => _PairingDialog(device: device),
    );
  }

}

class _DeviceCardWithUsage extends ConsumerWidget {
  const _DeviceCardWithUsage({
    required this.device,
    required this.onTap,
    required this.onShowCode,
  });

  final Device device;
  final VoidCallback onTap;
  final VoidCallback onShowCode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usageAsync = ref.watch(todayUsageProvider(device.id));
    final rules = ref.watch(rulesProvider(device.id)).valueOrNull;

    return DeviceCard(
      device: device,
      warning: rules == null
          ? null
          : deviceWarning(
              device,
              filterExpected: rules.filterEnabled || rules.bedtime.enabled,
              protectionWanted: rules.uninstallProtection,
            ),
      usage: usageAsync.valueOrNull,
      onTap: onTap,
      onShowCode: onShowCode,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.devices_rounded, size: 72, color: scheme.outlineVariant),
            const SizedBox(height: 16),
            const Text(
              'No devices registered',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              'Add your child\'s device\nto monitor their usage',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Add Device'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddDeviceDialog extends ConsumerStatefulWidget {
  const _AddDeviceDialog({required this.ref});
  final WidgetRef ref;

  @override
  ConsumerState<_AddDeviceDialog> createState() => _AddDeviceDialogState();
}

class _AddDeviceDialogState extends ConsumerState<_AddDeviceDialog> {
  final _nameCtrl = TextEditingController();
  String _platform = 'android';
  bool _loading = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  String? _error;

  Future<void> _add() async {
    if (_nameCtrl.text.trim().isEmpty) return;
    setState(() { _loading = true; _error = null; });

    try {
      final service = ref.read(firestoreServiceProvider);
      final device = Device(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: _nameCtrl.text.trim(),
        platform: _platform,
        isActive: true,
        linkedAt: DateTime.now(),
      );
      await service.addDevice(device);
      if (mounted) Navigator.of(context).pop(device);
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Device'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: 'Device Name',
              hintText: "e.g. Kid's Galaxy, Kid's iPad",
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
          ],
          const SizedBox(height: 16),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'android',
                icon: Icon(Icons.phone_android_rounded),
                label: Text('Android'),
              ),
              ButtonSegment(
                value: 'ios',
                icon: Icon(Icons.tablet_mac_rounded),
                label: Text('iPad'),
              ),
            ],
            selected: {_platform},
            onSelectionChanged: (s) => setState(() => _platform = s.first),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _loading ? null : _add,
          child: _loading
              ? const SizedBox(
                  width: 16, height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Add'),
        ),
      ],
    );
  }
}

/// Shows a freshly generated one-time pairing code as a QR code.
class _PairingDialog extends ConsumerStatefulWidget {
  const _PairingDialog({required this.device});
  final Device device;

  @override
  ConsumerState<_PairingDialog> createState() => _PairingDialogState();
}

class _PairingDialogState extends ConsumerState<_PairingDialog> {
  late Future<String> _code = _create();
  late DateTime _expires;

  Future<String> _create() {
    _expires = DateTime.now().add(FirestoreService.pairingCodeLifetime);
    return ref.read(firestoreServiceProvider).createPairingCode(widget.device.id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<String>(
      future: _code,
      builder: (context, snap) {
        final code = snap.data;
        return AlertDialog(
          title: Text('Pair ${widget.device.name}'),
          content: SizedBox(
            width: 280,
            child: switch (snap.connectionState) {
              ConnectionState.done when snap.hasError => Text(
                  'Could not create a pairing code: ${snap.error}',
                  style: TextStyle(color: scheme.error),
                ),
              ConnectionState.done => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'On the child\'s phone, open Family Screen Guard, tap '
                      '"Register as Child Device", then "Scan QR Code".',
                      style: TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    // White background so the code scans in dark mode too.
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(12),
                      child: QrImageView(data: code!, size: 220),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Works once, until '
                      '${TimeOfDay.fromDateTime(_expires).format(context)}',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    const Text("Can't scan? Copy this code instead:",
                        style: TextStyle(fontSize: 12)),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(code,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                    ),
                  ],
                ),
              _ => const SizedBox(
                  height: 120,
                  child: Center(child: CircularProgressIndicator()),
                ),
            },
          ),
          actions: [
            if (code != null)
              TextButton.icon(
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied to clipboard')),
                  );
                },
              ),
            if (snap.connectionState == ConnectionState.done)
              TextButton(
                onPressed: () => setState(() => _code = _create()),
                child: const Text('New code'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }
}
