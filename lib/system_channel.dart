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

  /// Maps the stream onto the 50Hz or 60Hz television family, then asks the
  /// Android host for that exact refresh rate. Returns whether it was found.
  static Future<bool> matchFrameRate(double fps) async {
    if (!isSupported()) return false;
    final refreshRate = preferredRefreshRate(fps);
    if (refreshRate == null) return false;
    try {
      final matched = await channel.invokeMethod<bool>('matchFrameRate', {
        'refreshRate': refreshRate,
      });
      return matched ?? false;
    } catch (_) {
      // An older device without mode switching is not a failure worth
      // reporting: playback is unaffected.
      return false;
    }
  }

  /// Asks the host what frame rate [url] is encoded at, or null when it cannot
  /// be worked out. The Android player reports no frame rate of its own, so the
  /// host reads it from the stream's own container.
  static Future<double?> streamFrameRate(
    String url,
    Map<String, String> headers,
  ) async {
    if (!isSupported()) return null;
    try {
      final fps = await channel
          .invokeMethod<double>('streamFrameRate', {
            'url': url,
            'headers': headers,
          })
          // A provider that refuses a second connection can leave the read
          // hanging, and something is waiting on the answer to fall back on.
          .timeout(const Duration(seconds: 12), onTimeout: () => null);
      // A stream that reports nothing believable leaves the display alone.
      if (fps == null || fps <= 1 || fps > 480) return null;
      return fps;
    } catch (_) {
      return null;
    }
  }

  /// Keeps playback in the television-friendly 50Hz or 60Hz families. Film
  /// rates around 24fps deliberately use 60Hz instead of switching to 24Hz.
  static double? preferredRefreshRate(double fps) {
    bool near(double target) => (fps - target).abs() <= 0.2;
    if (near(25) || near(50)) return 50;
    if (near(23.976) ||
        near(24) ||
        near(29.97) ||
        near(30) ||
        near(59.94) ||
        near(60)) {
      return 60;
    }
    return null;
  }

  /// Holds the screen awake, so a television's own sleep timer does not cut
  /// in part-way through something being watched.
  static Future<void> keepScreenOn(bool on) async {
    if (!isSupported()) return;
    try {
      await channel.invokeMethod<bool>('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  /// Hands the refresh rate back to the system when playback ends.
  static Future<void> clearFrameRate() async {
    if (!isSupported()) return;
    try {
      await channel.invokeMethod<bool>('clearFrameRate');
    } catch (_) {}
  }

  /// Where the downloaded archive should be written before it is unpacked.
  static Future<String?> updateArchivePath() async {
    if (!isSupported()) return null;
    return channel.invokeMethod<String>('updateArchivePath');
  }

  /// Unpacks a downloaded release archive, returning the package inside it.
  /// Releases are published zipped because an APK's largest parts — the native
  /// libraries — are stored uncompressed inside it.
  static Future<String?> unpackUpdate(String archivePath) async {
    if (!isSupported()) return null;
    return channel.invokeMethod<String>('unpackUpdate', {'path': archivePath});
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
