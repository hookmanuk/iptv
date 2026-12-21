import 'dart:io';
import 'package:flutter/services.dart';

/// What came of handing a downloaded package to the system installer.
enum InstallOutcome {
  /// The installer is on screen, waiting for the viewer to confirm.
  started,

  /// This app may not install packages yet. The setting that grants it has
  /// been opened, and the install can be tried again on the way back.
  permissionNeeded,

  /// Nothing on this device would open the package.
  failed,
}

/// The Android host: display refresh rate, and handing an update package to
/// the system installer. Every call is a no-op elsewhere, so callers need no
/// platform checks of their own.
class SystemChannel {
  const SystemChannel._();

  static const channel = MethodChannel('iptv/system');

  /// Overridable so tests can pretend to be on Android.
  static bool Function() isSupported = () => Platform.isAndroid;

  /// Whether this is a desktop, kept to a mouse's compact cards until the
  /// keyboard's arrows are used. Overridable so tests can be a television.
  static bool Function() isDesktop = () =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Whether the viewer is holding this device rather than pointing a remote
  /// at it: a phone or tablet, as against a television box or a desktop with a
  /// mouse. Touch has no hover, so a list row there has to show its details
  /// before it plays; asked of the host once and remembered.
  ///
  /// Overridable so tests can pretend either way.
  static Future<bool> Function() isHandheld = _isHandheld;

  static Future<bool>? _handheld;

  static Future<bool> _isHandheld() =>
      _handheld ??= _askHost().catchError((Object _) => false);

  static Future<bool> _askHost() async {
    if (Platform.isIOS) return true;
    if (!Platform.isAndroid) return false;
    final television = await channel.invokeMethod<bool>('isTelevision');
    // An older build of the host that does not answer is assumed to be the
    // television the app started life on.
    return television == false;
  }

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

  /// The refresh rates the display offers at its current resolution, which is
  /// what the viewer is offered to choose from. Empty where the host cannot
  /// switch modes at all.
  static Future<List<double>> displayRefreshRates() async {
    if (!isSupported()) return const [];
    try {
      final rates = await channel.invokeListMethod<double>(
        'displayRefreshRates',
      );
      return rates ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// Asks for a refresh rate outright, rather than mapping a frame rate onto a
  /// television family first. Used for a rate the viewer picked themselves.
  static Future<bool> setRefreshRate(double refreshRate) async {
    if (!isSupported()) return false;
    try {
      final matched = await channel.invokeMethod<bool>('matchFrameRate', {
        'refreshRate': refreshRate,
      });
      return matched ?? false;
    } catch (_) {
      return false;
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

  /// Whether this app may hand a package to the system installer yet.
  ///
  /// Android refuses until the viewer has allowed this app to install unknown
  /// apps, and asking beforehand is what keeps installing an update to the
  /// single press it should be. A host too old to answer is taken as allowed:
  /// the installer itself reports what it finds either way.
  ///
  /// Overridable so tests can answer either way.
  static Future<bool> Function() canInstallUpdates = _canInstallUpdates;

  /// Opens the per-app "install unknown apps" screen. Overridable for tests.
  static Future<void> Function() requestInstallPermission =
      _requestInstallPermission;

  static Future<bool> _canInstallUpdates() async {
    if (!isSupported()) return true;
    try {
      return await channel.invokeMethod<bool>('canInstallUpdates') ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> _requestInstallPermission() async {
    if (!isSupported()) return;
    try {
      await channel.invokeMethod<void>('requestInstallPermission');
    } catch (_) {
      // A host without that screen leaves the viewer their own settings app,
      // which is beyond what can be opened for them.
    }
  }

  /// Opens the system installer for a downloaded package. The user confirms
  /// the install; nothing happens silently. Where the host is not allowed to
  /// install packages, it opens that setting instead and says so, so the
  /// caller can install as soon as the viewer comes back rather than making
  /// them ask again.
  static Future<InstallOutcome> installUpdate(String path) async {
    if (!isSupported()) return InstallOutcome.failed;
    final outcome = await channel.invokeMethod<String>('installUpdate', {
      'path': path,
    });
    return switch (outcome) {
      'started' => InstallOutcome.started,
      'permission' => InstallOutcome.permissionNeeded,
      // 'missing' and 'failed' both leave the viewer with nothing installed,
      // and an older host that answers with neither is no different.
      _ => InstallOutcome.failed,
    };
  }
}
