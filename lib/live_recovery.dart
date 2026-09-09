import 'dart:async';

/// Watches actual progress, since a native player can report playing while
/// frozen. User pauses and stream changes must stop the watch explicitly.
class LiveRecovery {
  LiveRecovery({required this.play, required this.reconnect});

  final Future<void> Function() play;
  final Future<void> Function() reconnect;
  Timer? _resumeTimer;
  Timer? _reconnectTimer;
  bool _enabled = false;
  bool _busy = false;
  int _generation = 0;

  void start() {
    stop();
    _enabled = true;
  }

  /// Repeated identical timestamps must not count as progress.
  void progress() {
    if (!_enabled) return;
    _resumeTimer?.cancel();
    _reconnectTimer?.cancel();
    _resumeTimer = null;
    _reconnectTimer = null;
    stalled();
  }

  void stalled() {
    if (!_enabled) return;
    _resumeTimer ??= Timer(const Duration(seconds: 5), () => _run(play));
    _reconnectTimer ??= Timer(
      const Duration(seconds: 20),
      () => _run(reconnect),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!_enabled) return;
    if (_busy) {
      // Native commands can finish slowly. Defer the reconnect rather than
      // losing it or opening a second request over the pending command.
      _reconnectTimer = Timer(const Duration(seconds: 1), () => _run(action));
      return;
    }
    final generation = _generation;
    _busy = true;
    try {
      await action();
    } catch (_) {
      // A failed Play still gets the reconnect scheduled above.
    } finally {
      if (generation == _generation) _busy = false;
    }
  }

  void stop() {
    _enabled = false;
    _generation++;
    _busy = false;
    _resumeTimer?.cancel();
    _reconnectTimer?.cancel();
    _resumeTimer = null;
    _reconnectTimer = null;
  }
}
