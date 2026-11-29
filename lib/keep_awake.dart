import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the screen on while long imports run, so the phone does not lock
/// and suspend the app in the middle of loading years of Garmin data.
///
/// Counted: the screen may lock again once the last import has ended,
/// whether it finished, failed or was stopped.
abstract final class KeepAwake {
  static const _channel = MethodChannel('at.skybase.xcski/awake');
  static int _holders = 0;

  /// Native call; replaceable in tests.
  @visibleForTesting
  static Future<void> Function(bool on) platform = (on) =>
      _channel.invokeMethod<void>('set', on);

  static bool get active => _holders > 0;

  /// Runs [work] with the screen kept on.
  static Future<T> during<T>(Future<T> Function() work) async {
    if (_holders++ == 0) await _set(true);
    try {
      return await work();
    } finally {
      if (--_holders == 0) await _set(false);
    }
  }

  static Future<void> _set(bool on) async {
    try {
      await platform(on);
    } on MissingPluginException {
      // Desktop and widget tests: nothing to keep awake.
    } on PlatformException {
      // Never let the screen setting end an import.
    }
  }
}
