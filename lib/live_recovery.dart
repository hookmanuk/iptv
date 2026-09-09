import 'dart:async';

/// Gets a stalled live stream going again without turning into a restart loop.
///
/// A stall opens an *episode*: Play is tried first, and only if that fails to
/// bring the stream back is it reopened, once. An episode ends the moment the
/// stream is seen to be alive — a fresh timestamp, or the player reporting it
/// is playing — and nothing is armed again until something stalls afresh, so
/// an ordinary rebuffer costs one recovery rather than one every twenty
/// seconds.
///
/// A player that reports playing while frozen is still caught, but only where
/// there is evidence to catch it with: the freeze watch is armed from real
/// timestamp progress, so a stream that never reports a position is trusted
/// rather than reopened on a timer. User pauses and stream changes must stop
/// the watch explicitly.
class LiveRecovery {
  LiveRecovery({
    required this.play,
    required this.reconnect,
    this.resumeAfter = const Duration(seconds: 5),
    this.reconnectAfter = const Duration(seconds: 20),
    this.freezeAfter = const Duration(seconds: 15),
    this.reconnectCooldown = const Duration(seconds: 90),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final Future<void> Function() play;
  final Future<void> Function() reconnect;

  /// How long a stall runs before Play is tried.
  final Duration resumeAfter;

  /// How long a stall runs before the stream is reopened.
  final Duration reconnectAfter;

  /// How long timestamps may stand still, once they have been seen to move,
  /// before the stream counts as frozen.
  final Duration freezeAfter;

  /// The least time between two reopenings. A stream that keeps stalling is
  /// left to rebuffer rather than being torn down again and again.
  final Duration reconnectCooldown;

  final DateTime Function() _now;

  Timer? _resumeTimer;
  Timer? _reconnectTimer;
  Timer? _freezeTimer;
  bool _enabled = false;
  bool _busy = false;
  bool _recovering = false;
  bool _sawProgress = false;
  DateTime? _lastReconnect;
  int _generation = 0;

  void start() {
    stop();
    _enabled = true;
  }

  /// Repeated identical timestamps must not count as progress.
  void progress() {
    if (!_enabled) return;
    _sawProgress = true;
    _endEpisode();
    _armFreezeWatch();
  }

  /// The player says it is running. That ends a recovery episode, because the
  /// stall it was opened for is over.
  void playing() {
    if (!_enabled) return;
    _endEpisode();
    _armFreezeWatch();
  }

  /// Something went wrong: buffering, an unexpected pause, a hiccup after
  /// playback had started. Opens an episode, or leaves the running one alone.
  void stalled() {
    if (!_enabled || _recovering) return;
    _recovering = true;
    _freezeTimer?.cancel();
    _freezeTimer = null;
    _resumeTimer = Timer(resumeAfter, () => _run(play, isReconnect: false));
    _armReconnect(reconnectAfter);
  }

  /// Only meaningful once timestamps have been seen to move; a stream that
  /// reports none is taken at its word rather than reopened on a timer.
  void _armFreezeWatch() {
    if (!_sawProgress) return;
    _freezeTimer?.cancel();
    _freezeTimer = Timer(freezeAfter, stalled);
  }

  void _armReconnect(Duration delay) {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () => _run(reconnect, isReconnect: true));
  }

  /// Ends the episode. Recovery stays enabled; it simply has nothing pending.
  void _endEpisode() {
    _recovering = false;
    _resumeTimer?.cancel();
    _resumeTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  Future<void> _run(
    Future<void> Function() action, {
    required bool isReconnect,
  }) async {
    if (!_enabled) return;
    if (isReconnect) {
      final last = _lastReconnect;
      final since = last == null ? null : _now().difference(last);
      if (since != null && since < reconnectCooldown) {
        // Reopening again this soon would only restart the stall. Wait out
        // the rest of the cooldown and let it rebuffer.
        _armReconnect(reconnectCooldown - since);
        return;
      }
    }
    if (_busy) {
      // Native commands can finish slowly. Defer rather than losing the
      // recovery or opening a second request over the pending command.
      if (isReconnect) {
        _armReconnect(const Duration(seconds: 1));
      } else {
        _resumeTimer = Timer(
          const Duration(seconds: 1),
          () => _run(action, isReconnect: false),
        );
      }
      return;
    }
    if (isReconnect) {
      _lastReconnect = _now();
      // The reopened stream gets a clean slate: its own events decide whether
      // anything more is needed.
      _endEpisode();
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
    _sawProgress = false;
    // The last reopening is deliberately kept: a reopen runs through the
    // screen's own stop/start, and the cooldown must survive that or it would
    // never hold anything back.
    _freezeTimer?.cancel();
    _freezeTimer = null;
    _endEpisode();
  }
}
