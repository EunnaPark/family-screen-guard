import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final deviceGuardServiceProvider = Provider<DeviceGuardService>((ref) => DeviceGuardService());

/// How strongly the app is protected from removal on this phone.
enum ProtectionLevel {
  /// Nothing: the app can be uninstalled freely.
  none,

  /// Device admin, turned on with one tap. Uninstall is blocked until admin is switched
  /// off in Settings, which alerts the parent.
  admin,

  /// Device owner, set up with a computer (adb). Also locks the VPN on and blocks
  /// factory reset / safe mode / clock changes.
  owner,
}

class DeviceGuardService {
  static const _channel = MethodChannel('com.guardapp.family_screen_guard/guard');

  Future<ProtectionLevel> level() async {
    if (kIsWeb) return ProtectionLevel.none;
    final name = await _channel.invokeMethod<String>('level');
    return ProtectionLevel.values.firstWhere((l) => l.name == name,
        orElse: () => ProtectionLevel.none);
  }

  Future<bool> isDeviceOwner() async => await level() == ProtectionLevel.owner;

  /// Opens Android's "Activate device admin app?" screen.
  Future<void> requestAdmin() async {
    if (kIsWeb) return;
    await _channel.invokeMethod('requestAdmin');
  }

  /// Native code reports tampering and check-ins without Flutter running, so it needs
  /// to know which device doc is this phone's.
  Future<void> setIdentity({required String parentUid, required String deviceId}) async {
    if (kIsWeb) return;
    await _channel.invokeMethod('setIdentity', {'parentUid': parentUid, 'deviceId': deviceId});
  }

  /// Device owner only: blocks uninstall, locks the VPN on, blocks factory reset etc.
  Future<bool> applyProtection() async {
    if (kIsWeb) return false;
    return await _channel.invokeMethod<bool>('applyProtection') ?? false;
  }

  /// Turns admin / device owner off so the app can be uninstalled.
  Future<void> releaseProtection() async {
    if (kIsWeb) return;
    await _channel.invokeMethod('releaseProtection');
  }
}
