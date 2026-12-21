import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Only the foreground reader owns the shared Android window. During a
/// chapter transition the new route can be active before the old one disposes.
class ReaderDevice {
  static const _channel = OptionalMethodChannel('app.dreamlib/reader');
  static ReaderDevice? _owner;
  final ValueChanged<int> turn;
  ReaderDevice(this.turn);

  void activate({required bool keepAwake, required bool volumeKeys}) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!keepAwake && !volumeKeys) {
      _owner?.release();
      return;
    }
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      if (_owner != this || !volumeKeys || call.method != 'turn') return;
      final step = call.arguments;
      if (step is int && step.abs() == 1) turn(step);
    });
    unawaited(_configure(keepAwake, volumeKeys));
  }

  void release() {
    if (_owner != this) return;
    _owner = null;
    _channel.setMethodCallHandler(null);
    unawaited(_configure(false, false));
  }

  Future<void> _configure(bool keepAwake, bool volumeKeys) async {
    try {
      await _channel.invokeMethod<void>('configure', {
        'keepAwake': keepAwake,
        'volumeKeys': volumeKeys,
      });
    } on PlatformException catch (error) {
      debugPrint('Reader device controls unavailable: $error');
    }
  }
}
