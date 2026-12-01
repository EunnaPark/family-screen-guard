import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

final deviceIdentityServiceProvider = Provider<DeviceIdentityService>((ref) {
  throw UnimplementedError('DeviceIdentityService must be overridden in main');
});

/// 이 기기가 아이 기기로 등록된 경우 deviceId와 parentUid를 로컬 저장
class DeviceIdentityService {
  static const _boxName = 'device_identity';
  static const _keyDeviceId = 'device_id';
  static const _keyParentUid = 'parent_uid';

  late Box _box;

  Future<void> init() async {
    await Hive.initFlutter();
    _box = await Hive.openBox(_boxName);
  }

  String? get deviceId => _box.get(_keyDeviceId) as String?;
  String? get parentUid => _box.get(_keyParentUid) as String?;
  bool get isChildDevice => deviceId != null && parentUid != null;

  Future<void> registerAsChildDevice({
    required String deviceId,
    required String parentUid,
  }) async {
    await _box.put(_keyDeviceId, deviceId);
    await _box.put(_keyParentUid, parentUid);
  }

  Future<void> clearChildDevice() async {
    await _box.delete(_keyDeviceId);
    await _box.delete(_keyParentUid);
  }
}
