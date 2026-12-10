import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/app_build.dart';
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
  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _QrScanPage()),
    );
    if (code == null || !mounted) return;
    _codeCtrl.text = code;
    await _register();
  }

  Future<void> _register() async {
    if (_loading) return;
    final code = PairingCode.tryParse(_codeCtrl.text);
    if (code == null) {
      // The old two-part code (parentUid:deviceId) means the parent's page is outdated.
      final oldFormat = _codeCtrl.text.trim().split(':').length == 2;
      setState(() => _error = oldFormat
          ? 'This QR code is from an old version of the parent page — reload it '
              '(Ctrl+Shift+R) and show the QR code again'
          : "That isn't a Family Screen Guard pairing code");
      return;
    }

    setState(() { _loading = true; _error = null; });

    try {
      await claimChildDevice(code);
      final identity = ref.read(deviceIdentityServiceProvider);
      await identity.registerAsChildDevice(
        deviceId: code.deviceId,
        parentUid: code.parentUid,
      );
      if (mounted) context.go('/child/home');
    } on FirebaseException catch (e) {
      setState(() {
        _error = switch (e.code) {
          // A wrong, used or expired code (or a deleted device) fails the rules check.
          'permission-denied' || 'not-found' =>
            'This code is expired or already used — show a new QR code in the parent '
                'dashboard and scan again',
          'operation-not-allowed' || 'admin-restricted-operation' =>
            'Anonymous sign-in is turned off in Firebase (Authentication → Sign-in '
                'method → Anonymous)',
          _ => 'Registration failed (${e.code}): ${e.message}',
        };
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
                'Scan the QR code shown in the parent dashboard',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 32),
              FilledButton.icon(
                onPressed: _loading ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Scan QR Code', style: TextStyle(fontSize: 16)),
                ),
              ),
              const SizedBox(height: 32),
              Text(
                'Or paste the code',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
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
              const SizedBox(height: 12),
              OutlinedButton(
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
              Text(
                appBuildLabel,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen camera that returns the first QR code it reads.
class _QrScanPage extends StatefulWidget {
  const _QrScanPage();

  @override
  State<_QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<_QrScanPage> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    final value = capture.barcodes.firstOrNull?.rawValue;
    if (value == null || value.isEmpty) return;
    _done = true;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan Pairing Code')),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'Camera permission is needed to scan. Allow it in Settings, '
                          'or go back and paste the code.'
                      : 'Camera unavailable: ${error.errorCode.name}',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
          const Align(
            alignment: Alignment(0, 0.85),
            child: Card(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('Point the camera at the QR code on the parent screen'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
