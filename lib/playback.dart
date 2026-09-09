import 'dart:async';
import 'dart:io';
import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'channel.dart';
import 'system_channel.dart';

/// Commands and observable state shared by the fullscreen controls and the
/// native player. It also keeps injected test players independent of media_kit.
class PlaybackController extends ChangeNotifier {
  Future<void> Function()? _togglePlayback;
  Future<void> Function(Duration delta)? _seekBy;
  Future<void> Function()? _toggleSubtitles;

  bool playing = true;
  bool subtitlesEnabled = false;
  bool hasSubtitles = false;

  /// What the display was matched to, such as `50fps · 50Hz`, or null when
  /// nothing was changed. Shown in the controls so the match can be seen to
  /// have happened on a television.
  String? displayMatch;

  Future<void> playOrPause() => _togglePlayback?.call() ?? Future.value();
  Future<void> seekBy(Duration delta) => _seekBy?.call(delta) ?? Future.value();
  Future<void> toggleSubtitles() => _toggleSubtitles?.call() ?? Future.value();

  void bind({
    required Future<void> Function() togglePlayback,
    required Future<void> Function(Duration delta) seekBy,
    required Future<void> Function() toggleSubtitles,
  }) {
    _togglePlayback = togglePlayback;
    _seekBy = seekBy;
    _toggleSubtitles = toggleSubtitles;
  }

  void update({bool? isPlaying, bool? subtitlesOn, bool? subtitlesAvailable}) {
    final nextPlaying = isPlaying ?? playing;
    final nextSubtitles = subtitlesOn ?? subtitlesEnabled;
    final nextAvailable = subtitlesAvailable ?? hasSubtitles;
    if (nextPlaying == playing &&
        nextSubtitles == subtitlesEnabled &&
        nextAvailable == hasSubtitles) {
      return;
    }
    playing = nextPlaying;
    subtitlesEnabled = nextSubtitles;
    hasSubtitles = nextAvailable;
    notifyListeners();
  }

  void reportDisplayMatch(String? summary) {
    if (displayMatch == summary) return;
    displayMatch = summary;
    notifyListeners();
  }

  void unbind() {
    _togglePlayback = null;
    _seekBy = null;
    _toggleSubtitles = null;
  }
}

class Playback extends StatefulWidget {
  const Playback({
    super.key,
    required this.channel,
    this.startupGrace,
    this.startAt,
    this.onProgress,
    this.retryToken = 0,
    this.onErrorChanged,
    this.controller,
    this.matchDisplay,
  });
  final Channel channel;

  /// Changing this reopens the stream. It lets the screen around the player
  /// offer retry to a remote, which cannot reach the button on the overlay.
  final int retryToken;

  /// Reports whether the failure overlay is showing.
  final ValueChanged<bool>? onErrorChanged;
  final PlaybackController? controller;

  /// How long a stream may take to produce its first frame before a reported
  /// error is treated as a real failure. Overridable for tests.
  final Duration? startupGrace;

  /// Where to pick up a part-watched film or episode.
  final Duration? startAt;

  /// Called once the stream is demonstrably playing, with the frame rate the
  /// player itself could read — null where it cannot read one, as Media3
  /// cannot. What the display should do about it is decided by the screen
  /// around the player, which knows the viewer's own choice for this stream.
  final Future<void> Function(double? playerFrameRate)? matchDisplay;

  /// Reports playback position periodically and once more on the way out, so
  /// the library knows how far through the viewer got.
  final void Function(Duration position, Duration duration)? onProgress;

  @override
  // ignore: no_logic_in_create_state
  State<Playback> createState() => _createPlaybackState();
}

// Android and desktop intentionally use different native playback engines.
State<Playback> _createPlaybackState() =>
    Platform.isAndroid ? _AndroidPlaybackState() : _PlaybackState();

int _nextNativePlayerId = 1;

/// Android playback uses the platform Media3 pipeline. Unlike libmpv's
/// Android backend, this delegates video, Dolby audio and embedded subtitle
/// tracks to the same media stack used by native Fire TV applications.
class _AndroidPlaybackState extends State<Playback> {
  static const _defaultGrace = Duration(seconds: 15);
  static const _reportEvery = Duration(seconds: 5);

  late final NativeVideoPlayerController _player;
  final _subscriptions = <StreamSubscription<Object?>>[];
  List<NativeVideoPlayerSubtitleTrack> _subtitleTracks = const [];
  Timer? _graceTimer;
  String? _pendingError;
  String? _error;
  bool _started = false;
  bool _buffered = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  DateTime _lastReport = DateTime.fromMillisecondsSinceEpoch(0);
  int _openGeneration = 0;

  /// Media3 draws nothing until its first frame, and a stream on a TV stick
  /// can take several seconds to reach one. Without this the screen is simply
  /// black, which reads as a failure rather than as work in progress.
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _player = NativeVideoPlayerController(
      id: _nextNativePlayerId++,
      autoPlay: true,
      allowsPictureInPicture: false,
      canStartPictureInPictureAutomatically: false,
      lockToLandscape: false,
      showNativeControls: false,
    );
    _player.addActivityListener(_onActivity);
    _player.addControlListener(_onControl);
    _subscriptions.addAll([
      _player.positionStream.listen((position) {
        if (position > Duration.zero) _markStarted();
        _position = position;
        final now = DateTime.now();
        if (now.difference(_lastReport) >= _reportEvery) {
          _lastReport = now;
          _publishProgress();
        }
      }),
      _player.durationStream.listen((duration) => _duration = duration),
    ]);
    _bindController();
    unawaited(_open());
  }

  void _bindController() => widget.controller?.bind(
    togglePlayback: _togglePlayback,
    seekBy: _seekBy,
    toggleSubtitles: _toggleSubtitles,
  );

  @override
  void didUpdateWidget(covariant Playback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.unbind();
      _bindController();
    }
    if (oldWidget.channel.url != widget.channel.url ||
        oldWidget.channel.headers != widget.channel.headers ||
        oldWidget.retryToken != widget.retryToken) {
      unawaited(_open());
    }
  }

  void _onActivity(PlayerActivityEvent event) {
    switch (event.state) {
      case PlayerActivityState.playing:
        widget.controller?.update(isPlaying: true);
        _markStarted();
        _setLoading(false);
      case PlayerActivityState.paused:
      case PlayerActivityState.completed:
      case PlayerActivityState.stopped:
        widget.controller?.update(isPlaying: false);
      case PlayerActivityState.buffering:
        _buffered = true;
        _setLoading(true);
      case PlayerActivityState.loaded:
        if (_buffered) _markStarted();
        unawaited(_refreshSubtitles());
      case PlayerActivityState.error:
        _reportError(
          'This stream could not be played. Check the source or try again.',
        );
      case PlayerActivityState.idle:
      case PlayerActivityState.initializing:
      case PlayerActivityState.initialized:
      case PlayerActivityState.loading:
        break;
    }
  }

  void _onControl(PlayerControlEvent event) {
    if (event.state == PlayerControlState.subtitleTrackChanged) {
      unawaited(_refreshSubtitles());
    }
  }

  Future<void> _refreshSubtitles() async {
    try {
      final tracks = await _player.getAvailableSubtitleTracks();
      if (!mounted) return;
      _subtitleTracks = tracks.where((track) => !track.isOff).toList();
      widget.controller?.update(
        subtitlesAvailable: _subtitleTracks.isNotEmpty,
        subtitlesOn: tracks.any((track) => track.isSelected && !track.isOff),
      );
    } catch (_) {
      // Track discovery may race a live manifest refresh. A later player event
      // retries it without interrupting playback.
    }
  }

  void _setError(String? message) {
    if (_error == message || !mounted) return;
    setState(() => _error = message);
    // A stream that has failed is not still opening, so the spinner goes with
    // the picture rather than sitting over the failure message.
    if (message != null) _setLoading(false);
    final report = widget.onErrorChanged;
    if (report == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) report(message != null);
    });
  }

  void _setLoading(bool loading) {
    if (_loading == loading || !mounted) return;
    setState(() => _loading = loading);
  }

  void _markStarted() {
    if (_started) return;
    _started = true;
    _pendingError = null;
    _graceTimer?.cancel();
    _setError(null);
    _setLoading(false);
    // Media3 reports no frame rate of its own, so there is nothing to pass on.
    unawaited(widget.matchDisplay?.call(null));
  }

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

  Future<void> _togglePlayback() => _player.activityState.isPlaying
      ? _player.pause()
      : _player.play();

  Future<void> _seekBy(Duration delta) async {
    var target = _position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (_duration > Duration.zero && target > _duration) target = _duration;
    await _player.seekTo(target);
  }

  Future<void> _toggleSubtitles() async {
    await _refreshSubtitles();
    if (widget.controller?.subtitlesEnabled ?? false) {
      await _player.setSubtitleTrack(NativeVideoPlayerSubtitleTrack.off());
      widget.controller?.update(subtitlesOn: false);
    } else if (_subtitleTracks.isNotEmpty) {
      await _player.setSubtitleTrack(_subtitleTracks.first);
      widget.controller?.update(subtitlesOn: true);
    }
  }

  Future<void> _open() async {
    final generation = ++_openGeneration;
    _graceTimer?.cancel();
    _graceTimer = null;
    _started = false;
    _buffered = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _pendingError = null;
    _subtitleTracks = const [];
    _setLoading(true);
    widget.controller?.update(
      isPlaying: true,
      subtitlesOn: false,
      subtitlesAvailable: false,
    );
    widget.controller?.reportDisplayMatch(null);
    _setError(null);
    try {
      await _player.initialize();
      if (!mounted || generation != _openGeneration) return;
      await _player.load(
        url: widget.channel.url,
        headers: widget.channel.headers,
        startAt: widget.startAt,
        force: true,
      );
      if (!mounted || generation != _openGeneration) return;
      await _player.setSubtitleTrack(NativeVideoPlayerSubtitleTrack.off());
      await _refreshSubtitles();
    } catch (_) {
      _reportError('Unable to open this stream.');
    }
  }

  @override
  void dispose() {
    _publishProgress();
    // The menus are drawn at whatever rate the display prefers.
    unawaited(SystemChannel.clearFrameRate());
    _graceTimer?.cancel();
    _openGeneration++;
    widget.controller?.unbind();
    _player.removeActivityListener(_onActivity);
    _player.removeControlListener(_onControl);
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
        // The native view hit-tests opaquely and claims touches eagerly, so
        // a tap on the picture never reached the app's controls. Nothing on
        // the video surface itself is tappable, so it stays out of hit
        // testing and taps fall through to the player's overlay.
        IgnorePointer(child: NativeVideoPlayer(controller: _player)),
        if (_loading && _error == null) const _OpeningIndicator(),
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
                    TextButton.icon(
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

/// Shown while a stream is opening or rebuffering. Media3 gives no indicator
/// of its own, so a slow stream would otherwise look like a dead screen.
class _OpeningIndicator extends StatelessWidget {
  const _OpeningIndicator();

  @override
  Widget build(BuildContext context) => const Center(
    child: SizedBox(
      width: 48,
      height: 48,
      child: CircularProgressIndicator(strokeWidth: 3),
    ),
  );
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
  int _openGeneration = 0;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    widget.controller?.bind(
      togglePlayback: _player.playOrPause,
      seekBy: _seekBy,
      toggleSubtitles: _toggleSubtitles,
    );
    _subscriptions.addAll([
      _player.stream.playing.listen(
        (playing) => widget.controller?.update(isPlaying: playing),
      ),
      _player.stream.tracks.listen((tracks) {
        final available = tracks.subtitle
            .where((track) => track.id != 'auto' && track.id != 'no')
            .toList();
        widget.controller?.update(subtitlesAvailable: available.isNotEmpty);
      }),
      _player.stream.track.listen(
        (track) => widget.controller?.update(
          subtitlesOn: track.subtitle.id != 'no' && track.subtitle.id != 'auto',
        ),
      ),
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
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.unbind();
      widget.controller?.bind(
        togglePlayback: _player.playOrPause,
        seekBy: _seekBy,
        toggleSubtitles: _toggleSubtitles,
      );
    }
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
    unawaited(_reportPlayerFrameRate());
  }

  /// Passes on the stream's frame rate as the player sees it. Only the native
  /// player exposes this, which is an ordinary absence rather than an error.
  Future<void> _reportPlayerFrameRate() async {
    double? fps;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        final reported = await platform.getProperty('container-fps');
        final value = double.tryParse(reported.trim());
        // A container that reports nothing useful says nothing.
        if (value != null && value > 1 && value <= 480) fps = value;
      } catch (_) {}
    }
    if (mounted) await widget.matchDisplay?.call(fps);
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

  Future<void> _seekBy(Duration delta) async {
    var target = _position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (_duration > Duration.zero && target > _duration) target = _duration;
    await _player.seek(target);
  }

  Future<void> _toggleSubtitles() async {
    final tracks = _player.state.tracks.subtitle
        .where((track) => track.id != 'auto' && track.id != 'no')
        .toList();
    if (widget.controller?.subtitlesEnabled ?? false) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
    } else if (tracks.isNotEmpty) {
      await _player.setSubtitleTrack(tracks.first);
    }
  }

  Future<void> _open() async {
    final generation = ++_openGeneration;
    _graceTimer?.cancel();
    _graceTimer = null;
    _started = false;
    _buffered = false;
    _pendingSeek = widget.startAt;
    _position = Duration.zero;
    _duration = Duration.zero;
    _pendingError = null;
    widget.controller?.update(
      isPlaying: true,
      subtitlesOn: false,
      subtitlesAvailable: false,
    );
    _setError(null);
    try {
      // A retry is a genuinely new request, not another open layered over the
      // failed one.
      await _player.stop();
      if (!mounted || generation != _openGeneration) return;
      await _player.open(
        Media(widget.channel.url, httpHeaders: widget.channel.headers),
      );
      if (!mounted || generation != _openGeneration) return;
      // Providers often mark a subtitle track as default. Keep captions off
      // until the viewer explicitly enables them.
      await _player.setSubtitleTrack(SubtitleTrack.no());
      widget.controller?.update(subtitlesOn: false);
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
    _openGeneration++;
    widget.controller?.unbind();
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
                    TextButton.icon(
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
