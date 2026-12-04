import 'dart:async';
import 'dart:io';
import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'channel.dart';
import 'live_recovery.dart';
import 'subtitle_preferences.dart';
import 'system_channel.dart';

@immutable
class PlaybackSubtitleTrack {
  const PlaybackSubtitleTrack({
    required this.id,
    required this.language,
    required this.name,
    required this.selected,
  });

  final String id;
  final String language;
  final String name;
  final bool selected;

  String get label => name.trim().isNotEmpty
      ? name
      : language.trim().isNotEmpty
      ? language
      : 'Subtitles';
}

/// Commands and observable state shared by the fullscreen controls and the
/// native player. It also keeps injected test players independent of media_kit.
class PlaybackController extends ChangeNotifier {
  Future<void> Function()? _togglePlayback;
  Future<void> Function(Duration delta)? _seekBy;
  Future<void> Function(Duration target)? _seekTo;
  Future<void> Function()? _toggleSubtitles;
  Future<void> Function(String? id)? _selectSubtitle;
  Future<void> Function(double textScale, double verticalPosition)?
  _setSubtitleAppearance;

  bool playing = true;
  bool subtitlesEnabled = false;
  bool hasSubtitles = false;
  List<PlaybackSubtitleTrack> subtitleTracks = const [];
  String? selectedSubtitleId;

  /// Where the stream has reached and how long it runs, for the bar over the
  /// controls. A live stream reports no duration, and the bar stays away.
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  /// What the display was matched to, such as `50fps · 50Hz`, or null when
  /// nothing was changed. Shown in the controls so the match can be seen to
  /// have happened on a television.
  String? displayMatch;

  Future<void> playOrPause() => _togglePlayback?.call() ?? Future.value();
  Future<void> seekBy(Duration delta) => _seekBy?.call(delta) ?? Future.value();

  /// Jumps to a point in the stream, which is what dragging the progress bar
  /// asks for. A player binding no absolute seek is moved by the distance from
  /// where it last said it was.
  Future<void> seekTo(Duration target) =>
      _seekTo?.call(target) ?? seekBy(target - position);
  Future<void> toggleSubtitles() => _toggleSubtitles?.call() ?? Future.value();
  Future<void> selectSubtitle(String? id) =>
      _selectSubtitle?.call(id) ?? Future.value();
  Future<void> setSubtitleAppearance({
    required double textScale,
    required double verticalPosition,
  }) =>
      _setSubtitleAppearance?.call(textScale, verticalPosition) ??
      Future.value();

  void bind({
    required Future<void> Function() togglePlayback,
    required Future<void> Function(Duration delta) seekBy,
    required Future<void> Function() toggleSubtitles,
    Future<void> Function(Duration target)? seekTo,
    Future<void> Function(String? id)? selectSubtitle,
    Future<void> Function(double textScale, double verticalPosition)?
    setSubtitleAppearance,
  }) {
    _togglePlayback = togglePlayback;
    _seekBy = seekBy;
    _seekTo = seekTo;
    _toggleSubtitles = toggleSubtitles;
    _selectSubtitle = selectSubtitle;
    _setSubtitleAppearance = setSubtitleAppearance;
  }

  void updateSubtitleTracks(List<PlaybackSubtitleTrack> tracks) {
    final nextSelected = tracks
        .where((track) => track.selected)
        .firstOrNull
        ?.id;
    final available = tracks.isNotEmpty;
    final enabled = nextSelected != null;
    final unchanged =
        available == hasSubtitles &&
        enabled == subtitlesEnabled &&
        tracks.length == subtitleTracks.length &&
        nextSelected == selectedSubtitleId &&
        tracks.indexed.every((entry) {
          final previous = subtitleTracks[entry.$1];
          final next = entry.$2;
          return previous.id == next.id &&
              previous.language == next.language &&
              previous.name == next.name &&
              previous.selected == next.selected;
        });
    if (unchanged) return;
    subtitleTracks = List.unmodifiable(tracks);
    selectedSubtitleId = nextSelected;
    hasSubtitles = available;
    subtitlesEnabled = enabled;
    notifyListeners();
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

  /// The player's own position, as often as it produces one. Listeners are
  /// only told when the clock over the controls would actually change, so a
  /// position arriving several times a second does not rebuild them.
  void reportPosition(Duration position, Duration duration) {
    final changed =
        position.inSeconds != this.position.inSeconds ||
        duration != this.duration;
    this.position = position;
    this.duration = duration;
    if (changed) notifyListeners();
  }

  void reportDisplayMatch(String? summary) {
    if (displayMatch == summary) return;
    displayMatch = summary;
    notifyListeners();
  }

  void unbind() {
    _togglePlayback = null;
    _seekBy = null;
    _seekTo = null;
    _toggleSubtitles = null;
    _selectSubtitle = null;
    _setSubtitleAppearance = null;
    subtitleTracks = const [];
    selectedSubtitleId = null;
    position = Duration.zero;
    duration = Duration.zero;
  }
}

/// The English track among [tracks], or null where none of them names
/// English. A provider labels the language anything from `eng` to `en-US`,
/// and some fill in only the display name, so both are read.
///
/// A commentary, described or hearing-impaired track names English too, and
/// none of them is what a viewer asking for English meant. They are still
/// taken where English is on offer nowhere else, since one of them beats a
/// language the viewer does not speak.
T? preferredEnglishTrack<T>(
  Iterable<T> tracks, {
  required String Function(T track) language,
  required String Function(T track) name,
}) {
  T? fallback;
  for (final track in tracks) {
    final code = language(track).trim().toLowerCase();
    final label = name(track).trim().toLowerCase();
    final english =
        code == 'en' ||
        code.startsWith('en-') ||
        code.startsWith('en_') ||
        code == 'eng' ||
        label.contains('english');
    if (!english) continue;
    if (!_asideTrack.hasMatch(label)) return track;
    fallback ??= track;
  }
  return fallback;
}

/// Labels for a track that carries something other than the film's own
/// dialogue, or carries it in a form the viewer did not ask for.
final _asideTrack = RegExp(
  r'commentary|description|descriptive|described|narrat|sdh|hearing|forced',
);

class Playback extends StatefulWidget {
  const Playback({
    super.key,
    required this.channel,
    this.startupGrace,
    this.startAt,
    this.onProgress,
    this.onCompleted,
    this.retryToken = 0,
    this.onErrorChanged,
    this.controller,
    this.matchDisplay,
    this.subtitlePreferences = const SubtitlePreferences(),
    this.active = true,
  });
  final Channel channel;

  /// False once the viewer has left the player. The player is then kept,
  /// hidden and stopped, rather than taken down: destroying the native view
  /// and releasing its decoder held the screen up for over a second on a TV
  /// stick. Made active again, it opens whatever [channel] is by then.
  final bool active;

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
  final SubtitlePreferences subtitlePreferences;

  /// Reports playback position periodically and once more on the way out, so
  /// the library knows how far through the viewer got.
  final void Function(Duration position, Duration duration)? onProgress;

  /// Called once the stream has played through to its end, after the final
  /// position has been reported.
  final VoidCallback? onCompleted;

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

  /// When captions were last switched on, and whether they took the stream
  /// down when they were. A track the decoder cannot handle fails within a
  /// moment of being selected.
  DateTime? _subtitlesTurnedOnAt;
  bool _subtitlesFailed = false;

  /// Whether the English audio track has already been looked for. Media3
  /// only lists the tracks once the stream is running, so this is done from
  /// the first playing event rather than at load.
  bool _audioChosen = false;
  bool _subtitlePreferenceApplied = false;

  bool get _subtitlesJustTurnedOn {
    final at = _subtitlesTurnedOnAt;
    return at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 8);
  }

  Timer? _graceTimer;
  String? _pendingError;
  String? _error;
  bool _started = false;
  bool _buffered = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  DateTime _lastReport = DateTime.fromMillisecondsSinceEpoch(0);
  int _openGeneration = 0;
  late final LiveRecovery _recovery;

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
    _recovery = LiveRecovery(
      play: _player.play,
      // The reopened stream re-arms recovery through its own events. Arming
      // it here would put the next reopening on a timer, which is a restart
      // loop rather than a recovery.
      reconnect: () async => _open(keepSubtitlesOff: _subtitlesFailed),
    );
    _player.addActivityListener(_onActivity);
    _player.addControlListener(_onControl);
    _subscriptions.addAll([
      _player.positionStream.listen((position) {
        if (!widget.active) return;
        if (position > Duration.zero) _markStarted();
        if (position != _position) {
          _recovery.progress();
        }
        _position = position;
        widget.controller?.reportPosition(_position, _duration);
        final now = DateTime.now();
        if (now.difference(_lastReport) >= _reportEvery) {
          _lastReport = now;
          _publishProgress();
        }
      }),
      _player.durationStream.listen((duration) {
        if (!widget.active) return;
        _duration = duration;
        widget.controller?.reportPosition(_position, _duration);
      }),
    ]);
    _bindController();
    unawaited(_open());
  }

  void _bindController() => widget.controller?.bind(
    togglePlayback: _togglePlayback,
    seekBy: _seekBy,
    seekTo: _seekTo,
    toggleSubtitles: _toggleSubtitles,
    selectSubtitle: _selectSubtitle,
    setSubtitleAppearance: _setSubtitleAppearance,
  );

  @override
  void didUpdateWidget(covariant Playback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) {
      if (oldWidget.active) _deactivate(oldWidget);
      return;
    }
    if (!oldWidget.active) {
      _bindController();
      unawaited(_open());
      return;
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.unbind();
      _bindController();
    }
    if (oldWidget.subtitlePreferences.textScale !=
            widget.subtitlePreferences.textScale ||
        oldWidget.subtitlePreferences.verticalPosition !=
            widget.subtitlePreferences.verticalPosition) {
      unawaited(
        _setSubtitleAppearance(
          widget.subtitlePreferences.textScale,
          widget.subtitlePreferences.verticalPosition,
        ),
      );
    }
    if (oldWidget.channel.url != widget.channel.url ||
        oldWidget.channel.headers != widget.channel.headers ||
        oldWidget.retryToken != widget.retryToken) {
      unawaited(_open());
    }
  }

  /// Stops the stream and lets go of it, keeping the player for the next
  /// one; [from] is the player as it was while it played, which has where
  /// the viewer got to reported to it.
  void _deactivate(Playback from) {
    if (_duration > Duration.zero && _position > Duration.zero) {
      from.onProgress?.call(_position, _duration);
    }
    // The menus are drawn at whatever rate the display prefers.
    unawaited(SystemChannel.clearFrameRate());
    _graceTimer?.cancel();
    _graceTimer = null;
    _pendingError = null;
    _recovery.stop();
    _openGeneration++;
    from.controller?.unbind();
    unawaited(_player.stop());
  }

  void _onActivity(PlayerActivityEvent event) {
    // A stopped player has nothing to say until it is opened again.
    if (!widget.active) return;
    switch (event.state) {
      case PlayerActivityState.playing:
        widget.controller?.update(isPlaying: true);
        // The stream is running again, so whatever recovery was under way is
        // finished with.
        _recovery.playing();
        _markStarted();
        _setLoading(false);
        unawaited(_chooseAudioTrack());
      case PlayerActivityState.completed:
        widget.controller?.update(isPlaying: false);
        _finished();
      case PlayerActivityState.paused:
      case PlayerActivityState.stopped:
        widget.controller?.update(isPlaying: false);
        if (_started) _recovery.stalled();
      case PlayerActivityState.buffering:
        _buffered = true;
        if (_started) _recovery.stalled();
        _setLoading(true);
      case PlayerActivityState.loaded:
        if (_buffered) _markStarted();
        unawaited(_refreshSubtitles());
      case PlayerActivityState.error:
        // Captions switched on a moment ago are the likelier culprit than a
        // stream that was playing happily until then.
        if (_subtitlesJustTurnedOn) {
          unawaited(_dropBrokenSubtitles());
          return;
        }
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
    if (!widget.active) return;
    if (event.state == PlayerControlState.subtitleTrackChanged) {
      unawaited(_refreshSubtitles());
    }
  }

  Future<void> _refreshSubtitles() async {
    try {
      final tracks = await _player.getAvailableSubtitleTracks();
      if (!mounted) return;
      _subtitleTracks = tracks.where((track) => !track.isOff).toList();
      _publishSubtitleTracks();
      if (!_subtitlePreferenceApplied && !_subtitlesFailed) {
        _subtitlePreferenceApplied = true;
        final preference = widget.subtitlePreferences;
        if (preference.enabled && _subtitleTracks.isNotEmpty) {
          await _player.setSubtitleTrack(_trackForPreference(preference));
          if (!mounted) return;
          final refreshed = await _player.getAvailableSubtitleTracks();
          _subtitleTracks = refreshed.where((track) => !track.isOff).toList();
          _publishSubtitleTracks();
        }
      }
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
    if (!mounted || !widget.active) return;
    if (_started) {
      _recovery.stalled();
      return;
    }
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

  /// The stream ran out. A live one has no end, so that is a stall to
  /// recover from; anything else has been watched to the last frame.
  void _finished() {
    if (_duration <= Duration.zero) {
      if (_started) _recovery.stalled();
      return;
    }
    _position = _duration;
    _publishProgress();
    widget.onCompleted?.call();
  }

  Future<void> _togglePlayback() async {
    if (_player.activityState.isPlaying) {
      _recovery.stop();
      await _player.pause();
    } else {
      if (widget.channel.kind == MediaKind.live) {
        _recovery.start();
        _recovery.stalled();
      }
      await _player.play();
    }
  }

  Future<void> _seekBy(Duration delta) => _seekTo(_position + delta);

  Future<void> _seekTo(Duration target) async {
    var wanted = target;
    if (wanted < Duration.zero) wanted = Duration.zero;
    if (_duration > Duration.zero && wanted > _duration) wanted = _duration;
    await _player.seekTo(wanted);
  }

  Future<void> _toggleSubtitles() async {
    await _refreshSubtitles();
    if (widget.controller?.subtitlesEnabled ?? false) {
      _subtitlesTurnedOnAt = null;
      await _player.setSubtitleTrack(NativeVideoPlayerSubtitleTrack.off());
      widget.controller?.update(subtitlesOn: false);
      return;
    }
    if (_subtitleTracks.isEmpty || _subtitlesFailed) return;
    final chosen =
        preferredEnglishTrack(
          _subtitleTracks,
          language: (track) => track.language,
          name: (track) => track.displayName,
        ) ??
        _subtitleTracks.first;
    // A track the stream cannot actually decode takes the playback down with
    // it, so the moment it was switched on is remembered: an error arriving
    // now is the captions' doing, not the stream's.
    _subtitlesTurnedOnAt = DateTime.now();
    try {
      await _player.setSubtitleTrack(chosen);
      widget.controller?.update(subtitlesOn: true);
    } catch (_) {
      _subtitlesTurnedOnAt = null;
      unawaited(_dropBrokenSubtitles());
    }
  }

  NativeVideoPlayerSubtitleTrack _trackForPreference(
    SubtitlePreferences preference,
  ) {
    final language = preference.language?.trim().toLowerCase();
    final name = preference.name?.trim().toLowerCase();
    return _subtitleTracks.firstWhere(
      (track) =>
          track.language.trim().toLowerCase() == language &&
          track.displayName.trim().toLowerCase() == name,
      orElse: () =>
          preferredEnglishTrack(
            _subtitleTracks,
            language: (track) => track.language,
            name: (track) => track.displayName,
          ) ??
          _subtitleTracks.first,
    );
  }

  void _publishSubtitleTracks() {
    if (_subtitlesFailed) {
      widget.controller?.updateSubtitleTracks(const []);
      return;
    }
    widget.controller?.updateSubtitleTracks([
      for (final track in _subtitleTracks)
        PlaybackSubtitleTrack(
          id: '${track.source.name}:${track.index}',
          language: track.language,
          name: track.displayName,
          selected: track.isSelected,
        ),
    ]);
  }

  Future<void> _selectSubtitle(String? id) async {
    _subtitlePreferenceApplied = true;
    if (id == null) {
      await _player.setSubtitleTrack(NativeVideoPlayerSubtitleTrack.off());
    } else {
      final chosen = _subtitleTracks.firstWhere(
        (track) => '${track.source.name}:${track.index}' == id,
      );
      await _player.setSubtitleTrack(chosen);
    }
    await _refreshSubtitles();
  }

  Future<void> _setSubtitleAppearance(
    double textScale,
    double verticalPosition,
  ) async {
    await _player.setNativeSubtitleTextScale(textScale);
    await _player.setNativeSubtitleVerticalPosition(verticalPosition);
  }

  /// Turns captions off after they took the picture with them, and picks the
  /// stream up where it stopped. The button goes dead for the rest of the
  /// stream rather than offering a track that has already failed once.
  Future<void> _dropBrokenSubtitles() async {
    if (_subtitlesFailed) return;
    _subtitlesFailed = true;
    _subtitlesTurnedOnAt = null;
    final resumeAt = _position;
    widget.controller?.update(subtitlesOn: false, subtitlesAvailable: false);
    widget.controller?.updateSubtitleTracks(const []);
    try {
      await _player.setSubtitleTrack(NativeVideoPlayerSubtitleTrack.off());
    } catch (_) {
      // The player is already in trouble; reopening is what fixes it.
    }
    if (!mounted) return;
    await _open(resumeAt: resumeAt, keepSubtitlesOff: true);
  }

  /// Chooses the English audio track, where the stream carries one and is not
  /// already playing it. A provider that ships one dub per language otherwise
  /// leaves whichever came first playing.
  Future<void> _chooseAudioTrack() async {
    if (_audioChosen) return;
    _audioChosen = true;
    try {
      final tracks = await _player.getAvailableAudioTracks();
      if (!mounted || tracks.length < 2) return;
      final chosen = preferredEnglishTrack(
        tracks,
        language: (track) => track.language,
        name: (track) => track.displayName,
      );
      if (chosen == null || chosen.isSelected) return;
      await _player.setAudioTrack(chosen);
    } catch (_) {
      // Whatever the stream opened with keeps playing.
    }
  }

  /// Opens the stream. [resumeAt] picks it up somewhere other than where the
  /// screen asked for, which is how a stream taken down by its own captions is
  /// put back; [keepSubtitlesOff] keeps the failed track from being offered
  /// again for the rest of it.
  Future<void> _open({
    Duration? resumeAt,
    bool keepSubtitlesOff = false,
  }) async {
    final generation = ++_openGeneration;
    _recovery.stop();
    if (widget.channel.kind == MediaKind.live) _recovery.start();
    _graceTimer?.cancel();
    _graceTimer = null;
    _started = false;
    _buffered = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    widget.controller?.reportPosition(_position, _duration);
    _pendingError = null;
    _subtitleTracks = const [];
    _subtitlePreferenceApplied = false;
    _subtitlesTurnedOnAt = null;
    _subtitlesFailed = keepSubtitlesOff;
    _audioChosen = false;
    _setLoading(true);
    widget.controller?.update(
      isPlaying: true,
      subtitlesOn: false,
      subtitlesAvailable: false,
    );
    widget.controller?.updateSubtitleTracks(const []);
    widget.controller?.reportDisplayMatch(null);
    _setError(null);
    try {
      await _player.initialize();
      if (!mounted || generation != _openGeneration) return;
      await _setSubtitleAppearance(
        widget.subtitlePreferences.textScale,
        widget.subtitlePreferences.verticalPosition,
      );
      await _player.load(
        url: widget.channel.url,
        headers: widget.channel.headers,
        startAt: resumeAt ?? widget.startAt,
        force: true,
      );
      if (!mounted || generation != _openGeneration) return;
      await _player.setSubtitleTrack(NativeVideoPlayerSubtitleTrack.off());
      // A loaded event can race this deliberate reset. The stored series
      // preference is applied only after captions have first been put off.
      _subtitlePreferenceApplied = false;
      await _refreshSubtitles();
      await _chooseAudioTrack();
    } catch (_) {
      _reportError('Unable to open this stream.');
    }
  }

  @override
  void dispose() {
    if (widget.active) {
      _publishProgress();
      // The menus are drawn at whatever rate the display prefers.
      unawaited(SystemChannel.clearFrameRate());
      widget.controller?.unbind();
    }
    _graceTimer?.cancel();
    _recovery.stop();
    _openGeneration++;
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

  /// Whether the English audio track has already been chosen for this stream.
  bool _audioChosen = false;
  int _openGeneration = 0;
  late final LiveRecovery _recovery;

  @override
  void initState() {
    super.initState();
    MediaKit.ensureInitialized();
    _player = Player();
    _controller = VideoController(_player);
    _recovery = LiveRecovery(
      play: _player.play,
      // Re-arming here would schedule the next reopening rather than react
      // to one; the reopened stream's own events do that.
      reconnect: _open,
    );
    widget.controller?.bind(
      togglePlayback: _togglePlayback,
      seekBy: _seekBy,
      seekTo: _seekTo,
      toggleSubtitles: _toggleSubtitles,
      selectSubtitle: _selectSubtitle,
      setSubtitleAppearance: (_, _) async {},
    );
    _subscriptions.addAll([
      _player.stream.playing.listen((playing) {
        if (!widget.active) return;
        widget.controller?.update(isPlaying: playing);
        if (playing) {
          _recovery.playing();
        } else if (_started) {
          _recovery.stalled();
        }
      }),
      _player.stream.tracks.listen((tracks) {
        final available = tracks.subtitle
            .where((track) => track.id != 'auto' && track.id != 'no')
            .toList();
        widget.controller?.updateSubtitleTracks([
          for (final track in available)
            PlaybackSubtitleTrack(
              id: track.id,
              language: track.language ?? '',
              name: track.title ?? '',
              selected: track.id == _player.state.track.subtitle.id,
            ),
        ]);
        unawaited(_chooseAudioTrack(tracks.audio));
      }),
      _player.stream.track.listen(
        (track) => widget.controller?.update(
          subtitlesOn: track.subtitle.id != 'no' && track.subtitle.id != 'auto',
        ),
      ),
      _player.stream.error.listen((_) => _reportError()),
      _player.stream.completed.listen((completed) {
        if (!widget.active) return;
        // A live stream's stall is already answered by the playing stream.
        if (completed && _duration > Duration.zero) _finished();
      }),
      _player.stream.position.listen((position) {
        if (!widget.active) return;
        if (position > Duration.zero) _markStarted();
        if (position != _position) {
          _recovery.progress();
        }
        _position = position;
        widget.controller?.reportPosition(_position, _duration);
        final now = DateTime.now();
        if (now.difference(_lastReport) >= _reportEvery) {
          _lastReport = now;
          _publishProgress();
        }
      }),
      _player.stream.duration.listen((duration) {
        if (!widget.active) return;
        _duration = duration;
        widget.controller?.reportPosition(_position, _duration);
        final seek = _pendingSeek;
        // Seeking is only reliable once the media has reported its length.
        if (seek != null && duration > Duration.zero) {
          _pendingSeek = null;
          if (seek < duration) unawaited(_player.seek(seek));
        }
      }),
      _player.stream.videoParams.listen((params) {
        if (!widget.active) return;
        if (params.w != null && params.h != null) _markStarted();
      }),
      // Buffering that has finished means data arrived and playback ran, which
      // some live streams show before they report a position.
      _player.stream.buffering.listen((buffering) {
        if (!widget.active) return;
        if (buffering) {
          _buffered = true;
          if (_started) _recovery.stalled();
        } else {
          _recovery.playing();
          if (_buffered) _markStarted();
        }
      }),
    ]);
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant Playback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) {
      if (oldWidget.active) _deactivate(oldWidget);
      return;
    }
    if (!oldWidget.active) {
      _bind();
      unawaited(_open());
      return;
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.unbind();
      widget.controller?.bind(
        togglePlayback: _togglePlayback,
        seekBy: _seekBy,
        seekTo: _seekTo,
        toggleSubtitles: _toggleSubtitles,
        selectSubtitle: _selectSubtitle,
        setSubtitleAppearance: (_, _) async {},
      );
    }
    if (oldWidget.channel.url != widget.channel.url ||
        oldWidget.channel.headers != widget.channel.headers ||
        oldWidget.retryToken != widget.retryToken) {
      unawaited(_open());
    }
  }

  void _bind() => widget.controller?.bind(
    togglePlayback: _togglePlayback,
    seekBy: _seekBy,
    seekTo: _seekTo,
    toggleSubtitles: _toggleSubtitles,
    selectSubtitle: _selectSubtitle,
    setSubtitleAppearance: (_, _) async {},
  );

  /// Stops the stream and keeps the player for the next one; [from] is the
  /// player as it was while it played.
  void _deactivate(Playback from) {
    if (_duration > Duration.zero && _position > Duration.zero) {
      from.onProgress?.call(_position, _duration);
    }
    unawaited(SystemChannel.clearFrameRate());
    _graceTimer?.cancel();
    _graceTimer = null;
    _pendingError = null;
    _recovery.stop();
    _openGeneration++;
    from.controller?.unbind();
    unawaited(_player.stop());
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
    if (!mounted || !widget.active) return;
    if (_started) {
      _recovery.stalled();
      return;
    }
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

  /// The stream ran out. A live one has no end, so that is a stall to
  /// recover from; anything else has been watched to the last frame.
  void _finished() {
    if (_duration <= Duration.zero) {
      if (_started) _recovery.stalled();
      return;
    }
    _position = _duration;
    _publishProgress();
    widget.onCompleted?.call();
  }

  Future<void> _togglePlayback() async {
    if (_player.state.playing) {
      _recovery.stop();
      await _player.pause();
    } else {
      if (widget.channel.kind == MediaKind.live) {
        _recovery.start();
        _recovery.stalled();
      }
      await _player.play();
    }
  }

  Future<void> _seekBy(Duration delta) => _seekTo(_position + delta);

  Future<void> _seekTo(Duration target) async {
    var wanted = target;
    if (wanted < Duration.zero) wanted = Duration.zero;
    if (_duration > Duration.zero && wanted > _duration) wanted = _duration;
    await _player.seek(wanted);
  }

  Future<void> _toggleSubtitles() async {
    final tracks = _player.state.tracks.subtitle
        .where((track) => track.id != 'auto' && track.id != 'no')
        .toList();
    if (widget.controller?.subtitlesEnabled ?? false) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    if (tracks.isEmpty) return;
    final chosen =
        preferredEnglishTrack(
          tracks,
          language: (track) => track.language ?? '',
          name: (track) => track.title ?? '',
        ) ??
        tracks.first;
    await _player.setSubtitleTrack(chosen);
  }

  Future<void> _selectSubtitle(String? id) async {
    if (id == null) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final track = _player.state.tracks.subtitle.firstWhere(
      (track) => track.id == id,
    );
    await _player.setSubtitleTrack(track);
  }

  /// Chooses the English audio track once per stream, where the stream offers
  /// a choice at all.
  Future<void> _chooseAudioTrack(List<AudioTrack> tracks) async {
    if (_audioChosen) return;
    final choices = tracks
        .where((track) => track.id != 'auto' && track.id != 'no')
        .toList();
    if (choices.length < 2) return;
    _audioChosen = true;
    final chosen = preferredEnglishTrack(
      choices,
      language: (track) => track.language ?? '',
      name: (track) => track.title ?? '',
    );
    if (chosen == null || chosen.id == _player.state.track.audio.id) return;
    try {
      await _player.setAudioTrack(chosen);
    } catch (_) {
      // Whatever the stream opened with keeps playing.
    }
  }

  Future<void> _open() async {
    final generation = ++_openGeneration;
    _recovery.stop();
    if (widget.channel.kind == MediaKind.live) _recovery.start();
    _graceTimer?.cancel();
    _graceTimer = null;
    _started = false;
    _buffered = false;
    _pendingSeek = widget.startAt;
    _audioChosen = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    widget.controller?.reportPosition(_position, _duration);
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
    if (widget.active) {
      // Capture where the viewer actually stopped.
      _publishProgress();
      // The menus are drawn at whatever rate the display prefers.
      unawaited(SystemChannel.clearFrameRate());
      widget.controller?.unbind();
    }
    _graceTimer?.cancel();
    _recovery.stop();
    _openGeneration++;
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
        // All play/pause input goes through our controller so recovery knows
        // when the viewer intentionally paused.
        Video(controller: _controller, controls: NoVideoControls),
        StreamBuilder<bool>(
          stream: _player.stream.buffering,
          initialData: _player.state.buffering,
          builder: (context, snapshot) => snapshot.data == true
              ? const IgnorePointer(child: _OpeningIndicator())
              : const SizedBox.shrink(),
        ),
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
