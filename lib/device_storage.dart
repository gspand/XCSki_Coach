import 'package:flutter/services.dart';

/// Freier Speicher auf dem Gerät (iOS, macOS), für die Prüfung vor dem
/// Sichern und Einlesen großer Archive. null, wo die Plattform ihn nicht
/// meldet; dann zeigt erst ein voller Speicher den Fehler, und die
/// Teildateien werden weggeräumt.
abstract final class DeviceStorage {
  static const _channel = MethodChannel('at.skybase.xcski/storage');

  static Future<int?> freeBytes() async {
    try {
      return await _channel.invokeMethod<int>('freeBytes');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
