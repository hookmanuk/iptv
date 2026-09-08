import 'dart:io';
import 'package:flutter/services.dart';

/// The Android host: display refresh rate, and handing an update package to
/// the system installer. Every call is a no-op elsewhere, so callers need no
/// platform checks of their own.
class SystemChannel {
  const SystemChannel._();

  static const channel = MethodChannel('iptv/system');

  /// Overridable so tests can pretend to be on Android.
  static bool Function() isSupported = () => Platform.isAndroid;

  /// Asks the display for a refresh rate the stream divides into cleanly —
  /// 50Hz for 50fps, 24Hz for 23.976fps — which is what Fire TV's frame rate
  /// matching needs an app to do. Returns whether a mode was found.
  static Future<bool> matchFrameRate(double fps) async {
    if (!isSupported()) return false;
    try {
      final matched = await channel.invokeMethod<bool>('matchFrameRate', {
        'fps': fps,
      });
      return matched ?? false;
    } catch (_) {
      // An older device without mode switching is not a failure worth
      // reporting: playback is unaffected.
      return false;
    }
  }

  /// Hands the refresh rate back to the system when playback ends.
  static Future<void> clearFrameRate() async {
    if (!isSupported()) return;
    try {
      await channel.invokeMethod<bool>('clearFrameRate');
    } catch (_) {}
  }

  /// Where the update package should be written so the installer can read it.
  static Future<String?> updateFilePath() async {
    if (!isSupported()) return null;
    return channel.invokeMethod<String>('updateFilePath');
  }

  /// Opens the system installer for a downloaded package. The user confirms
  /// the install; nothing happens silently.
  static Future<bool> installUpdate(String path) async {
    if (!isSupported()) return false;
    final started = await channel.invokeMethod<bool>('installUpdate', {
      'path': path,
    });
    return started ?? false;
  }
}
