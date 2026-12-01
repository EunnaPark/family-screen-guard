import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      setState(() => _error = '코드 형식이 올바르지 않아요 (부모앱에서 복사해주세요)');
      return;
    }

    final parentUid = parts[0];
    final deviceId = parts[1];

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      // Firestore에서 기기 존재 여부 확인
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(parentUid)
          .collection('devices')
          .doc(deviceId)
          .get();

      if (!doc.exists) {
        setState(() {
          _error = '등록 코드를 찾을 수 없어요. 부모 앱에서 코드를 다시 확인해주세요.';
          _loading = false;
        });
        return;
      }

      final identity = ref.read(deviceIdentityServiceProvider);
      await identity.registerAsChildDevice(
        deviceId: deviceId,
        parentUid: parentUid,
      );

      if (mounted) context.go('/child/home');
    } catch (e) {
      setState(() {
        _error = '등록 중 오류가 발생했어요: $e';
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
                '아이 기기 등록',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                '부모 앱에서 생성한 등록 코드를 입력해주세요',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 40),
              TextField(
                controller: _codeCtrl,
                decoration: InputDecoration(
                  labelText: '등록 코드',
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
                    : const Text('등록하기'),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => context.go('/login'),
                child: const Text('부모로 로그인'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
