import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final phoneSetupServiceProvider = Provider<PhoneSetupService>((ref) => PhoneSetupService());

/// The permissions the child phone needs, in the order the setup checklist asks for them.
/// (Enum order matches the checks in the child home screen; new steps go at the end.)
enum SetupStep { filter, usage, notifications, protection, blockScreen, alwaysOn }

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

  /// Whether the "time's up" screen may open over other apps.
  Future<bool> canShowBlockScreen() async {
    if (kIsWeb) return true;
    return await _channel.invokeMethod<bool>('canShowBlockScreen') ?? false;
  }

  /// Opens Android's "Display over other apps" switch for this app.
  Future<void> openBlockScreenSettings() async {
    if (kIsWeb) return;
    await _channel.invokeMethod('openBlockScreenSettings');
  }

  /// Whether Android's "Always-on VPN" is set for the filter (starts it at every boot).
  Future<bool> isAlwaysOnVpn() async {
    if (kIsWeb) return true;
    return await _channel.invokeMethod<bool>('isAlwaysOnVpn') ?? false;
  }

  /// Opens Android's VPN settings, where "Always-on VPN" is switched on.
  Future<void> openVpnSettings() async {
    if (kIsWeb) return;
    await _channel.invokeMethod('openVpnSettings');
  }
}
