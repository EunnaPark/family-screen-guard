import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/services/child_session.dart';
import '../../core/services/device_identity_service.dart';

class ChildSetupScreen extends ConsumerStatefulWidget {
  const ChildSetupScreen({super.key});

  @override
  ConsumerState<ChildSetupScreen> createState() => _ChildSetupScreenState();
}

class _ChildSetupScreenState extends ConsumerState<ChildSetupScreen> {
  final _codeCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  /// 등록 코드: "parentUid:deviceId" 형식
  Future<void> _register() async {
    final raw = _codeCtrl.text.trim();
    final parts = raw.split(':');
    if (parts.length != 2 || parts[0].length < 20 || parts[1].isEmpty) {
      setState(() => _error = 'Invalid code — copy it exactly from the parent app');
      return;
    }

    final parentUid = parts[0];
    final deviceId = parts[1];

    setState(() { _loading = true; _error = null; });

    try {
      await claimChildDevice(parentUid: parentUid, deviceId: deviceId);
      final identity = ref.read(deviceIdentityServiceProvider);
      await identity.registerAsChildDevice(
        deviceId: deviceId,
        parentUid: parentUid,
      );
      if (mounted) context.go('/child/home');
    } on FirebaseException catch (e) {
      // A missing device fails the rules check, so not-found shows up as permission-denied.
      setState(() {
        _error = e.code == 'permission-denied' || e.code == 'not-found'
            ? 'Pairing code not recognised — copy it again from the parent app'
            : 'Registration failed: ${e.message}';
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Registration failed: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 40),
              Icon(Icons.family_restroom_rounded,
                  size: 72, color: scheme.primary),
              const SizedBox(height: 20),
              const Text(
                'Register Child Device',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Enter the pairing code generated in the parent app',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 40),
              TextField(
                controller: _codeCtrl,
                decoration: InputDecoration(
                  labelText: 'Pairing Code',
                  hintText: 'UID:DEVICE_ID',
                  border: const OutlineInputBorder(),
                  errorText: _error,
                  prefixIcon: const Icon(Icons.vpn_key_rounded),
                ),
                onSubmitted: (_) => _register(),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _loading ? null : _register,
                child: _loading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Register'),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => context.go('/login'),
                child: const Text('Sign in as Parent'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
