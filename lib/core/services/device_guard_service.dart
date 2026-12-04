import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final deviceGuardServiceProvider = Provider<DeviceGuardService>((ref) => DeviceGuardService());

/// Uninstall protection on the child phone (Android device-owner mode).
/// Everything returns false / does nothing until the phone is set up with adb.
class DeviceGuardService {
  static const _channel = MethodChannel('com.guardapp.family_screen_guard/guard');

  Future<bool> isDeviceOwner() async {
    if (kIsWeb) return false;
    return await _channel.invokeMethod<bool>('isDeviceOwner') ?? false;
  }

  /// Blocks uninstall, locks the VPN on, blocks factory reset / safe mode / clock changes.
  Future<bool> applyProtection() async {
    if (kIsWeb) return false;
    return await _channel.invokeMethod<bool>('applyProtection') ?? false;
  }

  /// Lifts everything and gives up device owner. Turning protection back on needs adb again.
  Future<void> releaseProtection() async {
    if (kIsWeb) return;
    await _channel.invokeMethod('releaseProtection');
  }
}
