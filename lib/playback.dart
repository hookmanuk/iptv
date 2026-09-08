import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'channel.dart';
import 'system_channel.dart';

class Playback extends StatefulWidget {
  const Playback({
    super.key,
    required this.channel,
    this.startupGrace,
    this.startAt,
    this.onProgress,
    this.retryToken = 0,
    this.onErrorChanged,
  });
  final Channel channel;

  /// Changing this reopens the stream. It lets the screen around the player
  /// offer retry to a remote, which cannot reach the button on the overlay.
  final int retryToken;

  /// Reports whether the failure overlay is showing.
  final ValueChanged<bool>? onErrorChanged;

  /// How long a stream may take to produce its first frame before a reported
  /// error is treated as a real failure. Overridable for tests.
  final Duration? startupGrace;

  /// Where to pick up a part-watched film or episode.
  final Duration? startAt;

  /// Reports playback position periodically and once more on the way out, so
  /// the library knows how far through the viewer got.
  final void Function(Duration position, Duration duration)? onProgress;

  @override
  State<Playback> createState() => _PlaybackState();
}

class _PlaybackState extends State<Playback> {
  /// A slow device — a TV stick especially — can take many seconds to open a
  /// stream, and the player reports recoverable errors while it negotiates.
  /// Errors are only surfaced once this has elapsed without playback starting.
  static const _defaultGrace = Duration(seconds: 15);

  late final Player _player;
  late final VideoController _controller;
  final _subscriptions = <StreamSubscription<Object?>>[];
  Timer? _graceTimer;

  /// Set once the stream has demonstrably played: a reported error after this
  /// is a hiccup, not a failure to open.
  bool _started = false;
  bool _buffered = false;
  String? _pendingError;
  String? _error;

  /// Position is reported at most this often while playing.
  static const _reportEvery = Duration(seconds: 5);
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  DateTime _lastReport = DateTime.fromMillisecondsSinceEpoch(0);

  /// Held until the stream reports a duration, because seeking before the
  /// media has loaded is unreliable.
  Duration? _pendingSeek;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(
      _player,
      // Decode on the CPU for consistent output across Android hardware and
      // drivers. Rendering still uses the GPU-backed video surface.
      configuration: const VideoControllerConfiguration(hwdec: 'no'),
    );
    _subscriptions.addAll([
      _player.stream.error.listen((_) => _reportError()),
      _player.stream.position.listen((position) {
        if (position > Duration.zero) _markStarted();
        _position = position;
        final now = DateTime.now();
        if (now.difference(_lastReport) >= _reportEvery) {
          _lastReport = now;
          _publishProgress();
        }
      }),
      _player.stream.duration.listen((duration) {
        _duration = duration;
        final seek = _pendingSeek;
        // Seeking is only reliable once the media has reported its length.
        if (seek != null && duration > Duration.zero) {
          _pendingSeek = null;
          if (seek < duration) unawaited(_player.seek(seek));
        }
      }),
      _player.stream.videoParams.listen((params) {
        if (params.w != null && params.h != null) _markStarted();
      }),
      // Buffering that has finished means data arrived and playback ran, which
      // some live streams show before they report a position.
      _player.stream.buffering.listen((buffering) {
        if (buffering) {
          _buffered = true;
        } else if (_buffered) {
          _markStarted();
        }
      }),
    ]);
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant Playback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel.url != widget.channel.url ||
        oldWidget.channel.headers != widget.channel.headers ||
        oldWidget.retryToken != widget.retryToken) {
      unawaited(_open());
    }
  }

  /// Shows or clears the failure overlay, telling the screen around the player
  /// so it can keep its controls up and route a retry press here.
  void _setError(String? message) {
    if (_error == message || !mounted) return;
    setState(() => _error = message);
    final report = widget.onErrorChanged;
    if (report == null) return;
    // Deferred because this can run while the tree is still building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) report(message != null);
    });
  }

  void _markStarted() {
    if (_started) return;
    _started = true;
    _pendingError = null;
    _graceTimer?.cancel();
    _setError(null);
    unawaited(_matchDisplayFrameRate());
  }

  /// Reads the stream's frame rate from the player and asks the display to
  /// match it. Only the native player exposes this, and only Android acts on
  /// it, so both are treated as ordinary absences rather than errors.
  Future<void> _matchDisplayFrameRate() async {
    final platform = _player.platform;
    if (platform is! NativePlayer || !SystemChannel.isSupported()) return;
    try {
      final reported = await platform.getProperty('container-fps');
      final fps = double.tryParse(reported.trim());
      // A container that reports nothing useful leaves the display alone.
      if (fps == null || fps <= 1 || fps > 480) return;
      await SystemChannel.matchFrameRate(fps);
    } catch (_) {}
  }

  /// Records a failure without showing it yet. Only if the grace period ends
  /// with nothing playing is it treated as a genuine failure.
  void _reportError([String? message]) {
    if (_started || !mounted) return;
    _pendingError =
        message ??
        'This stream could not be played. Check the source or try again.';
    _graceTimer ??= Timer(widget.startupGrace ?? _defaultGrace, () {
      if (!mounted || _started || _pendingError == null) return;
      _setError(_pendingError);
    });
  }

  void _publishProgress() {
    if (_duration > Duration.zero && _position > Duration.zero) {
      widget.onProgress?.call(_position, _duration);
    }
  }

  Future<void> _open() async {
    _graceTimer?.cancel();
    _graceTimer = null;
    _started = false;
    _buffered = false;
    _pendingSeek = widget.startAt;
    _position = Duration.zero;
    _duration = Duration.zero;
    _pendingError = null;
    _setError(null);
    try {
      await _player.open(
        Media(widget.channel.url, httpHeaders: widget.channel.headers),
      );
    } catch (_) {
      _reportError('Unable to open this stream.');
    }
  }

  @override
  void dispose() {
    // Capture where the viewer actually stopped.
    _publishProgress();
    // The menus are drawn at whatever rate the display prefers.
    unawaited(SystemChannel.clearFrameRate());
    _graceTimer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: [
        // Video shows its own buffering indicator while a stream opens.
        Video(controller: _controller),
        if (_error != null)
          ColoredBox(
            color: const Color(0xE610151D),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.signal_wifi_connected_no_internet_4,
                      size: 32,
                    ),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      autofocus: true,
                      onPressed: _open,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
