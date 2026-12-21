import 'package:flutter/material.dart';

import '../../core/services/phone_setup_service.dart';

/// "Finish setup" card: one big button that always does the next missing step,
/// plus a checklist so the parent can see what's left.
class SetupChecklist extends StatelessWidget {
  const SetupChecklist({
    super.key,
    required this.steps,
    required this.done,
    required this.busy,
    required this.onRun,
  });

  /// Steps that apply on this phone, in order.
  final List<SetupStep> steps;
  final Set<SetupStep> done;
  final bool busy;
  final void Function(SetupStep) onRun;

  static const _info = {
    SetupStep.filter: (
      icon: Icons.shield_rounded,
      title: 'Allow the filter',
      button: 'Allow the filter',
      hint: 'Tap OK on the next screen.',
    ),
    SetupStep.usage: (
      icon: Icons.bar_chart_rounded,
      title: 'Allow screen time tracking',
      button: 'Allow screen time tracking',
      hint: 'Turn on the switch for Family Screen Guard, then come back. '
          'If you see a list, find Family Screen Guard in it first.',
    ),
    SetupStep.notifications: (
      icon: Icons.notifications_rounded,
      title: 'Allow notifications',
      button: 'Allow notifications',
      hint: 'Tap Allow on the next screen.',
    ),
    SetupStep.alwaysOn: (
      icon: Icons.restart_alt_rounded,
      title: 'Keep the filter on after restarts',
      button: 'Turn on Always-on VPN',
      hint: 'Tap the gear next to Family Screen Guard, turn on "Always-on VPN", then come '
          'back. Leave "Block connections without VPN" off.',
    ),
    SetupStep.blockScreen: (
      icon: Icons.timer_off_rounded,
      title: 'Allow the "time\'s up" screen',
      button: 'Allow the "time\'s up" screen',
      hint: 'Turn on "Allow display over other apps" for Family Screen Guard, then come back.',
    ),
    SetupStep.protection: (
      icon: Icons.lock_rounded,
      title: 'Turn on protection',
      button: 'Turn on protection',
      hint: 'Tap Activate on the next screen. The app then can\'t be removed.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final next = steps.where((s) => !done.contains(s)).firstOrNull;
    if (next == null) return const SizedBox.shrink();
    final doneCount = steps.where(done.contains).length;
    final nextInfo = _info[next]!;

    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Finish setup',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: scheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '$doneCount of ${steps.length} done — keep tapping the button below.',
              style: TextStyle(color: scheme.onSecondaryContainer),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: doneCount / steps.length,
              minHeight: 6,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 12),
            for (final step in steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      done.contains(step)
                          ? Icons.check_circle_rounded
                          : step == next
                              ? Icons.arrow_circle_right_rounded
                              : Icons.radio_button_unchecked_rounded,
                      color: done.contains(step) || step == next
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _info[step]!.title,
                        style: TextStyle(
                          color: scheme.onSecondaryContainer,
                          fontWeight: step == next ? FontWeight.w600 : FontWeight.normal,
                          decoration:
                              done.contains(step) ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: busy ? null : () => onRun(next),
              icon: Icon(nextInfo.icon),
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(nextInfo.button, style: const TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              nextInfo.hint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: scheme.onSecondaryContainer),
            ),
          ],
        ),
      ),
    );
  }
}
