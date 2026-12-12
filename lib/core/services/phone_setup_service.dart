import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final phoneSetupServiceProvider = Provider<PhoneSetupService>((ref) => PhoneSetupService());

/// The permissions the child phone needs, in the order the setup checklist asks for them.
enum SetupStep { filter, usage, notifications, protection }

/// Permission checks and one-tap requests for the child phone's setup checklist.
class PhoneSetupService {
  static const _channel = MethodChannel('com.guardapp.family_screen_guard/setup');

  Future<bool> hasVpnPermission() async {
    if (kIsWeb) return true;
    return await _channel.invokeMethod<bool>('hasVpnPermission') ?? false;
  }

  /// Shows Android's VPN consent dialog (only the dialog; the filter starts when needed).
  Future<bool> requestVpnPermission() async {
    if (kIsWeb) return true;
    return await _channel.invokeMethod<bool>('requestVpnPermission') ?? false;
  }

  Future<bool> notificationsEnabled() async {
    if (kIsWeb) return true;
    return await _channel.invokeMethod<bool>('notificationsEnabled') ?? false;
  }
}
