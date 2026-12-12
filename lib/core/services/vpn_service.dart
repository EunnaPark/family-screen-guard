import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final vpnServiceProvider = Provider<VpnService>((ref) => VpnService());

final vpnRunningProvider = StreamProvider<bool>((ref) {
  return ref.watch(vpnServiceProvider).runningStream;
});

class VpnService {
  static const _channel = MethodChannel('com.guardapp.family_screen_guard/vpn');

  final _runningController = _BoolStream();
  Stream<bool> get runningStream => _runningController.stream;

  /// [bedtimeStart]/[bedtimeEnd] are minutes since midnight, -1 when off.
  /// [limits]: daily time limits, each {name, packages, domains, minutes}.
  Future<bool> startVpn(
    List<String> blocklist, {
    int bedtimeStart = -1,
    int bedtimeEnd = -1,
    List<Map<String, Object>> limits = const [],
  }) async {
    if (kIsWeb) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'startVpn',
        {
          'blocklist': blocklist,
          'bedtimeStart': bedtimeStart,
          'bedtimeEnd': bedtimeEnd,
          'limits': limits,
        },
      );
      _runningController.add(true);
      return result ?? false;
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED') return false;
      rethrow;
    }
  }

  Future<void> stopVpn() async {
    if (kIsWeb) return;
    await _channel.invokeMethod('stopVpn');
    _runningController.add(false);
  }

  Future<void> updateBlocklist(
    List<String> blocklist, {
    int bedtimeStart = -1,
    int bedtimeEnd = -1,
    List<Map<String, Object>> limits = const [],
  }) async {
    if (kIsWeb) return;
    await _channel.invokeMethod('updateBlocklist', {
      'blocklist': blocklist,
      'bedtimeStart': bedtimeStart,
      'bedtimeEnd': bedtimeEnd,
      'limits': limits,
    });
    // On protected phones the VPN never stops, so turning the filter back on lands here.
    _runningController.add(true);
  }

  Future<bool> isRunning() async {
    if (kIsWeb) return false;
    return await _channel.invokeMethod<bool>('isRunning') ?? false;
  }
}

class _BoolStream {
  final _listeners = <void Function(bool)>[];
  bool _last = false;

  Stream<bool> get stream async* {
    yield _last;
    await for (final v in _broadcastStream()) {
      yield v;
    }
  }

  Stream<bool> _broadcastStream() {
    late final StreamController<bool> ctrl;
    ctrl = StreamController<bool>.broadcast(
      onListen: () => _listeners.add(ctrl.add),
      onCancel: () => _listeners.remove(ctrl.add),
    );
    return ctrl.stream;
  }

  void add(bool value) {
    _last = value;
    for (final l in List.of(_listeners)) {
      l(value);
    }
  }
}
