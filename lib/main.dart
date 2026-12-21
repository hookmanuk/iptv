import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'artwork.dart';
import 'channel.dart';
import 'catalogue_store.dart';
import 'catalogue_refresh.dart';
import 'channel_tile.dart';
import 'favorite_tile.dart';
import 'hls_playlist.dart';
import 'library.dart';
import 'media_card.dart';
import 'media_info_dialog.dart';
import 'playback.dart';
import 'preferences_backup.dart';
import 'remote_search_field.dart';
import 'refresh_progress.dart';
import 'refresh_progress_dialog.dart';
import 'settings_screen.dart';
import 'subtitle_preferences.dart';
import 'sync.dart';
import 'system_channel.dart';
import 'tmdb_api.dart';
import 'tmdb_details.dart';
import 'tmdb_people.dart';
import 'tmdb_recommendations.dart';
import 'upcoming.dart';
import 'xtream_api.dart';
import 'xtream_login_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Startup());
}

class _SubtitleSettingsDialog extends StatefulWidget {
  const _SubtitleSettingsDialog({
    required this.controller,
    required this.initial,
    required this.onPreview,
    required this.onPersist,
  });

  final PlaybackController controller;
  final SubtitlePreferences initial;
  final ValueChanged<SubtitlePreferences> onPreview;
  final ValueChanged<SubtitlePreferences> onPersist;

  @override
  State<_SubtitleSettingsDialog> createState() =>
      _SubtitleSettingsDialogState();
}

class _SubtitleSettingsDialogState extends State<_SubtitleSettingsDialog> {
  late SubtitlePreferences _value = widget.initial;

  List<PlaybackSubtitleTrack> _orderedTracks() {
    final tracks = widget.controller.subtitleTracks.toList();
    final primary = preferredEnglishTrack(
      tracks,
      language: (track) => track.language,
      name: (track) => track.name,
    );
    tracks.sort((left, right) {
      if (left.selected != right.selected) return left.selected ? -1 : 1;
      if (primary != null) {
        if (left.id == primary.id) return -1;
        if (right.id == primary.id) return 1;
      }
      return left.label.toLowerCase().compareTo(right.label.toLowerCase());
    });
    return tracks;
  }

  void _preview(SubtitlePreferences value) {
    setState(() => _value = value);
    widget.onPreview(value);
  }

  void _persist(SubtitlePreferences value) {
    _value = value;
    widget.onPersist(value);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    alignment: Alignment.centerRight,
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420, maxHeight: 680),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
        child: AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) {
            final tracks = _orderedTracks();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Subtitles',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close subtitle settings',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ListTile(
                        key: const Key('subtitle-off'),
                        autofocus: widget.controller.selectedSubtitleId == null,
                        leading: Icon(
                          widget.controller.selectedSubtitleId == null
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                        ),
                        title: const Text('Off'),
                        onTap: () {
                          final next = _value.disabled();
                          setState(() => _value = next);
                          unawaited(widget.controller.selectSubtitle(null));
                          _persist(next);
                        },
                      ),
                      for (final track in tracks)
                        ListTile(
                          key: ValueKey('subtitle-track-${track.id}'),
                          autofocus: track.selected,
                          leading: Icon(
                            track.selected
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                          ),
                          title: Text(track.label),
                          subtitle:
                              track.language.trim().isNotEmpty &&
                                  track.language.toLowerCase() !=
                                      track.label.toLowerCase()
                              ? Text(track.language)
                              : null,
                          onTap: () {
                            final next = _value.withTrack(
                              language: track.language,
                              name: track.name,
                            );
                            setState(() => _value = next);
                            unawaited(
                              widget.controller.selectSubtitle(track.id),
                            );
                            _persist(next);
                          },
                        ),
                    ],
                  ),
                ),
                const Divider(height: 24),
                Text('Font size · ${(_value.textScale * 100).round()}%'),
                _SubtitleSlider(
                  sliderKey: const Key('subtitle-font-size'),
                  focusKey: const Key('subtitle-font-size-focus'),
                  value: _value.textScale,
                  min: 0.5,
                  max: 2.0,
                  divisions: 30,
                  label: '${(_value.textScale * 100).round()}%',
                  onChanged: (value) =>
                      _preview(_value.copyWith(textScale: value)),
                  onChangeEnd: (value) =>
                      _persist(_value.copyWith(textScale: value)),
                ),
                Text(
                  'Edge offset · ${(_value.verticalPosition * 100).round()}%',
                ),
                Row(
                  children: [
                    const Text('Original'),
                    Expanded(
                      child: _SubtitleSlider(
                        sliderKey: const Key('subtitle-vertical-position'),
                        focusKey: const Key('subtitle-vertical-position-focus'),
                        value: _value.verticalPosition,
                        min: 0.0,
                        max: 1.0,
                        divisions: 40,
                        label: '${(_value.verticalPosition * 100).round()}%',
                        onChanged: (value) =>
                            _preview(_value.copyWith(verticalPosition: value)),
                        onChangeEnd: (value) =>
                            _persist(_value.copyWith(verticalPosition: value)),
                      ),
                    ),
                    const Text('Edges'),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// A slider whose television-remote behaviour matches the surrounding menu:
/// Left/Right adjust the value, while Up/Down leave the slider and continue
/// through the dialog. Flutter's stock slider consumes all four directions.
class _SubtitleSlider extends StatefulWidget {
  const _SubtitleSlider({
    required this.sliderKey,
    required this.focusKey,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.label,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final Key sliderKey;
  final Key focusKey;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String label;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  State<_SubtitleSlider> createState() => _SubtitleSliderState();
}

class _SubtitleSliderState extends State<_SubtitleSlider> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(
      debugLabel: 'subtitle slider',
      onKeyEvent: _onKeyEvent,
    );
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      FocusScope.of(context).focusInDirection(
        key == LogicalKeyboardKey.arrowUp
            ? TraversalDirection.up
            : TraversalDirection.down,
      );
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final step = (widget.max - widget.min) / widget.divisions;
    final value =
        (widget.value + (key == LogicalKeyboardKey.arrowLeft ? -step : step))
            .clamp(widget.min, widget.max);
    widget.onChanged(value);
    widget.onChangeEnd(value);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: widget.focusKey,
    child: Listener(
      onPointerDown: (_) => _focusNode.requestFocus(),
      child: Slider(
        key: widget.sliderKey,
        focusNode: _focusNode,
        value: widget.value,
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        label: widget.label,
        onChanged: widget.onChanged,
        onChangeEnd: widget.onChangeEnd,
      ),
    ),
  );
}

/// Calls [action] as the app goes into the background. A plain observer
/// rather than an [AppLifecycleListener], which asserts on the order states
/// arrive in, and some hosts skip states.
class _OnBackground with WidgetsBindingObserver {
  _OnBackground(this.action);
  final VoidCallback action;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      action();
    }
  }
}

/// Paint immediately while disk reads and catalogue decoding are in flight.
class _Startup extends StatefulWidget {
  const _Startup();

  @override
  State<_Startup> createState() => _StartupState();
}

class _StartupState extends State<_Startup> {
  late final Future<(Library, TmdbCredentials, LibrarySync)> _ready = _load();

  Future<(Library, TmdbCredentials, LibrarySync)> _load() async {
    final credentials = _loadTmdbCredentials();
    final preferences = await SharedPreferences.getInstance();
    final support = await getApplicationSupportDirectory();
    // Before anything is moved under a user or synced, so that what the
    // device held before this version is always there to go back to.
    try {
      await backUpPreferencesOnce(preferences, support);
    } catch (_) {
      // The move and the sync are safe without it; it is a second line.
    }
    final store = CatalogueStore(support);
    final library = await Library.load(preferences, catalogueStore: store);
    // Lives as long as the app: it is what carries progress and favourites
    // to the viewer's other devices, and back.
    final sync = LibrarySync(library, api: SyncApi(http.Client()))..start();
    return (library, await credentials, sync);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _ready,
    builder: (context, snapshot) {
      final ready = snapshot.data;
      if (ready != null) {
        return IptvApp(
          library: ready.$1,
          tmdbCredentials: ready.$2,
          sync: ready.$3,
        );
      }
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Scaffold(
          backgroundColor: const Color(0xFF0C1017),
          body: Center(
            child: snapshot.hasError
                ? const Text('Unable to open the library. Please restart IPTV.')
                : const CircularProgressIndicator(color: Color(0xFF8AE8BE)),
          ),
        ),
      );
    },
  );
}

Future<TmdbCredentials> _loadTmdbCredentials() async {
  var tmdbCredentials = const TmdbCredentials();
  try {
    tmdbCredentials = TmdbCredentials.fromEnv(
      await rootBundle.loadString('assets/config/tmdb.env'),
    );
  } catch (_) {
    // The ignored local file is optional; build-time defines remain useful
    // for automated builds that do not keep a workspace credential file.
  }
  return tmdbCredentials;
}

/// Everything the video surface needs, gathered so the builder below stays
/// stable as the player grows.
class PlaybackRequest {
  const PlaybackRequest({
    required this.channel,
    required this.startAt,
    required this.onProgress,
    required this.onCompleted,
    required this.retryToken,
    required this.onErrorChanged,
    required this.controller,
    required this.matchDisplay,
    required this.subtitlePreferences,
    this.active = true,
  });

  final Channel channel;
  final Duration? startAt;

  /// False while the player is kept, hidden and stopped, after the viewer
  /// left it. See [Playback.active].
  final bool active;
  final void Function(Duration position, Duration duration) onProgress;

  /// Called once the stream has played through to its end.
  final VoidCallback onCompleted;

  /// Bumped to reopen the stream, which is how a remote retries a failure.
  final int retryToken;
  final ValueChanged<bool> onErrorChanged;
  final PlaybackController controller;

  /// Puts the display into the right refresh rate once the stream is running,
  /// given what the player itself could read.
  final Future<void> Function(double? playerFrameRate) matchDisplay;
  final SubtitlePreferences subtitlePreferences;
}

/// Builds the video surface. Replaceable so the screen around the player can
/// be exercised without a native media_kit player.
typedef PlaybackBuilder = Widget Function(PlaybackRequest request);

/// The one look every button in the app wears.
///
/// Emphasis is carried by autofocus and by where a button sits, not by colour:
/// the overlay below is the only thing that changes under the pointer or the
/// remote, so it is strong enough to be read across a room. Focus is drawn
/// harder than hover, since two of them can be showing at once.
final appButtonStyle =
    TextButton.styleFrom(
      minimumSize: const Size(56, 52),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      foregroundColor: const Color(0xFF8AE8BE),
      disabledForegroundColor: Colors.white38,
      textStyle: const TextStyle(fontWeight: FontWeight.w600),
    ).copyWith(
      overlayColor: WidgetStateProperty.resolveWith((states) {
        const highlight = Color(0xFF8AE8BE);
        if (states.contains(WidgetState.pressed)) {
          return highlight.withValues(alpha: 0.30);
        }
        if (states.contains(WidgetState.focused)) {
          return highlight.withValues(alpha: 0.24);
        }
        if (states.contains(WidgetState.hovered)) {
          return highlight.withValues(alpha: 0.14);
        }
        return null;
      }),
    );

class IptvApp extends StatelessWidget {
  const IptvApp({
    super.key,
    required this.library,
    this.xtreamLoader,
    this.catalogueRefresher,
    this.seriesLoader,
    this.catchupLoader,
    this.playbackBuilder,
    this.infoLoader,
    this.trendingLoader,
    this.recommendationLoader,
    this.upcomingSearchLoader,
    this.tmdbCredentials = const TmdbCredentials(),
    this.tmdbDetails,
    this.updateDownloader,
    this.updateInstaller,
    this.releaseChecker,
    this.sync,
  });
  final Library library;
  final XtreamLoader? xtreamLoader;

  /// Carries progress and favourites between the viewer's devices. Null in
  /// tests that have nothing to sync with.
  final LibrarySync? sync;

  /// Re-reads the catalogue with the stored login. Left null outside tests,
  /// where the real provider request is used.
  final CatalogueRefresher? catalogueRefresher;
  final SeriesLoader? seriesLoader;

  /// Lists a channel's archived programmes. Left null outside tests, where
  /// the real provider request is used.
  final CatchupLoader? catchupLoader;
  final PlaybackBuilder? playbackBuilder;
  final InfoLoader? infoLoader;
  final TrendingLoader? trendingLoader;
  final RecommendationLoader? recommendationLoader;
  final UpcomingSearchLoader? upcomingSearchLoader;
  final TmdbCredentials tmdbCredentials;

  /// Who made each title and how it was certified. Left null outside tests,
  /// where one is built from the credentials above.
  final TmdbDetails? tmdbDetails;
  final UpdateDownloader? updateDownloader;
  final Future<InstallOutcome> Function(String path)? updateInstaller;
  final ReleaseChecker? releaseChecker;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'IPTV',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF8AE8BE),
        brightness: Brightness.dark,
        primary: const Color(0xFF8AE8BE),
        surface: const Color(0xFF141A23),
      ),
      scaffoldBackgroundColor: const Color(0xFF0C1017),
      useMaterial3: true,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF1C2430),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      // Every button in the app is a TextButton wearing this one style. A
      // filled button carries its own background colour, which leaves nothing
      // for hover and focus to show against — the one thing a television
      // remote needs to see, since it has no pointer to say where it is.
      textButtonTheme: TextButtonThemeData(style: appButtonStyle),
      // Icon buttons carry no fill either, and take the same highlight so
      // that hovering one reads exactly as hovering a worded button does.
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(52, 52),
        ).copyWith(overlayColor: appButtonStyle.overlayColor),
      ),
    ),
    home: HomeScreen(
      library: library,
      sync: sync,
      xtreamLoader: xtreamLoader,
      catalogueRefresher: catalogueRefresher,
      seriesLoader: seriesLoader,
      catchupLoader: catchupLoader,
      playbackBuilder: playbackBuilder,
      infoLoader: infoLoader,
      trendingLoader: trendingLoader,
      recommendationLoader: recommendationLoader,
      upcomingSearchLoader: upcomingSearchLoader,
      tmdbCredentials: tmdbCredentials,
      tmdbDetails: tmdbDetails,
      updateDownloader: updateDownloader,
      updateInstaller: updateInstaller,
      releaseChecker: releaseChecker,
    ),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.library,
    this.xtreamLoader,
    this.catalogueRefresher,
    this.seriesLoader,
    this.catchupLoader,
    this.playbackBuilder,
    this.infoLoader,
    this.trendingLoader,
    this.recommendationLoader,
    this.upcomingSearchLoader,
    this.tmdbCredentials = const TmdbCredentials(),
    this.tmdbDetails,
    this.updateDownloader,
    this.updateInstaller,
    this.releaseChecker,
    this.sync,
  });
  final Library library;
  final XtreamLoader? xtreamLoader;

  /// Carries progress and favourites between the viewer's devices. Null in
  /// tests that have nothing to sync with.
  final LibrarySync? sync;

  /// Re-reads the catalogue with the stored login. Left null outside tests,
  /// where the real provider request is used.
  final CatalogueRefresher? catalogueRefresher;
  final SeriesLoader? seriesLoader;

  /// Lists a channel's archived programmes. Left null outside tests, where
  /// the real provider request is used.
  final CatchupLoader? catchupLoader;
  final PlaybackBuilder? playbackBuilder;
  final InfoLoader? infoLoader;
  final TrendingLoader? trendingLoader;
  final RecommendationLoader? recommendationLoader;
  final UpcomingSearchLoader? upcomingSearchLoader;
  final TmdbCredentials tmdbCredentials;

  /// Who made each title and how it was certified. Left null outside tests,
  /// where one is built from the credentials above.
  final TmdbDetails? tmdbDetails;
  final UpdateDownloader? updateDownloader;
  final Future<InstallOutcome> Function(String path)? updateInstaller;
  final ReleaseChecker? releaseChecker;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// One row of the home screen: its heading, what it has to show, and why it
/// has nothing where that is the case.
class _HomeRow {
  const _HomeRow({
    required this.title,
    this.items = const [],
    this.scope,
    this.message,
    this.loading = false,
    this.onRetry,
    this.favorites = false,
    this.live = false,
    this.upcoming = const [],
    this.onSearch,
  });

  final String title;
  final List<Channel> items;

  /// The recommendation list this row was drawn from, where it was one: its
  /// cards carry that list's subtitles, scores and dismissals.
  final RecommendationScope? scope;

  /// Shown in place of the cards: why the row is empty, or what went wrong.
  final String? message;
  final bool loading;
  final VoidCallback? onRetry;

  /// The favourites row, which is built from the grid's own tiles so that
  /// starring, the menu and moving a tile all behave as they do in the grid.
  final bool favorites;

  /// A row of live channels shown as ordinary cards. A channel's logo is a
  /// square badge rather than a poster, so the row is drawn to that height
  /// instead of leaving every card stranded in a poster's worth of space.
  final bool live;

  /// TMDB records corresponding positionally to [items]. Non-empty only for
  /// the Upcoming row, whose cards can exist without a playable channel.
  final List<UpcomingItem> upcoming;
  final VoidCallback? onSearch;
}

class _UpcomingSearchDialog extends StatefulWidget {
  const _UpcomingSearchDialog({
    required this.library,
    required this.search,
    required this.persist,
  });

  final Library library;
  final UpcomingSearchLoader search;
  final Future<void> Function(Future<void>) persist;

  @override
  State<_UpcomingSearchDialog> createState() => _UpcomingSearchDialogState();
}

class _UpcomingSearchDialogState extends State<_UpcomingSearchDialog> {
  final _query = TextEditingController();
  List<UpcomingItem> _results = const [];
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await widget.search(query);
      if (mounted) setState(() => _results = results);
    } on TmdbException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to search TMDB.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add to Upcoming'),
    content: SizedBox(
      width: 620,
      height: 520,
      child: Column(
        children: [
          TextField(
            key: const Key('upcoming-query'),
            controller: _query,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: 'Search films and TV shows',
              suffixIcon: IconButton(
                key: const Key('upcoming-submit'),
                tooltip: 'Search TMDB',
                onPressed: _loading ? null : _search,
                icon: const Icon(Icons.search_rounded),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
          Expanded(
            child: _results.isEmpty && !_loading && _error == null
                ? const Center(
                    child: Text(
                      'Search TMDB, then add the title you are waiting for.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54),
                    ),
                  )
                : ListView.builder(
                    itemCount: _results.length,
                    itemBuilder: (context, index) {
                      final item = _results[index];
                      final saved = widget.library.hasUpcoming(item);
                      final date = item.releaseDate;
                      final subtitle = [
                        item.kind == MediaKind.movie ? 'Film' : kindLabelTv,
                        if (date != null)
                          formatReleaseDate(date.toIso8601String()),
                      ].join(' · ');
                      return ListTile(
                        key: ValueKey('upcoming-result-${item.key}'),
                        leading: SizedBox(
                          width: 44,
                          height: 66,
                          child: ChannelLogo(
                            channel: Channel(
                              name: item.title,
                              url: 'tmdb-search://${item.key}',
                              logo: tmdbImageUrl(item.posterPath),
                              kind: item.kind,
                            ),
                            fit: BoxFit.cover,
                          ),
                        ),
                        title: Text(item.title),
                        subtitle: Text(subtitle),
                        trailing: IconButton(
                          tooltip: saved
                              ? 'Remove from Upcoming'
                              : 'Add to Upcoming',
                          onPressed: () async {
                            await widget.persist(
                              saved
                                  ? widget.library.removeUpcoming(item)
                                  : widget.library.addUpcoming(item),
                            );
                            if (mounted) setState(() {});
                          },
                          icon: Icon(
                            saved
                                ? Icons.check_circle_rounded
                                : Icons.add_circle_outline_rounded,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}

class _HomeScreenState extends State<HomeScreen> {
  static const _trendingGroup = '\u0000tmdb-trending';
  static const _recommendedGroup = '\u0000tmdb-recommended';

  /// Films, and episodes of series that have been opened, left part-way
  /// through. Episodes stand for themselves here rather than for the series
  /// they came from: carrying on means an episode, not a folder.
  static const _inProgressGroup = '\u0000in-progress';

  /// Recommendations narrowed to factual titles. Documentaries sit in the
  /// movie catalogue alongside the films, where a viewer after one has to
  /// pick them out of everything else.
  static const _recommendedDocumentariesGroup = '\u0000tmdb-recommended-docs';

  /// The live channels last watched, newest first. Live is the one catalogue
  /// with nothing like In Progress: a stream has no position to be part-way
  /// through, so what was on last is the only way back to it without hunting
  /// through the categories again.
  static const _recentLiveGroup = '\u0000recent-live';
  final _search = TextEditingController();
  late final TmdbRecommendations _recommendations;
  RecommendationSort _recommendationSort = RecommendationSort.newest;

  /// The heights of the heading's two lines: the icon buttons, and Browse All
  /// beside the kind filter. They are named because the mark standing against
  /// them is drawn to their height, and nothing in the heading can measure
  /// that for it — the line the two buttons share is a Wrap, which has no
  /// intrinsic height to ask for.
  ///
  /// Both lines are drawn to these heights rather than left to their contents:
  /// a button's own height comes from the platform's visual density and its
  /// tap target, which differ between a desktop and a television and would
  /// leave the mark standing taller or shorter than the controls beside it.
  static const _headerIconLine = 48.0;

  /// The height of Browse All and of the kind filter, which share a line and
  /// so have to agree on it, and the gaps that line keeps above and below
  /// itself. The mark is drawn to the foot of the buttons rather than to the
  /// foot of the line, so the gap under them is not part of its height.
  static const _headerButtonHeight = 36.0;
  static const _headerFilterTop = 4.0;
  static const _headerFilterBottom = 2.0;

  /// The home screen's own controls sit in its heading rather than in a title
  /// bar, so they scroll away with it. They drop the app's usual 52 px minimum
  /// to keep that heading shallow, which is what leaves the first row of cards
  /// near the top of a television screen.
  static final _headerButton = IconButton.styleFrom(
    minimumSize: const Size(40, 36),
    padding: EdgeInsets.zero,
  );

  /// Favourites and the channel browser are marked as regions so that showing
  /// or hiding the browser can hand focus to the right place. These are plain
  /// focus parents rather than scopes: a scope would confine the directional
  /// buttons to one region, cutting the title bar and the other region off
  /// from a TV remote.
  /// A card's details, which sit over the home rows rather than in their
  /// place, and so need a region of their own.
  final _detailRegion = FocusNode(debugLabel: 'details', skipTraversal: true);
  final _homeRegion = FocusNode(debugLabel: 'favourites', skipTraversal: true)
    ..canRequestFocus = false;
  final _browserRegion = FocusNode(debugLabel: 'browser', skipTraversal: true)
    ..canRequestFocus = false;

  /// The toolbar is also a focus destination when a list is empty.
  final _headerRegion = FocusNode(debugLabel: 'title bar', skipTraversal: true)
    ..canRequestFocus = false;

  /// The Live/Movies/TV switch. Reaching a list with nothing in it lands here:
  /// picking another catalogue is the only way out of an empty one.
  final _kindSwitchRegion = FocusNode(
    debugLabel: 'kind switch',
    skipTraversal: true,
  )..canRequestFocus = false;

  /// The last control focused inside each region, so leaving and returning
  /// lands where the user left off.
  FocusNode? _homeLastFocus;
  FocusNode? _browserLastFocus;

  /// The browser's first row, used the first time the browser is shown.
  final _firstRowFocus = FocusNode(debugLabel: 'first row');

  /// The first favourite, which is where crossing back from the channel list
  /// lands rather than on the heading and its filter.
  final _firstFavoriteFocus = FocusNode(debugLabel: 'first favourite');

  /// The episode a series should resume from, focused when its list opens.
  final _resumeFocus = FocusNode(debugLabel: 'resume episode');

  /// The episode row [_resumeFocus] belongs to, chosen as the list is shown.
  String? _resumeFocusUrl;

  /// The catalogue's category dropdown. Browse All hands the focus straight
  /// to it: opening the catalogue is asking which part of it to look at, and
  /// this is where that is answered.
  final _categoryFocus = FocusNode(debugLabel: 'category');

  /// Episode rows are a fixed height so the list can be scrolled straight to
  /// the resume episode, even when it has not been built yet.
  static const _episodeExtent = 96.0;
  final _episodeScroll = ScrollController();
  final _browserScroll = ScrollController();
  final _seriesBackFocus = FocusNode(debugLabel: 'back to series');
  final _browserReturnFocus = FocusNode(debugLabel: 'return browser row');
  final _episodeReturnFocus = FocusNode(debugLabel: 'return episode row');

  /// The row the viewer last highlighted in each list, tracked without a
  /// rebuild so that moving through a list costs nothing.
  String? _browserReturnUrl;
  String? _episodeReturnUrl;

  /// Which row the shared return-focus node is attached to. Only set while a
  /// return is being made: binding it to whatever is highlighted would move
  /// the node — and with it the focus — one row on the next rebuild, which is
  /// what starring a channel used to do.
  String? _restoreBrowserUrl;
  String? _restoreEpisodeUrl;

  /// Where each list was scrolled to when it was left, so coming back from a
  /// series or from playback lands on the same screenful.
  double? _seriesReturnOffset;
  double? _playerBrowserOffset;
  double? _playerEpisodeOffset;

  /// The details the viewer has opened, one on top of the next. A card on the
  /// home screen opens the first; a title reached from a person's filmography
  /// opens another over it, and Back takes them off one at a time rather than
  /// dropping the whole way home. A live channel has nothing to describe and
  /// so never joins them: it plays.
  /// Each carries where it was opened from: a filmography, where a name in
  /// the cast led to it, so that Back puts that list up again.
  final List<({Channel channel, PersonLink? from})> _detailStack = [];

  /// The details filling the screen, or null when none are.
  Channel? get _detail => _detailStack.lastOrNull?.channel;

  /// Whether the catalogue was open behind the first of them, and which
  /// category it was showing, so that leaving the details puts the viewer
  /// back where they were rather than on the home rows.
  bool _detailFromBrowser = false;
  String? _detailBrowserGroup;

  /// Where the home rows were, and which card was opened from which row, so
  /// that leaving the details behind lands back on it. The card is named by
  /// both, since the same title can sit in more than one row and only one of
  /// them may hold the shared focus node.
  final _homeScroll = ScrollController();
  final _homeReturnFocus = FocusNode(debugLabel: 'return home card');
  final _upcomingSearchFocus = FocusNode(debugLabel: 'search Upcoming');
  final _firstUpcomingFocus = FocusNode(debugLabel: 'first Upcoming card');
  double? _homeReturnOffset;
  String? _restoreHomeUrl;
  int? _restoreHomeRow;

  /// How far along the row the card sat, so that coming back lands on the
  /// card rather than at the head of the row it was in. The rows are lazy
  /// lists: without this the card would not even be built to land on.
  double? _homeReturnRowOffset;
  String? _restoreHomeRowKey;

  /// Each row's own state, kept out here so that it survives the rows being
  /// torn down for the details of one of their cards, and keyed by heading
  /// rather than by position: the filter and the lists loading change which
  /// rows there are, but a row keeps its name.
  final _rowScrolls = <String, ScrollController>{};
  final _rowBounces = <String, RowBounce>{};

  ScrollController _rowScroll(String key) =>
      _rowScrolls.putIfAbsent(key, ScrollController.new);

  /// Each home row is marked as a region of its own, so that stepping between
  /// rows can hand the highlight to the row's first card rather than to
  /// whichever card the plain directional move finds under the old one.
  final _rowRegions = <String, FocusNode>{};
  final _rowKeys = <String, GlobalKey>{};
  final _rowFirstCards = <String, FocusNode>{};

  GlobalKey _rowKey(String key) =>
      _rowKeys.putIfAbsent(key, () => GlobalKey(debugLabel: 'home row $key'));

  FocusNode _rowRegion(String key) => _rowRegions.putIfAbsent(
    key,
    () =>
        FocusNode(debugLabel: 'row $key', skipTraversal: true)
          ..canRequestFocus = false,
  );

  FocusNode _rowFirstCard(String key) => _rowFirstCards.putIfAbsent(
    key,
    () => FocusNode(debugLabel: 'first home card $key'),
  );

  /// Puts the highlight on the head of [key]'s row. The row is a lazy list,
  /// so it is wound back first: that is what builds the card about to be
  /// focused, where the row had been run along and left further down it.
  void _focusRowStart(String key) {
    // Entering from the browser/header has no MediaCard key handler to see
    // the Down arrow, so it must opt desktop into carousel mode here.
    if (_desktopPlatform) _enableDesktopCarousel();
    _jumpTo(_rowScrolls[key], 0);
    // The card builds during the horizontal scroll, so revealing and focus
    // both wait for the next frame. Reveal the whole row first: an empty row
    // has no MediaCard to call showOnScreen when its search button is focused.
    _afterFrame(() {
      if (!mounted) return;
      final rowContext = _rowKeys[key]?.currentContext;
      final reveal = rowContext == null
          ? Future<void>.value()
          : Scrollable.ensureVisible(
              rowContext,
              alignment: 0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
            );
      unawaited(
        reveal.then((_) {
          if (!mounted) return;
          final first = _rowFirstCards[key];
          if (_attached(first)) {
            first!.requestFocus();
          } else {
            _firstFocusable(_rowRegion(key))?.requestFocus();
          }
        }),
      );
    });
  }

  RowBounce _rowBounce(String key) =>
      _rowBounces.putIfAbsent(key, RowBounce.new);

  /// The item whose details fill the pane beside the browser. Moving through a
  /// list is a stream of highlights, so it settles rather than following each
  /// one: a rebuild and a request to the provider are worth only a pause.
  Channel? _preview;

  /// The row whose details a phone tap just brought up: the next tap on it
  /// opens it rather than showing the same details again.
  String? _openRequested;

  /// Whether this is a phone or tablet rather than a television or a desktop.
  /// Touch has no hover to show a row's details with, so a row there takes a
  /// tap to show them and a second one to open it.
  bool _handheld = false;
  bool _formFactorKnown = false;

  /// Desktop keeps mouse interaction compact. The first arrow-key action
  /// opts into the TV-style carousel for the rest of that keyboard session.
  bool _desktopArrowCarousel = false;

  bool get _desktopPlatform => SystemChannel.isDesktop();

  void _enableDesktopCarousel() {
    if (_desktopArrowCarousel) return;
    setState(() => _desktopArrowCarousel = true);
  }

  Timer? _previewTimer;
  static const _previewDelay = Duration(milliseconds: 300);

  /// Fullscreen playback: where to pick up, and the fading controls.
  Duration? _resumeAt;

  /// The series the playing episode belongs to, if any.
  Channel? _selectedSeries;
  final _playerFocus = FocusNode(debugLabel: 'player');
  final _playerCloseFocus = FocusNode(debugLabel: 'close player');

  /// Play/pause: where the bar puts the focus as it comes up, so OK on a
  /// remote pauses rather than closing the player.
  final _playerPlayFocus = FocusNode(debugLabel: 'play pause');
  final _playerScrubFocus = FocusNode(debugLabel: 'seek bar');
  final _playerControlsScope = FocusScopeNode(debugLabel: 'player controls');
  final _playbackController = PlaybackController();
  late final _OnBackground _lifecycle;
  bool _controlsVisible = true;
  Timer? _controlsTimer;

  /// A failed stream keeps its controls up, and OK retries it: the button on
  /// the failure overlay cannot be reached by a remote.
  bool _playerError = false;
  int _retryToken = 0;
  bool _watchedThresholdReached = false;
  bool _watchedBeforePlayback = false;
  bool _upcomingClearedForPlayback = false;

  /// When the player last closed. Back is easy to press twice on a remote, and
  /// the second press would otherwise land on the browser behind and close it,
  /// losing the viewer's place.
  DateTime? _playerClosedAt;
  static const _backGuard = Duration(milliseconds: 700);

  /// After the player closes itself at the end of an episode, when a Back
  /// meant for the player can arrive well after it has gone.
  static const _completedBackGuard = Duration(seconds: 3);
  Duration _closeGuard = _backGuard;
  Channel? _selected;
  String? _group;

  /// Which kind of thing the home rows are showing, or null for all of them.
  /// It narrows every row, not only the favourites: picking Movies leaves the
  /// home screen showing the film rows and nothing else.
  ///
  /// Reorder mode ignores it: order is a property of the whole favourites
  /// list, so it cannot be rearranged through a partial view of it.
  MediaKind? _homeFilter;

  /// The refresh rates the display offers, read once. Empty where the host
  /// cannot switch modes, which is where the choice is not offered at all.
  List<double> _displayRates = const [];

  /// A catalogue read is running. It only disables the refresh button; the
  /// rest of the app stays usable, since the work is on another isolate and
  /// the viewer did not ask to wait for it.
  bool _refreshing = false;
  final _refreshReport = RefreshReport();
  bool _refreshDialogOpen = false;

  void _reportRefresh(RefreshUpdate update) {
    if (mounted) _refreshReport.update(update);
  }

  Future<void> _showRefreshProgress() async {
    if (_refreshDialogOpen) return;
    _refreshDialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => RefreshProgressDialog(report: _refreshReport),
      );
    } finally {
      _refreshDialogOpen = false;
    }
  }

  /// Checks whether the catalogue has gone stale. A television app is left
  /// running for days at a time, so a check at startup is not enough.
  Timer? _refreshTimer;
  static const _refreshCheckEvery = Duration(hours: 1);

  final Map<MediaKind, List<TmdbTrendingItem>> _trending = {};
  final Map<MediaKind, (List<Channel>, List<TmdbTrendingItem>, List<Channel>)>
  _trendingMatches = {};
  Object? _homeRowsKey;
  List<_HomeRow>? _cachedHomeRows;
  int _recommendationRevision = 0;
  int _trendingRevision = 0;
  Object? _browserItemsKey;
  List<Channel> _browserItems = const [];

  void _recommendationsChanged() => _recommendationRevision++;

  /// TMDB's score for each trending title, by normalized name. Providers
  /// often score their film catalogue at zero throughout; where that is so,
  /// this is the only score there is, and it arrives with the trending list
  /// rather than costing a request of its own.
  final Map<MediaKind, Map<String, double>> _trendingRatings = {};
  final Set<MediaKind> _loadingTrending = {};
  final Map<MediaKind, String> _trendingErrors = {};

  /// Which catalogue the browser is showing.
  MediaKind _kind = MediaKind.live;
  bool _busy = false;

  /// The series the browser has drilled into, and its episodes once loaded.
  Channel? _series;
  List<Channel>? _episodes;
  String? _episodeError;

  /// The channel the Catch Up catalogue has drilled into, and the programmes
  /// its archive can replay once loaded. Like a series, it replaces the list
  /// it was opened from until Back is pressed.
  Channel? _archive;
  List<Channel>? _programmes;
  String? _programmeError;

  /// Who made each title, who is in it and how it was certified. Shared by
  /// every card and panel, so a title is looked up once however many places
  /// it is shown in.
  late final TmdbDetails _tmdbDetails;

  /// The leading card and its offstage successor share this request. It keeps
  /// a description from arriving halfway through the successor's expansion.
  final Map<String, Future<MediaInfo>> _homePreviewInfo = {};

  /// The full channel browser is a drawer over the favourites home.
  bool _browserOpen = false;

  /// Reorder mode is on, and the favourite index currently picked up.
  bool _reordering = false;
  int? _moving;

  @override
  void initState() {
    super.initState();
    _recommendations = TmdbRecommendations(
      library: widget.library,
      credentials: widget.tmdbCredentials,
      loader: widget.recommendationLoader,
    );
    _recommendations.addListener(_recommendationsChanged);
    _tmdbDetails =
        widget.tmdbDetails ??
        TmdbDetails(
          library: widget.library,
          credentials: widget.tmdbCredentials,
        );
    _recommendationSort =
        RecommendationSort.values
            .asNameMap()[widget.library.recommendationSort] ??
        RecommendationSort.newest;
    FocusManager.instance.addListener(_trackFocus);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    // Playback saves where it has got to only every so often; going into
    // the background may be the last chance to keep the rest.
    _lifecycle = _OnBackground(() => unawaited(widget.library.flushProgress()));
    WidgetsBinding.instance.addObserver(_lifecycle);
    _playbackController.addListener(_onPlaybackProgress);
    // The channel list opens with the app, and takes the focus, unless the
    // viewer has turned that off in Settings.
    _browserOpen =
        widget.library.browserOnStart && widget.library.channels.isNotEmpty;
    if (_browserOpen) {
      _afterFrame(() {
        if (mounted) _focusBrowser();
      });
    }
    // Last run's artwork is still on disk; anything long unused is dropped
    // now rather than while the viewer is waiting on a picture.
    unawaited(ArtworkCache.prune());
    unawaited(_loadHandheld());
    unawaited(_loadDisplayRates());
    unawaited(_applyAppRefreshRate());
    _watchForStaleCatalogue();
    // Trending is the catalogue most worth opening on, so it is the category
    // each of the on-demand lists starts in.
    _group = _defaultGroup;
    unawaited(_loadSelectedGroup());
    // The home screen shows every one of these lists at once, so they are
    // asked for as the app comes up rather than when one is chosen.
    _primeHomeRows();
    if (widget.library.loadError != null) {
      _afterFrame(() => _message(widget.library.loadError!));
    }
    // A first run has nothing to show until the viewer signs in, so it asks
    // straight away rather than waiting for the + menu to be found.
    if (widget.library.account == null && widget.library.channels.isEmpty) {
      _afterFrame(() {
        if (mounted) unawaited(_importXtream());
      });
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_trackFocus);
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    WidgetsBinding.instance.removeObserver(_lifecycle);
    _recommendationReload?.cancel();
    _search.dispose();
    _homeRegion.dispose();
    _detailRegion.dispose();
    _browserRegion.dispose();
    _headerRegion.dispose();
    _kindSwitchRegion.dispose();
    _firstRowFocus.dispose();
    _firstFavoriteFocus.dispose();
    _resumeFocus.dispose();
    _categoryFocus.dispose();
    _episodeScroll.dispose();
    _homeScroll.dispose();
    for (final region in _rowRegions.values) {
      region.dispose();
    }
    for (final card in _rowFirstCards.values) {
      card.dispose();
    }
    for (final controller in _rowScrolls.values) {
      controller.dispose();
    }
    for (final bounce in _rowBounces.values) {
      bounce.dispose();
    }
    _homeReturnFocus.dispose();
    _upcomingSearchFocus.dispose();
    _firstUpcomingFocus.dispose();
    _browserScroll.dispose();
    _seriesBackFocus.dispose();
    _browserReturnFocus.dispose();
    _episodeReturnFocus.dispose();
    _controlsTimer?.cancel();
    _previewTimer?.cancel();
    _refreshTimer?.cancel();
    _refreshReport.dispose();
    _playerFocus.dispose();
    _playerCloseFocus.dispose();
    _playerPlayFocus.dispose();
    _playerScrubFocus.dispose();
    _playerControlsScope.dispose();
    _scrubCommitTimer?.cancel();
    _playbackController.removeListener(_onPlaybackProgress);
    _playbackController.dispose();
    _recommendations.dispose();
    super.dispose();
  }

  Future<void> _loadDisplayRates() async {
    final rates = await SystemChannel.displayRefreshRates();
    if (mounted && rates.isNotEmpty) setState(() => _displayRates = rates);
  }

  /// Reads the catalogue again once a day, and once at startup where the last
  /// read was already that long ago. An automatic one is silent: it happens
  /// behind whatever the viewer is doing, and a provider that cannot be
  /// reached is not something to interrupt them about.
  void _watchForStaleCatalogue() {
    void checkNow() {
      if (widget.library.refreshDue) {
        unawaited(_refreshCatalogue(automatic: true));
      }
    }

    // The first check waits for the first frame: a refresh replaces the
    // library, which must not happen while the tree is still being built.
    _afterFrame(() {
      if (mounted) checkNow();
    });
    _refreshTimer = Timer.periodic(_refreshCheckEvery, (_) {
      if (mounted) checkNow();
    });
  }

  /// Re-reads the provider's catalogue, keeping the viewer where they are.
  /// Favourites survive by URL, so anything the provider still carries stays
  /// starred and in the order it was put in.
  Future<void> _refreshCatalogue({bool automatic = false}) async {
    final account = widget.library.account;
    if (account == null || _refreshing) return;
    setState(() => _refreshing = true);
    _refreshReport.start();
    _reportRefresh(
      const RefreshUpdate('catalogue', 'Download catalogue', 'Starting'),
    );
    final elapsed = Stopwatch()..start();
    final stages = <String, int>{};
    var success = false;
    var outcome = 'Refresh stopped.';
    try {
      final injected = widget.catalogueRefresher;
      final result = injected != null
          ? await injected(account)
          : await refreshCatalogue(account, onProgress: _reportRefresh);
      _reportRefresh(
        RefreshUpdate(
          'catalogue',
          'Download catalogue',
          '${result.channels.length} items ready',
          complete: true,
        ),
      );
      stages['catalogue_ms'] = elapsed.elapsedMilliseconds;
      for (final entry in result.requestMilliseconds.entries) {
        stages['${entry.key}_ms'] = entry.value;
      }
      if (!mounted) return;
      final library = widget.library;
      final pending = _seriesWithProgress(result.channels);
      stages['series_requested'] = pending.length;
      // Catalogue persistence and episode downloads are independent. Attach
      // both to one wait immediately so either failure is handled safely.
      final saveStarted = elapsed.elapsedMilliseconds;
      _reportRefresh(
        const RefreshUpdate('save', 'Save catalogue', 'Writing to device'),
      );
      _reportRefresh(
        RefreshUpdate(
          'episodes',
          'Update watched series',
          '0 / ${pending.length} series checked',
          complete: pending.isEmpty,
        ),
      );
      final saving = library.replace(
        result.channels,
        result.sourceName,
        account: account,
      );
      final installedCatalogue = library.channels;
      SeriesRefreshResult? seriesResult;
      await Future.wait<void>([
        saving.then((_) {
          _reportRefresh(
            const RefreshUpdate(
              'save',
              'Save catalogue',
              'Saved',
              complete: true,
            ),
          );
          stages['catalogue_save_ms'] =
              elapsed.elapsedMilliseconds - saveStarted;
        }),
        refreshSeriesEpisodes(
          account,
          pending,
          loader: widget.seriesLoader,
          onProgress: _reportRefresh,
        ).then((result) {
          seriesResult = result;
          stages['series_fetch_ms'] = elapsed.elapsedMilliseconds - saveStarted;
          stages['series_failed'] = result.failed;
        }),
      ]);
      if (!mounted || !identical(library.channels, installedCatalogue)) {
        outcome =
            'Library changed while refreshing; old episode results were discarded.';
        return;
      }
      final episodesStarted = elapsed.elapsedMilliseconds;
      _reportRefresh(
        const RefreshUpdate(
          'episode-save',
          'Save episode updates',
          'Writing to device',
        ),
      );
      await library.rememberManySeriesEpisodes(seriesResult!.episodes);
      _reportRefresh(
        const RefreshUpdate(
          'episode-save',
          'Save episode updates',
          'Saved',
          complete: true,
        ),
      );
      stages['series_save_ms'] = elapsed.elapsedMilliseconds - episodesStarted;
      if (!mounted || !identical(library.channels, installedCatalogue)) return;
      _reloadRecommendations();
      success = true;
      outcome = 'Catalogue refreshed: ${result.channels.length} items.';
      if (seriesResult!.failed > 0) {
        outcome +=
            ' ${seriesResult!.failed} series could not be checked; saved episodes were kept.';
      }
      if (!automatic && mounted) {
        _message('Catalogue refreshed: ${result.channels.length} items.');
      }
    } on XtreamException catch (error) {
      outcome = error.message;
      if (!automatic) _message(error.message);
    } catch (_) {
      outcome =
          'Refresh could not finish. Check your connection and available device storage, then try again.';
      if (!automatic) {
        _message(
          'Unable to refresh the catalogue. Check your connection and try '
          'again.',
        );
      }
    } finally {
      stages['total_ms'] = elapsed.elapsedMilliseconds;
      // Deliberately only stage names, counts and durations: never a server
      // URL, username, password, title or response body. Available in logcat
      // for release builds as well as profile runs on the television.
      debugPrint('IPTV refresh: ${jsonEncode(stages)}');
      if (mounted) {
        _refreshReport.finish(outcome, success: success);
        setState(() => _refreshing = false);
      }
    }
  }

  /// Refreshes episode lists already tied to watch progress. The main
  /// catalogue only says that a series exists; its episode endpoint is what
  /// reveals a newly released episode and its air date. Fully watched series
  /// are included, since a new episode makes them in-progress again.
  List<Channel> _seriesWithProgress(List<Channel> channels) {
    final seriesByUrl = {
      for (final channel in channels)
        if (channel.kind == MediaKind.series) channel.url: channel,
    };
    return [
      for (final url in widget.library.seriesUrlsWithProgress)
        if (seriesByUrl[url]?.seriesId != null) seriesByUrl[url]!,
    ];
  }

  /// Puts the display into the rate chosen for the app itself. Playback takes
  /// the display over while it runs and hands it back on the way out, so this
  /// is applied again whenever the player closes.
  Future<void> _applyAppRefreshRate() async {
    final rate = widget.library.appRefreshRate;
    if (rate != null) await SystemChannel.setRefreshRate(rate);
  }

  void _trackFocus() {
    final node = FocusManager.instance.primaryFocus;
    if (node == null) return;
    final ancestors = node.ancestors;
    if (ancestors.contains(_homeRegion)) {
      _homeLastFocus = node;
    } else if (ancestors.contains(_browserRegion)) {
      // The category is where Browse All puts the viewer, not somewhere they
      // worked their way to, so it is not what crossing back into the
      // catalogue from the rows should land on: that is a move through the
      // list, and belongs on the list.
      if (node != _categoryFocus) _browserLastFocus = node;
    }
  }

  /// The first control inside [region] that a remote can reach. Walked here
  /// rather than read from traversalDescendants, which is empty for a node
  /// that cannot take the focus itself — which every region here is.
  /// Whether [node] is in the focus tree now and can take the focus. A node
  /// a widget has let go of keeps the context it was last given, and that
  /// can still be mounted — the same card, kept built, now holding another
  /// node — so being mounted is not enough. Asked to take the focus, such a
  /// node quietly does nothing: the remote stayed where it was, which is how
  /// Up from Recently Viewed stopped reaching In Progress.
  static bool _attached(FocusNode? node) =>
      node != null &&
      node.parent != null &&
      (node.context?.mounted ?? false) &&
      node.canRequestFocus;

  static FocusNode? _firstFocusable(FocusNode region) => region.descendants
      .where((node) => node.canRequestFocus && !node.skipTraversal)
      .firstOrNull;

  /// Returns focus to where the user left a region, or to a sensible first
  /// control when that is gone.
  void _focusRegion(FocusNode region, FocusNode? last, {FocusNode? preferred}) {
    // A card's details sit over the home rows rather than in their place, and
    // the rows kept beneath them cannot take the focus. Asked for the rows
    // while the details are up — leaving a film played from them, say — it
    // goes to the details, as it did when the two shared a region. Sent to
    // the hidden rows, it landed nowhere: the screen looked frozen, and the
    // next press put the highlight wherever traversal happened to find.
    if (region == _homeRegion && _detail != null) {
      region = _detailRegion;
      last = null;
      preferred = null;
    }
    for (final node in [last, preferred]) {
      // A node left behind by a list that has since been rebuilt still holds
      // the context it was given and still answers to canRequestFocus, so it
      // has to be asked whether that context is still in the tree. Without
      // that it takes the request and quietly drops it, stranding the viewer
      // wherever they pressed from — which is what an empty list used to do.
      if (_attached(node)) {
        node!.requestFocus();
        return;
      }
    }
    _firstFocusable(region)?.requestFocus();
  }

  /// [toCategory] opens it on the category dropdown, which is what Browse All
  /// does: asking for the catalogue is asking which part of it to look at,
  /// and the dropdown is where that is answered. Left off where the catalogue
  /// is reached from the rows beside it, which is a move through the list
  /// rather than a fresh start on it.
  /// [group] reopens the catalogue on a category it was left showing, rather
  /// than on the one it opens with.
  void _setBrowserOpen(bool open, {bool toCategory = false, String? group}) {
    setState(() {
      _browserOpen = open;
      if (open) {
        _group = group ?? _defaultGroup;
        _endReorder();
        _markBrowserRestore();
      }
      if (!open) {
        _closeSeries();
        _previewTimer?.cancel();
        _preview = null;
        _openRequested = null;
      }
    });
    if (open) unawaited(_loadSelectedGroup());
    // The newly shown region has to build before it can take focus.
    _afterFrame(() {
      if (!mounted) return;
      if (open) {
        if (toCategory && _attached(_categoryFocus)) {
          _categoryFocus.requestFocus();
        } else {
          _focusBrowser();
        }
      } else {
        // The heading is the first thing in the home region now, so a stale
        // last focus falls back to the first favourite rather than to a
        // button above the rows the viewer was heading for.
        _focusRegion(
          _homeRegion,
          _homeLastFocus,
          preferred: _firstFavoriteFocus,
        );
      }
    });
  }

  /// Shows [channel] in the pane beside the browser once the viewer stays on
  /// it. Null puts the favourites back, which is what a live channel — with no
  /// details worth showing — does.
  void _previewChannel(Channel? channel) {
    _previewTimer?.cancel();
    if (_preview?.url == channel?.url) return;
    _previewTimer = Timer(_previewDelay, () {
      if (mounted) {
        setState(() {
          _preview = channel;
          // Highlighting a row on the way to tapping it must not spend the
          // tap that showed its details.
          if (_openRequested != channel?.url) _openRequested = null;
        });
      }
    });
  }

  Future<void> _loadHandheld() async {
    final handheld = await SystemChannel.isHandheld();
    if (!mounted) return;
    setState(() {
      _handheld = handheld;
      _formFactorKnown = true;
    });
  }

  /// Opening a row from the list. A remote highlights a row before it opens
  /// it, and a mouse hovers it, so the details are already up by the time the
  /// viewer presses — the press plays. A finger has neither: on a phone or
  /// tablet the first tap on a film or series brings its details up, and only
  /// a second tap on the same row plays it — or, for a series, opens the
  /// episode list.
  void _activateRow(Channel channel) {
    final details = _details(channel);
    if (!_handheld || details == null || _openRequested == channel.url) {
      _openRequested = null;
      _open(channel);
      return;
    }
    _previewTimer?.cancel();
    setState(() {
      _openRequested = channel.url;
      _preview = details;
    });
  }

  /// Right from a row leaves the list for the favourites, which also puts the
  /// pane back to the grid rather than the highlighted item's details. It
  /// lands on the first favourite rather than wherever the viewer last was,
  /// since crossing from the list is a fresh start on the grid.
  void _leaveBrowserForHome() {
    _previewTimer?.cancel();
    if (_preview != null) {
      setState(() {
        _preview = null;
        _openRequested = null;
      });
    }
    _afterFrame(() {
      if (mounted) {
        _focusRegion(_homeRegion, null, preferred: _firstFavoriteFocus);
      }
    });
  }

  /// Hands the return-focus nodes to the rows the viewer left, so the browser
  /// can be rebuilt with focus where it was.
  void _markBrowserRestore() {
    _restoreBrowserUrl = _browserReturnUrl;
    _restoreEpisodeUrl = _episodeReturnUrl;
  }

  /// Left from the leftmost favourite reaches for the browser: it sits on that
  /// side when it is open, and slides in when it is not.
  void _revealBrowser() {
    if (!_browserOpen) {
      _setBrowserOpen(true);
      return;
    }
    setState(_markBrowserRestore);
    _afterFrame(() {
      if (mounted) _focusBrowser();
    });
  }

  /// Runs [action] once the next frame has been laid out, asking for that
  /// frame rather than assuming one is coming.
  ///
  /// A post-frame callback on its own only runs when something else has
  /// already marked the tree dirty. Where the work below is only a focus move
  /// — nothing rebuilds, so nothing schedules a frame — the callback would sit
  /// queued until the viewer's next press happened to draw one, which is what
  /// used to make crossing between the rows and the catalogue take two or
  /// three presses instead of one.
  static void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) => action());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Puts a lazy list back where it was. Restoring the offset before focus is
  /// what builds the row that is about to be focused.
  static void _jumpTo(ScrollController? controller, double? offset) {
    if (offset == null || controller == null || !controller.hasClients) return;
    controller.jumpTo(offset.clamp(0.0, controller.position.maxScrollExtent));
  }

  void _focusBrowser() {
    // With nothing in the list there is no first row to land on, so the
    // Live/Movies/TV switch takes the focus instead: a catalogue or a
    // recommendation list with nothing in it still has to be reachable, and
    // picking another one is the way out of it.
    final preferred = _attached(_firstRowFocus)
        ? _firstRowFocus
        : _firstFocusable(_kindSwitchRegion);
    _focusRegion(
      _browserRegion,
      (_series != null || _archive != null) && _attached(_episodeReturnFocus)
          ? _episodeReturnFocus
          : _attached(_browserReturnFocus)
          ? _browserReturnFocus
          : _browserLastFocus,
      preferred: preferred,
    );
  }

  void _endReorder() {
    _reordering = false;
    _moving = null;
  }

  /// Names the star's effect. Only live channels carry one.
  static String _favoriteLabel(Channel target, {required bool favorite}) =>
      favorite ? 'Remove from favourites' : 'Add to favourites';

  /// The menu behind a tile's menu button, long press or right-click.
  ///
  /// [favoriteTarget] is the thing the star acts on, which for an episode is
  /// its series rather than the episode itself. [canReorder] is set from the
  /// favourites grid, the only place where order can be changed.
  Future<void> _showItemMenu(
    Channel channel, {
    Channel? favoriteTarget,
    bool canReorder = false,
    bool canDismissRecommendation = false,
  }) async {
    final library = widget.library;
    final target = favoriteTarget ?? channel;
    final favorite = library.isFavorite(target.url);
    // Watched state only means something for things with a running time.
    final trackable = channel.kind == MediaKind.movie;
    final watched = library.isWatched(channel.url);
    // Anything begun can be forgotten again, which also takes a film left
    // part-way through out of In Progress.
    final begun = library.progressFor(channel.url) != null;

    final options = <(String, IconData, VoidCallback)>[
      if (canReorder)
        (
          'Reorder favourites',
          Icons.swap_horiz_rounded,
          () => setState(() => _reordering = true),
        ),
      // Only a live channel can be starred; what is worth coming back to in a
      // film or a series is what has been watched of it.
      if (Library.canFavorite(target))
        (
          _favoriteLabel(target, favorite: favorite),
          favorite ? Icons.star_rounded : Icons.star_outline_rounded,
          () => _persist(library.toggleFavorite(target)),
        ),
      if (trackable && !watched)
        (
          'Mark as watched',
          Icons.check_circle_rounded,
          () => unawaited(_markWatched(channel, series: favoriteTarget)),
        ),
      if (trackable && begun)
        (
          'Mark as unwatched',
          Icons.remove_circle_outline_rounded,
          () => _persist(library.markUnwatched(channel.url)),
        ),
      // Finishing a series off in one go. The episode list is fetched when it
      // is not already known, so this works on a series never opened.
      if (channel.kind == MediaKind.series &&
          !library.isSeriesWatched(channel.url))
        (
          'Mark as watched',
          Icons.done_all_rounded,
          () => unawaited(_markSeriesWatched(channel)),
        ),
      // Starting a series over. Offered on the series itself rather than on
      // its episodes, and only once it has been opened, since until then its
      // episodes — and so what there is to forget — are not known.
      if (channel.kind == MediaKind.series &&
          library.hasSeriesProgress(channel.url))
        (
          'Mark all as unwatched',
          Icons.remove_circle_outline_rounded,
          () => _persist(library.markSeriesUnwatched(channel.url)),
        ),
      // Catching up on a series: everything from the start to here at once.
      if (_episodeIndexOf(channel) > 0)
        (
          'Mark all up to here as watched',
          Icons.playlist_add_check_rounded,
          () => unawaited(_markEpisodesThrough(channel)),
        ),
      // Offered only from the Recommended category, since that is the only
      // list a dismissal takes something out of.
      if (canDismissRecommendation)
        (
          'Not interested',
          Icons.not_interested_rounded,
          () => _persist(library.markNotInterested(channel.url)),
        ),
      (
        _episodeIndexOf(channel) >= 0
            ? 'Episode info'
            : target.kind == MediaKind.series
            ? 'Series info'
            : 'Info',
        Icons.info_outline_rounded,
        () => _showInfo(channel),
      ),
    ];

    final chosen = await showDialog<VoidCallback>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(channel.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        children: [
          for (final (index, option) in options.indexed)
            ListTile(
              key: Key('menu-option-$index'),
              autofocus: index == 0,
              leading: Icon(option.$2),
              title: Text(option.$1),
              onTap: () => Navigator.pop(context, option.$3),
            ),
        ],
      ),
    );
    chosen?.call();
  }

  Future<void> _markWatched(Channel channel, {Channel? series}) async {
    await _persist(widget.library.markWatched(channel.url));
    // A film watched leaves the recommendations and seeds new ones. Another
    // episode of a series already being watched changes neither, unless it
    // was the last of them.
    if (series == null || widget.library.isSeriesWatched(series.url)) {
      _reloadRecommendationsSoon();
    }
  }

  Timer? _recommendationReload;

  /// Reloads the recommendations once the screen has settled. Matching them
  /// against the catalogue is real work on a TV stick, and done as the
  /// player closed it held Back up.
  void _reloadRecommendationsSoon() {
    _recommendationReload?.cancel();
    _recommendationReload = Timer(const Duration(seconds: 3), () {
      _recommendationReload = null;
      if (mounted) _reloadRecommendations();
    });
  }

  /// Marks every episode of [series] watched. A series that has never been
  /// opened has no known episodes, so the provider is asked for them first —
  /// and the answer is remembered, as opening it would have done.
  Future<void> _markSeriesWatched(Channel series) async {
    var episodes = widget.library.knownEpisodesForSeries(series.url);
    if (episodes == null || episodes.isEmpty) {
      final account = widget.library.account;
      if (account == null || series.seriesId == null) {
        _message('Sign in with Xtream Codes again to load this series.');
        return;
      }
      try {
        final load = widget.seriesLoader ?? _loadSeriesEpisodes;
        episodes = await load(account, series.seriesId!);
        if (!mounted) return;
        await widget.library
            .rememberSeriesEpisodes(series.url, episodes)
            .catchError((Object _) {});
      } on XtreamException catch (error) {
        _message(error.message);
        return;
      } catch (_) {
        _message('Unable to load this series.');
        return;
      }
    }
    if (episodes.isEmpty) {
      _message('This series lists no episodes to mark.');
      return;
    }
    await _persist(
      widget.library.markManyWatched(episodes.map((episode) => episode.url)),
    );
    _reloadRecommendations();
  }

  Future<void> _markEpisodesThrough(Channel channel) async {
    final episodes = _episodes;
    final series = _series;
    if (episodes == null || series == null) return;
    final index = _episodeIndexOf(channel);
    if (index < 0) return;
    final watched = episodes.take(index + 1).toList();
    await _persist(
      widget.library.markManyWatched(watched.map((episode) => episode.url)),
    );
    _reloadRecommendations();
  }

  /// What to show beside the browser for [channel]: a live channel has no
  /// details worth a pane, so the favourites stay where they are.
  static Channel? _details(Channel channel) =>
      channel.kind == MediaKind.live ? null : channel;

  /// Where [channel] sits in the open series, or -1 when it is not an episode
  /// of it.
  int _episodeIndexOf(Channel channel) =>
      _episodes?.indexWhere((episode) => episode.url == channel.url) ?? -1;

  /// The details pane for [channel]: beside the browser on a wide screen, and
  /// sharing the screen with it on a phone.
  Widget _infoPanel(Channel channel) => MediaInfoPanel(
    key: ValueKey(channel.url),
    channel: channel,
    library: widget.library,
    loader: widget.infoLoader ?? _loadMediaInfo,
    tmdb: _tmdbDetails,
    onOpenTitle: _openFromCredits,
    isEpisode: _episodeIndexOf(channel) >= 0,
    recommendation: _recommendedView
        ? _recommendations.subtitleFor(_scope, channel)
        : null,
  );

  Future<void> _showInfo(Channel channel) => showDialog<void>(
    context: context,
    builder: (dialog) => MediaInfoDialog(
      channel: channel,
      library: widget.library,
      loader: widget.infoLoader ?? _loadMediaInfo,
      tmdb: _tmdbDetails,
      // The dialog was how the filmography was reached, so it closes behind
      // the title opened out of it rather than staying over the details.
      onOpenTitle: (opened, from) {
        Navigator.pop(dialog);
        _openFromHome(opened, from: from);
      },
      isEpisode: _episodeIndexOf(channel) >= 0,
    ),
  );

  Future<List<UpcomingItem>> _searchUpcoming(String query) async {
    final injected = widget.upcomingSearchLoader;
    if (injected != null) return injected(query);
    final client = http.Client();
    try {
      return await TmdbApi(
        client,
        readAccessToken: widget.tmdbCredentials.readAccessToken,
        apiKey: widget.tmdbCredentials.apiKey,
      ).searchUpcoming(query);
    } finally {
      client.close();
    }
  }

  Future<void> _showUpcomingSearch() async {
    if (!widget.tmdbCredentials.configured &&
        widget.upcomingSearchLoader == null &&
        !TmdbApi.configured) {
      _message('TMDB access has not been configured for this build.');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _UpcomingSearchDialog(
        library: widget.library,
        search: _searchUpcoming,
        persist: _persist,
      ),
    );
  }

  Future<void> _showUpcoming(UpcomingItem item) => showDialog<void>(
    context: context,
    builder: (_) => MediaInfoDialog(
      channel: _upcomingChannel(item),
      library: widget.library,
      tmdb: _tmdbDetails,
    ),
  );

  Future<void> _removeUpcoming(UpcomingItem item) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove from Upcoming?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove == true) await _persist(widget.library.removeUpcoming(item));
  }

  /// What can be learned about the stream's frame rate without opening the
  /// stream itself: an episode carries it from the series listing, a film is
  /// worth one metadata request, and an HLS playlist declares it outright.
  Future<double?> _frameRateOf(Channel channel) async {
    final known = channel.frameRate;
    if (known != null) return known;
    final account = widget.library.account;
    final client = http.Client();
    try {
      if (account != null &&
          channel.streamId != null &&
          channel.metadata['episode'] != 'true') {
        final reported = await XtreamApi(
          client,
        ).videoFrameRate(account, channel);
        if (reported != null) return reported;
      }
      return await fetchHlsFrameRate(client, channel.url, channel.headers);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Puts the display into the right refresh rate for [channel]: the one the
  /// viewer chose for it if they ever did, and otherwise the family its own
  /// frame rate belongs to. A stream nothing can answer for leaves the display
  /// as it is, and the viewer can settle it from the player's own menu.
  Future<void> _matchDisplay(Channel channel, double? playerFrameRate) async {
    final chosen = widget.library.displayRateFor(channel.url);
    if (chosen != null) {
      final matched = await SystemChannel.setRefreshRate(chosen);
      _reportDisplay(matched ? '${_rate(chosen)}Hz' : null);
      return;
    }
    final fps = playerFrameRate ?? await _frameRateOf(channel);
    if (fps == null || !mounted || _selected?.url != channel.url) {
      _reportDisplay(null);
      return;
    }
    final matched = await SystemChannel.matchFrameRate(fps);
    final refreshRate = SystemChannel.preferredRefreshRate(fps);
    // The rate is shown even when the display could not be moved to it, so a
    // stream whose rate is not known at all is telling by its absence.
    _reportDisplay(
      matched && refreshRate != null
          ? '${_rate(fps)}fps · ${_rate(refreshRate)}Hz'
          : '${_rate(fps)}fps',
    );
  }

  void _reportDisplay(String? summary) {
    if (mounted) _playbackController.reportDisplayMatch(summary);
  }

  /// 50 rather than 50.000, 59.94 rather than 59.940, and 23.976 in full.
  static String _rate(double value) =>
      value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

  /// Lets the viewer settle the refresh rate themselves when nothing can say
  /// what the stream runs at, or when the answer was wrong. The choice is kept
  /// against the stream for good.
  Future<void> _chooseDisplayRate(Channel channel) async {
    final rates = _displayRates;
    final current = widget.library.displayRateFor(channel.url);
    final chosen = await showDialog<({double? rate})>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Display refresh rate'),
        children: [
          for (final (index, rate) in <double?>[null, ...rates].indexed)
            ListTile(
              key: Key('refresh-rate-$index'),
              autofocus: rate == current,
              leading: Icon(
                rate == current
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(rate == null ? 'Automatic' : '${_rate(rate)}Hz'),
              subtitle: rate == null && _playbackController.displayMatch != null
                  ? Text('Now showing ${_playbackController.displayMatch}')
                  : null,
              onTap: () => Navigator.pop(context, (rate: rate)),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    await _persist(widget.library.setDisplayRate(channel.url, chosen.rate));
    if (!mounted) return;
    if (chosen.rate == null) {
      // Back to automatic: work it out again, and hand the display back if
      // nothing can say what the stream runs at.
      await SystemChannel.clearFrameRate();
      await _matchDisplay(channel, null);
      return;
    }
    final matched = await SystemChannel.setRefreshRate(chosen.rate!);
    _reportDisplay(matched ? '${_rate(chosen.rate!)}Hz' : null);
  }

  Future<void> _showSubtitleSettings(Channel channel) async {
    final mediaKey = _selectedSeries?.url ?? channel.url;
    var preference = widget.library.subtitlePreferencesFor(mediaKey);
    // The controls' fade timer normally hands focus back to the video. While
    // this modal is open that would strand a remote user inside an unfocused
    // dialog, so the timer stands down until the route has closed.
    _controlsTimer?.cancel();
    _controlsTimer = null;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black26,
      builder: (dialogContext) => _SubtitleSettingsDialog(
        controller: _playbackController,
        initial: preference,
        onPreview: (value) {
          preference = value;
          unawaited(
            _playbackController.setSubtitleAppearance(
              textScale: value.textScale,
              verticalPosition: value.verticalPosition,
            ),
          );
        },
        onPersist: (value) {
          preference = value;
          unawaited(
            widget.library
                .setSubtitlePreferences(mediaKey, value)
                .catchError((Object _) {}),
          );
        },
      ),
    );
    if (mounted && _selected?.url == channel.url) {
      // Closing a modal can recreate Android's platform view. Reassert the
      // final preview immediately so captions cannot fall back to defaults.
      await _playbackController.setSubtitleAppearance(
        textScale: preference.textScale,
        verticalPosition: preference.verticalPosition,
      );
      _showControls();
    }
  }

  Future<MediaInfo> _loadMediaInfo(
    XtreamAccount account,
    Channel channel,
  ) async {
    final client = http.Client();
    try {
      return await XtreamApi(client).mediaInfo(account, channel);
    } finally {
      client.close();
    }
  }

  /// Leaves whatever the catalogue has drilled into: a series' episodes or a
  /// channel's archive.
  void _closeSeries() {
    _series = null;
    _episodes = null;
    _episodeError = null;
    _archive = null;
    _programmes = null;
    _programmeError = null;
  }

  void _closeSeriesAndRestore() {
    final offset = _seriesReturnOffset;
    setState(() {
      _closeSeries();
      _markBrowserRestore();
    });
    _afterFrame(() {
      if (!mounted) return;
      _jumpTo(_browserScroll, offset);
      _afterFrame(() {
        if (mounted) _focusBrowser();
      });
    });
  }

  /// Opens what a home-screen card stands for.
  ///
  /// A live channel has nothing worth describing, so it plays. Anything else
  /// shows what it is first: a film with a button to play it, a series with
  /// its episodes beside the description.
  void _openFromHome(
    Channel channel, {
    int? row,
    String? rowKey,
    PersonLink? from,
  }) {
    if (channel.kind == MediaKind.live) {
      // A live channel plays rather than showing details, but the card is
      // still where the viewer came from: leaving the player lands on it.
      setState(() => _markHomeReturn(channel, row: row, rowKey: rowKey));
      _open(channel);
      return;
    }
    setState(() {
      // Only the first of them was opened from somewhere else; the ones over
      // it were opened from the details below, which is where Back leads.
      if (_detailStack.isEmpty) {
        _detailFromBrowser = _browserOpen;
        _detailBrowserGroup = _browserOpen ? _group : null;
        _markHomeReturn(channel, row: row, rowKey: rowKey);
      }
      _detailStack.add((channel: channel, from: from));
      // The details take the screen, so the catalogue stands down; it is one
      // press of Browse All away again once they are left.
      _browserOpen = false;
      _preview = null;
      _openRequested = null;
      _endReorder();
    });
    if (channel.kind == MediaKind.series) {
      unawaited(_openSeries(channel, inBrowser: false));
    }
  }

  /// Opens a title picked out of a person's filmography, remembering that
  /// list as where it was reached from.
  void _openFromCredits(Channel channel, PersonLink? from) =>
      _openFromHome(channel, from: from);

  /// Notes the card the home rows were left from. Both directions are
  /// remembered — how far down the rows the viewer was, and how far along the
  /// one they opened this from — because both have to be put back before the
  /// card exists to land on.
  void _markHomeReturn(Channel channel, {int? row, String? rowKey}) {
    _homeReturnOffset = _homeScroll.hasClients ? _homeScroll.offset : null;
    final rowScroll = rowKey == null ? null : _rowScrolls[rowKey];
    _homeReturnRowOffset = (rowScroll?.hasClients ?? false)
        ? rowScroll!.offset
        : null;
    _restoreHomeUrl = channel.url;
    _restoreHomeRow = row;
    _restoreHomeRowKey = rowKey;
  }

  /// Puts the rows back as they were and hands focus to the card that was
  /// opened from them.
  void _restoreHomeCard() {
    final offset = _homeReturnOffset;
    final rowKey = _restoreHomeRowKey;
    final rowOffset = _homeReturnRowOffset;
    _afterFrame(() {
      if (!mounted) return;
      _jumpTo(_homeScroll, offset);
      // The row is a lazy list too, so putting it back where it was is what
      // builds the card the focus is about to be handed to.
      if (rowKey != null) _jumpTo(_rowScrolls[rowKey], rowOffset);
      // The card builds during the scroll, so focus waits one more frame.
      _afterFrame(() {
        if (!mounted) return;
        _focusRegion(
          _homeRegion,
          _attached(_homeReturnFocus) ? _homeReturnFocus : _homeLastFocus,
          preferred: _firstFavoriteFocus,
        );
      });
    });
  }

  /// Takes the top details off: back to the details underneath them, or to
  /// wherever the first of them was opened from.
  void _closeDetail() {
    final left = _detailStack.isEmpty ? null : _detailStack.last;
    setState(() {
      if (_detailStack.isNotEmpty) _detailStack.removeLast();
      _closeSeries();
    });
    final beneath = _detail;
    if (beneath != null && beneath.kind == MediaKind.series) {
      // A series shows its own episodes beside its description, and those
      // were torn down with the details that covered it.
      unawaited(_openSeries(beneath, inBrowser: false));
    }
    // The list it was opened out of goes back up, over whatever is beneath.
    // Nothing behind it is given the focus while it is there: the list is
    // what the viewer came back to, and a home row reaching for the focus
    // from under it would take the remote off it.
    if (left?.from case final origin?) {
      unawaited(
        showPersonFilmography(
          context,
          person: origin.person,
          directing: origin.directing,
          tmdb: _tmdbDetails,
          onOpen: _openFromCredits,
        ).then((_) {
          // Leaving the list falls through to whatever it was opened over,
          // unless it was left by opening something else.
          if (mounted && _detail == null) _restoreBehindDetails();
        }),
      );
      return;
    }
    if (beneath != null) return;
    _restoreBehindDetails();
  }

  /// Puts the viewer back where the first of the details was opened from:
  /// the catalogue on the category it was showing, or the home rows on the
  /// card itself.
  void _restoreBehindDetails() {
    if (_detailFromBrowser) {
      _detailFromBrowser = false;
      _setBrowserOpen(true, group: _detailBrowserGroup);
      return;
    }
    _restoreHomeCard();
  }

  /// Opens a channel, film or episode. A series is a folder, so it drills the
  /// browser into its episode list instead.
  void _open(Channel channel) {
    if (channel.kind == MediaKind.series) {
      unawaited(_openSeries(channel));
      return;
    }
    // Noted as it is opened rather than when it is left: a channel put on and
    // flicked straight past is still one the viewer was just on, and is the
    // one they are most likely to want back.
    unawaited(widget.library.recordLiveView(channel).catchError((Object _) {}));
    // The player replaces the whole screen, so the lists behind it are torn
    // down; their positions are only readable now.
    _playerBrowserOffset = _browserScroll.hasClients
        ? _browserScroll.offset
        : null;
    _playerEpisodeOffset = _episodeScroll.hasClients
        ? _episodeScroll.offset
        : null;
    setState(() {
      _selected = channel;
      // An episode's favourite acts on the series it came from, so the player
      // has to remember which series it was opened out of.
      _selectedSeries =
          (_episodes?.any((episode) => episode.url == channel.url) ?? false)
          ? _series
          // An episode opened from In Progress was not opened out of a
          // series list, so the library is asked which series it belongs
          // to; the player's star acts on that rather than on the episode.
          : widget.library.seriesForEpisode(channel.url);
      if (_selectedSeries != null) _episodeReturnUrl = channel.url;
      _resumeAt = widget.library.resumePoint(channel.url);
      _watchedBeforePlayback = widget.library.isWatched(channel.url);
      _watchedThresholdReached = false;
      _upcomingClearedForPlayback = false;
      _endReorder();
    });
    _setImmersive(true);
    // Nothing is synced while something plays: the remote has to be
    // answered at once, and progress goes as soon as it stops.
    widget.sync?.playing = true;
    // A television's sleep timer counts button presses, not playback.
    unawaited(SystemChannel.keepScreenOn(true));
    // The controls open focused on a button, so left and right have somewhere
    // to go from the moment they appear. Focus otherwise died with the list
    // the viewer just left, leaving the bar up but inert.
    _showControls(takeFocus: true);
  }

  /// Playback controls fade out so they do not sit over the picture; any key,
  /// tap or pointer movement brings them back.
  void _showControls({bool takeFocus = false}) {
    _controlsTimer?.cancel();
    _controlsTimer = null;
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    if (takeFocus) {
      _afterFrame(() {
        if (!mounted || !_controlsVisible) return;
        // Before the bar has built there is no button to land on, and focus
        // has to go somewhere: the player itself answers the remote's keys,
        // retry included.
        if (_playerPlayFocus.context != null) {
          _playerPlayFocus.requestFocus();
        } else {
          _playerFocus.requestFocus();
        }
      });
    }
    // A failed stream keeps its controls up: there is nothing to watch behind
    // them, and the viewer needs a way out.
    if (_playerError) return;
    _controlsTimer = Timer(const Duration(seconds: 4), _hideControls);
  }

  void _onPlayerError(bool hasError) {
    if (!mounted || _playerError == hasError) return;
    setState(() => _playerError = hasError);
    if (hasError) {
      _showControls();
    } else {
      _showControls(takeFocus: false);
    }
  }

  void _retryPlayback() {
    setState(() {
      _retryToken++;
      _playerError = false;
    });
    _showControls();
  }

  void _hideControls() {
    _controlsTimer?.cancel();
    _controlsTimer = null;
    if (!mounted || _selected == null || !_controlsVisible) return;
    setState(() => _controlsVisible = false);
    // The buttons stop being focusable, so the player itself takes the keys.
    _playerFocus.requestFocus();
  }

  void _closePlayer() {
    // Syncing waits until the screen behind the player has settled.
    widget.sync?.playing = false;
    // The player reports where it stopped as it is taken down, in the frame
    // this one schedules; that is the position kept.
    _afterFrame(() => unawaited(widget.library.flushProgress()));
    _scrubTo = null;
    _scrubCommitTimer?.cancel();
    _scrubCommitTimer = null;
    _controlsTimer?.cancel();
    _controlsTimer = null;
    final browserOffset = _playerBrowserOffset;
    final episodeOffset = _playerEpisodeOffset;
    final channel = _selected;
    final series = _selectedSeries;
    final newlyWatched =
        channel != null &&
        channel.kind == MediaKind.movie &&
        !_watchedBeforePlayback &&
        _watchedThresholdReached;
    setState(() {
      _keptPlayer = channel;
      _selected = null;
      _selectedSeries = null;
      _resumeAt = null;
      _playerError = false;
      _watchedThresholdReached = false;
      _watchedBeforePlayback = false;
      _upcomingClearedForPlayback = false;
      // The view behind the player is rebuilt from scratch, so it has to be
      // told which row the viewer came out of.
      _markBrowserRestore();
    });
    _playerClosedAt = DateTime.now();
    _closeGuard = _backGuard;
    // Counted again from when the screen behind the player is drawn: a close
    // that takes a moment must not spend the guard before the viewer has seen
    // anything, leaving an impatient second press to take them further back.
    _afterFrame(() => _playerClosedAt = DateTime.now());
    _setImmersive(false);
    unawaited(SystemChannel.keepScreenOn(false));
    // Playback hands the display back to the system as it shuts down, which
    // undoes the rate chosen for the menus.
    unawaited(_applyAppRefreshRate());
    if (newlyWatched) {
      unawaited(_markWatched(channel, series: series));
    }
    // Watching something can be the first source a recommendation row has.
    _primeHomeRows();
    if (series != null) {
      _returnToSeries(series, browserOffset);
      return;
    }
    // A live channel started from a home row goes straight to the player, so
    // the card it was started from is what closing it lands on — the rows
    // were torn down for playback and have to be put back first.
    if (!_browserOpen &&
        _detail == null &&
        channel != null &&
        _restoreHomeUrl == channel.url) {
      _restoreHomeCard();
      return;
    }
    // Otherwise focus goes back to whichever view is behind the player.
    _afterFrame(() {
      if (!mounted) return;
      if (!_browserOpen) {
        _focusRegion(
          _homeRegion,
          _homeLastFocus,
          preferred: _firstFavoriteFocus,
        );
        return;
      }
      _jumpTo(_browserScroll, browserOffset);
      _jumpTo(_episodeScroll, episodeOffset);
      // The rows build during the scroll, so focus waits one more frame.
      _afterFrame(() {
        if (mounted) _focusBrowser();
      });
    });
  }

  /// An episode played to its end leaves the player on its own. The viewer
  /// may well be reaching for Back as the credits end, so that press is
  /// absorbed for longer than usual rather than leaving the series too.
  void _onPlaybackCompleted() {
    if (mounted && _selected != null && _selectedSeries != null) {
      _closePlayer();
      _closeGuard = _completedBackGuard;
    }
  }

  /// Leaving an episode, however it was reached, always lands in the same
  /// place: its series' episode list in the TV catalogue, on the episode to
  /// watch next rather than the one just played — so finishing one, or
  /// leaving it far enough in to count as watched, moves on a row.
  void _returnToSeries(Channel series, double? browserOffset) {
    final episodes = _episodes;
    final inPlace =
        _browserOpen &&
        _detail == null &&
        _kind == MediaKind.series &&
        _series?.url == series.url &&
        episodes != null;
    if (!inPlace) {
      // Details, the home rows or another catalogue were behind the player;
      // they stand down for the series list, which lands on the episode to
      // watch next by itself once it has loaded.
      setState(() {
        _detailStack.clear();
        _detailFromBrowser = false;
        // The series' own details fill the pane beside its episodes. Left
        // empty, that pane fell back to the home rows, every one of them
        // built from scratch behind a list that was all the viewer wanted.
        _preview = series;
        _openRequested = null;
        _kind = MediaKind.series;
        _group = _defaultGroup;
        _browserOpen = true;
        _closeSeries();
        _endReorder();
      });
      unawaited(_loadSelectedGroup());
      // The episodes already known are shown at once; the provider's list
      // replaces them as it arrives, rather than holding the screen up.
      unawaited(
        _openSeries(
          series,
          known: widget.library.knownEpisodesForSeries(series.url),
        ),
      );
      return;
    }
    // The return node would hold the focus on the episode just played.
    setState(() {
      _restoreEpisodeUrl = null;
      _episodeReturnUrl = null;
      // Whatever details were beside the list stay; with none, the series'
      // own, never the home rows built behind it.
      final preview = _preview;
      if (preview == null || preview.kind == MediaKind.live) {
        _preview = series;
      }
    });
    _afterFrame(() {
      if (!mounted) return;
      _jumpTo(_browserScroll, browserOffset);
      _revealResumeEpisode(series, widget.library.resumeIndex(episodes));
    });
  }

  /// Playback hides the system bars so the picture fills a phone or TV screen.
  void _setImmersive(bool immersive) => unawaited(
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    ),
  );

  /// Reads a series' episodes and shows them: in the catalogue, or — with
  /// [inBrowser] off — in the details the home screen opened for it.
  ///
  /// [known] episodes, where given, are shown while the provider is asked,
  /// and the list lands on the episode to watch next straight away.
  Future<void> _openSeries(
    Channel series, {
    bool inBrowser = true,
    List<Channel>? known,
  }) async {
    _browserReturnUrl = series.url;
    _seriesReturnOffset = _browserScroll.hasClients ? _browserScroll.offset : 0;
    setState(() {
      _series = series;
      _episodes = known;
      _episodeError = null;
      if (inBrowser) _browserOpen = true;
      // A newly opened series opens on its resume episode, not on a row left
      // over from the series before it.
      _restoreEpisodeUrl = null;
      _episodeReturnUrl = null;
      _endReorder();
    });
    if (known != null) {
      _revealResumeEpisode(series, widget.library.resumeIndex(known));
    }
    // The episode list autofocuses its back button as it builds.
    final account = widget.library.account;
    if (account == null || series.seriesId == null) {
      setState(
        () => _episodeError =
            'Sign in with Xtream Codes again to load this series.',
      );
      return;
    }
    try {
      final load = widget.seriesLoader ?? _loadSeriesEpisodes;
      final episodes = await load(account, series.seriesId!);
      // The user may have moved on while the request was in flight.
      if (!mounted || _series?.url != series.url) return;
      setState(() => _episodes = episodes);
      // Remembering the episode list lets the home screen show how far through
      // the series the viewer is, without asking the provider again.
      unawaited(
        widget.library
            .rememberSeriesEpisodes(series.url, episodes)
            .catchError((Object _) {}),
      );
      // Shown from what was known, the list already landed; it is not pulled
      // back from wherever the viewer has moved to since.
      if (known == null) {
        _revealResumeEpisode(series, widget.library.resumeIndex(episodes));
      }
    } on XtreamException catch (error) {
      if (mounted && _series?.url == series.url) {
        setState(() => _episodeError = error.message);
      }
    } catch (_) {
      if (mounted && _series?.url == series.url) {
        setState(() => _episodeError = 'Unable to load this series.');
      }
    }
  }

  /// Opens [channel]'s archive in the catalogue: the programmes it can replay,
  /// newest first, fetched from the provider as it opens.
  Future<void> _openArchive(Channel channel) async {
    _browserReturnUrl = channel.url;
    _seriesReturnOffset = _browserScroll.hasClients ? _browserScroll.offset : 0;
    setState(() {
      _closeSeries();
      _archive = channel;
      _restoreEpisodeUrl = null;
      _episodeReturnUrl = null;
      _endReorder();
    });
    _afterFrame(() {
      if (_episodeScroll.hasClients) _episodeScroll.jumpTo(0);
    });
    // The programme list autofocuses its back button as it builds.
    final account = widget.library.account;
    if (account == null) {
      setState(
        () => _programmeError =
            'Sign in with Xtream Codes again to load catch-up.',
      );
      return;
    }
    try {
      final load = widget.catchupLoader ?? _loadCatchup;
      final programmes = await load(account, channel);
      if (!mounted || _archive?.url != channel.url) return;
      setState(() => _programmes = programmes);
      // The newest programme is the likeliest to be wanted, and the list
      // leads with it.
      _afterFrame(() {
        if (mounted && _archive?.url == channel.url) {
          _resumeFocus.requestFocus();
        }
      });
    } on XtreamException catch (error) {
      if (mounted && _archive?.url == channel.url) {
        setState(() => _programmeError = error.message);
      }
    } catch (_) {
      if (mounted && _archive?.url == channel.url) {
        setState(() => _programmeError = 'Unable to load catch-up.');
      }
    }
  }

  Future<List<Channel>> _loadCatchup(
    XtreamAccount account,
    Channel channel,
  ) async {
    final client = http.Client();
    try {
      return await XtreamApi(client).catchupProgrammes(account, channel);
    } finally {
      client.close();
    }
  }

  /// Scrolls the episode list to the episode to watch next, then focuses it.
  ///
  /// The list is lazy, so the row has to be scrolled into range before it
  /// exists to take focus. A fixed row height makes that offset exact.
  void _revealResumeEpisode(Channel series, int index) {
    // The row is chosen here and stays chosen. Followed from the resume
    // index as the list rebuilt, the node changed rows whenever an episode
    // was marked watched — taking the focus with it, out of the row the
    // viewer was on and back to wherever it had been before.
    final episodes = _episodes;
    if (episodes != null && index < episodes.length) {
      setState(() => _resumeFocusUrl = episodes[index].url);
    }
    _afterFrame(() {
      if (!mounted || _series?.url != series.url) return;
      if (_episodeScroll.hasClients) {
        _episodeScroll.jumpTo(
          (index * _episodeExtent).clamp(
            0.0,
            _episodeScroll.position.maxScrollExtent,
          ),
        );
      }
      // The row builds during the scroll, so focus waits one more frame.
      _afterFrame(() {
        if (mounted && _series?.url == series.url) _resumeFocus.requestFocus();
      });
    });
  }

  Future<List<Channel>> _loadSeriesEpisodes(
    XtreamAccount account,
    String seriesId,
  ) async {
    final client = http.Client();
    try {
      return await XtreamApi(client).seriesEpisodes(account, seriesId);
    } finally {
      client.close();
    }
  }

  /// Moves the favourite shown at [from] to position [to], keeping it picked
  /// up so a remote or keyboard can carry on nudging it along.
  void _moveFavorite(int from, int to) {
    final favorites = widget.library.favoriteChannels;
    if (from < 0 || from >= favorites.length) return;
    final target = to.clamp(0, favorites.length - 1);
    if (target == from) return;
    _persist(
      widget.library.moveFavorite(favorites[from].url, favorites[target].url),
    );
    setState(() {
      if (_moving != null) _moving = target;
    });
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _persist(Future<void> operation) async {
    try {
      await operation;
    } catch (_) {
      _message(
        'Your changes could not be saved. They will be lost when the app closes.',
      );
    }
  }

  Future<String?> _askUrl({required bool playlist}) async {
    final controller = TextEditingController();
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(playlist ? 'Import a playlist' : 'Open a stream'),
        content: SizedBox(
          width: 440,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  playlist
                      ? 'Paste the M3U playlist URL from your provider. Importing replaces your current channel list.'
                      : 'Paste an HTTP or HTTPS video URL. This adds the stream to your library.',
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'URL',
                    hintText: 'https://…',
                  ),
                  validator: (value) => networkUri(value ?? '') == null
                      ? 'Enter a valid HTTP or HTTPS URL.'
                      : null,
                  onFieldSubmitted: (_) {
                    if (form.currentState!.validate()) {
                      Navigator.pop(context, controller.text.trim());
                    }
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: Text(playlist ? 'Import' : 'Open'),
          ),
        ],
      ),
    );
    // Dialog transition can briefly retain its text field after pop.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();
    return result;
  }

  Future<void> _import({required bool fromFile}) async {
    if (_busy) return;
    String? url;
    if (!fromFile) {
      url = await _askUrl(playlist: true);
      if (url == null || !mounted) return;
    }
    setState(() => _busy = true);
    final client = http.Client();
    try {
      String contents;
      String name;
      Uri? base;
      const maxBytes = 10 * 1024 * 1024;
      if (fromFile) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['m3u', 'm3u8'],
          withData: true,
        );
        if (result == null) return;
        final file = result.files.single;
        if (file.size > maxBytes) {
          throw const FormatException('Choose a playlist smaller than 10 MB.');
        }
        final bytes = file.bytes ?? await File(file.path!).readAsBytes();
        contents = utf8.decode(bytes, allowMalformed: true);
        name = file.name;
      } else {
        base = Uri.parse(url!);
        final response = await client
            .send(http.Request('GET', base))
            .timeout(const Duration(seconds: 20));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw FormatException(
            'The playlist server returned HTTP ${response.statusCode}.',
          );
        }
        final bytes = <int>[];
        await (() async {
          await for (final chunk in response.stream) {
            bytes.addAll(chunk);
            if (bytes.length > maxBytes) {
              throw const FormatException(
                'Choose a playlist smaller than 10 MB.',
              );
            }
          }
        })().timeout(const Duration(seconds: 30));
        contents = utf8.decode(bytes, allowMalformed: true);
        name = base.host;
      }
      final channels = parseM3u(contents, base: base);
      if (!mounted) return;
      setState(() {
        _selected = null;
        _kind = MediaKind.live;
        _group = _defaultGroup;
        _closeSeries();
        _endReorder();
        _search.clear();
      });
      await _persist(widget.library.replace(channels, name));
      _reloadRecommendations();
      _message('${channels.length} channels imported.');
    } on FormatException catch (error) {
      _message(error.message);
    } catch (_) {
      _message(
        'Unable to import the playlist. Check the URL, file, or internet connection.',
      );
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Settings has signed the device out: nothing it showed is left, so the
  /// screen starts over and asks for a login, as a first run does.
  void _accountDeleted() {
    if (!mounted) return;
    setState(() {
      _selected = null;
      _kind = MediaKind.live;
      _group = _defaultGroup;
      _closeSeries();
      _endReorder();
      _search.clear();
      _browserOpen = false;
    });
    _reloadRecommendations();
    _afterFrame(() {
      if (mounted) unawaited(_importXtream());
    });
  }

  Future<void> _importXtream() async {
    if (_busy) return;

    try {
      final result = await showDialog<XtreamImport>(
        context: context,
        barrierDismissible: false,
        builder: (_) => XtreamLoginDialog(loader: widget.xtreamLoader),
      );
      if (!mounted || result == null) return;
      setState(() {
        _busy = true;
        _selected = null;
        _kind = MediaKind.live;
        _group = _defaultGroup;
        _closeSeries();
        _endReorder();
        _search.clear();
      });
      await _persist(
        widget.library.replace(
          result.channels,
          result.sourceName,
          account: result.account,
        ),
      );
      _reloadRecommendations();
      final parts = [
        '${result.countOf(MediaKind.live)} live',
        if (result.countOf(MediaKind.movie) > 0)
          '${result.countOf(MediaKind.movie)} movies',
        if (result.countOf(MediaKind.series) > 0)
          '${result.countOf(MediaKind.series)} series',
      ];
      _message('Imported ${parts.join(', ')}.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Drops the stored recommendation matches and asks for them again.
  ///
  /// Both what was watched and what the catalogue holds decide them, so this
  /// answers a change in either. The asking matters: the home shows every
  /// recommendation row at once, and a row whose matches were only dropped
  /// would leave the screen until the app was restarted.
  void _reloadRecommendations() {
    _recommendations.invalidate();
    if (_recommendedView) {
      unawaited(_recommendations.load(_scope, force: true));
    }
    _primeHomeRows();
  }

  Future<void> _openStream() async {
    final url = await _askUrl(playlist: false);
    if (url == null || !mounted) return;
    final channel = Channel(
      name: 'Stream ${widget.library.channels.length + 1}',
      url: url,
      group: 'Direct streams',
    );
    await _persist(widget.library.add(channel));
    if (mounted) {
      setState(() {
        _selected = channel;
        _kind = MediaKind.live;
        _group = _defaultGroup;
        _closeSeries();
        _endReorder();
        _search.clear();
      });
      widget.sync?.playing = true;
    }
  }

  /// Capture the screen that owns this callback. A delayed notification from
  /// playback must never become an exit request after playback has closed.
  PopInvokedWithResultCallback<Object?> _backCallback() {
    final fromHome =
        _selected == null &&
        _detail == null &&
        _series == null &&
        _archive == null &&
        !_browserOpen &&
        !_reordering &&
        _moving == null;
    return (didPop, result) {
      if (!didPop && ModalRoute.of(context)?.isCurrent == true) {
        _handleBack(allowExit: fromHome);
      }
    };
  }

  void _handleBack({bool allowExit = false}) {
    final closed = _playerClosedAt;
    if (_selected == null &&
        closed != null &&
        DateTime.now().difference(closed) < _closeGuard) {
      // Still the press that left the player, not one meant for the browser.
      return;
    }
    if (_moving != null) {
      setState(() => _moving = null);
    } else if (_reordering) {
      setState(_endReorder);
    } else if (_selected != null) {
      // Back with the controls up puts them away, and the next one leaves.
      // A failed stream keeps its controls up, and has nothing to go back to.
      if (_controlsVisible && !_playerError) {
        _hideControls();
      } else {
        _closePlayer();
      }
    } else if (_detail != null) {
      // The details hold a series' episode list of their own, so they are
      // asked before the catalogue's.
      _closeDetail();
    } else if (_series != null || _archive != null) {
      _closeSeriesAndRestore();
    } else if (_browserOpen) {
      _setBrowserOpen(false);
    } else if (allowExit) {
      _countExitPress();
    }
  }

  /// Set as the player takes a Back press, so that the release which follows
  /// is claimed too, wherever focus has gone by then. Android turns a Back
  /// release nobody claimed into a second Back of its own; a press that
  /// closed the player left its release to arrive after the player, and its
  /// key handler, were gone, and that second Back took the viewer out of the
  /// episode list they had just come back to.
  bool _claimBackRelease = false;

  /// Sees every key before the focused widgets do.
  bool _onHardwareKey(KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.escape &&
        key != LogicalKeyboardKey.goBack &&
        key != LogicalKeyboardKey.browserBack) {
      return false;
    }
    if (event is KeyDownEvent) {
      // Whoever takes this press decides afresh about its release.
      _claimBackRelease = false;
      return false;
    }
    if (event is KeyUpEvent && _claimBackRelease) {
      _claimBackRelease = false;
      return true;
    }
    return false;
  }

  /// A remote's Back is pressed often and without looking, so it takes this
  /// many on the home screen, each soon after the last, to ask about leaving.
  static const _backsToExit = 2;
  static const _exitPressWindow = Duration(seconds: 3);
  int _exitPresses = 0;
  DateTime? _lastExitPress;

  void _countExitPress() {
    final now = DateTime.now();
    final last = _lastExitPress;
    if (last == null || now.difference(last) > _exitPressWindow) {
      _exitPresses = 0;
    }
    _lastExitPress = now;
    if (++_exitPresses < _backsToExit) return;
    _exitPresses = 0;
    _lastExitPress = null;
    unawaited(_confirmExit());
  }

  Future<void> _confirmExit() => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) SystemNavigator.pop();
      },
      child: AlertDialog(
        title: const Text('Exit IPTV?'),
        content: const Text(
          'Press Back again to exit the app, or choose Cancel to stay.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.library, _recommendations]),
    builder: (context, _) => PopScope(
      // Every Back is handled so the root screen can require confirmation.
      canPop: false,
      onPopInvokedWithResult: _backCallback(),
      // The group spans the app bar as well as the body, so the directional
      // buttons can reach the title bar controls from the content below.
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: _withPlayer(
          Scaffold(
            resizeToAvoidBottomInset: _browserOpen,
            body: SafeArea(
              child: Column(
                children: [
                  if (_busy) const LinearProgressIndicator(minHeight: 2),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final sideBySide = constraints.maxWidth >= 900;
                        // Sized from the window, not from the pane the
                        // grid lands in, so showing the browser leaves the
                        // same tiles in the same places, only smaller.
                        final columns = (constraints.maxWidth / 150)
                            .floor()
                            .clamp(2, 12);
                        // Do not filter/build the sidebar when it is closed
                        // or hidden behind a detail page.
                        Widget browser() => Focus(
                          focusNode: _browserRegion,
                          child: _channelBrowser(sideBySide: sideBySide),
                        );
                        Widget mainView() {
                          // Nothing imported yet: the heading still carries
                          // Settings and the + menu, which are the only way
                          // to a library at all.
                          if (widget.library.channels.isEmpty) {
                            return Focus(
                              focusNode: _homeRegion,
                              child: Column(
                                children: [
                                  _homeHeader(),
                                  Expanded(child: _emptyLibrary()),
                                ],
                              ),
                            );
                          }
                          if (sideBySide) {
                            return Row(
                              children: [
                                if (_browserOpen) ...[
                                  SizedBox(
                                    width: constraints.maxWidth >= 1400
                                        ? 430
                                        : 370,
                                    child: browser(),
                                  ),
                                  const VerticalDivider(width: 1),
                                ],
                                Expanded(child: _homeBeside(columns)),
                              ],
                            );
                          }
                          // The browser covers a phone screen, so it replaces the
                          // home view rather than squeezing beside it. The
                          // details of the row the viewer tapped share that
                          // screen — beside the list in landscape, under it
                          // in portrait — so the row stays in reach for the
                          // tap that opens it.
                          if (_browserOpen) {
                            final preview = _preview;
                            if (preview == null ||
                                preview.kind == MediaKind.live) {
                              return browser();
                            }
                            final panel = _infoPanel(preview);
                            return constraints.maxWidth >= constraints.maxHeight
                                ? Row(
                                    children: [
                                      Expanded(child: browser()),
                                      const VerticalDivider(width: 1),
                                      Expanded(child: panel),
                                    ],
                                  )
                                : Column(
                                    children: [
                                      Expanded(child: browser()),
                                      const Divider(height: 1),
                                      Expanded(child: panel),
                                    ],
                                  );
                          }
                          return Focus(
                            focusNode: _homeRegion,
                            child: _favoritesHome(columns: columns),
                          );
                        }

                        // The details of a card the viewer opened take
                        // the whole screen: the catalogue stood down as
                        // they were opened, and a series shows its own
                        // episodes here rather than in the sidebar. What
                        // they cover stays built beneath them — hidden,
                        // out of reach of focus, and the same widget for
                        // as long as they are open — so Back shows the
                        // rows again where they were, rather than
                        // building every one of them afresh.
                        final detail = _detail;
                        final Widget main;
                        if (detail != null) {
                          main = _behindDetails ??= mainView();
                          _behindDetailsInputs ??= _homeInputs();
                          _behindDetailsLayout ??= _homeLayout();
                        } else if (_behindDetails case final kept?
                            when _behindDetailsLayout == _homeLayout()) {
                          // Back from the details shows the screen kept
                          // beneath them at once. Only a video played from
                          // them changes what it shows — In Progress, a
                          // watched count — and then it is brought up to
                          // date a moment later, rather than holding Back up.
                          main = kept;
                          final stale = _behindDetailsInputs != _homeInputs();
                          _forgetBehindDetails();
                          if (stale) {
                            _afterFrame(() {
                              if (mounted) setState(() {});
                            });
                          }
                        } else {
                          // Laid out differently now — leaving an episode
                          // played from the details opens the catalogue on
                          // its series — so the kept screen is not what
                          // belongs here even for a frame: in it there is no
                          // episode list to scroll to the next episode in.
                          _forgetBehindDetails();
                          main = mainView();
                        }
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            Offstage(
                              offstage: detail != null,
                              child: ExcludeFocus(
                                excluding: detail != null,
                                child: TickerMode(
                                  enabled: detail == null,
                                  child: main,
                                ),
                              ),
                            ),
                            if (detail != null)
                              Focus(
                                focusNode: _detailRegion,
                                child: _detailView(
                                  detail,
                                  sideBySide: sideBySide,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// The screen beneath a card's details, as it was when they opened.
  Widget? _behindDetails;

  /// The home rows beneath the details the catalogue fills the pane beside
  /// it with, and what they were built from.
  Widget? _rowsBesidePreview;
  Object? _rowsBesidePreviewInputs;

  /// Everything the home rows themselves are built from. The details shown
  /// in their place are not among them: moving through the catalogue changes
  /// those with every row, and the rows not at all.
  Object _rowInputs(int columns) => (
    widget.library.revision,
    _homeFilter,
    _recommendationSort,
    _recommendationRevision,
    _trendingRevision,
    _reordering,
    _moving,
    _browserOpen,
    columns,
  );

  /// The pane beside the catalogue: the home rows, or the details of what the
  /// catalogue has highlighted. The rows stay built beneath the details —
  /// hidden, out of reach of focus, and the same widget for as long as the
  /// details are up — so neither moving through the catalogue nor coming
  /// back to the rows builds every one of them afresh. Where something they
  /// show did change meanwhile, they are brought up to date a moment after
  /// they reappear.
  Widget _homeBeside(int columns) {
    final preview = _preview;
    final showing =
        _browserOpen && preview != null && preview.kind != MediaKind.live;
    final Widget rows;
    if (showing) {
      rows = _rowsBesidePreview ??= _favoritesHome(columns: columns);
      _rowsBesidePreviewInputs ??= _rowInputs(columns);
    } else if (_rowsBesidePreview case final kept?) {
      rows = kept;
      final stale = _rowsBesidePreviewInputs != _rowInputs(columns);
      _rowsBesidePreview = null;
      _rowsBesidePreviewInputs = null;
      if (stale) {
        _afterFrame(() {
          if (mounted) setState(() {});
        });
      }
    } else {
      rows = _favoritesHome(columns: columns);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: showing,
          child: ExcludeFocus(
            excluding: showing,
            child: TickerMode(
              enabled: !showing,
              child: Focus(focusNode: _homeRegion, child: rows),
            ),
          ),
        ),
        if (showing) _infoPanel(preview),
      ],
    );
  }

  /// What [_behindDetails] was built from, so Back can tell whether it is
  /// still what the screen would show.
  Object? _behindDetailsInputs;

  /// How [_behindDetails] was laid out. Kept contents can be brought up to
  /// date after they are shown, but a different layout cannot stand in for
  /// the right one at all.
  Object? _behindDetailsLayout;

  void _forgetBehindDetails() {
    _behindDetails = null;
    _behindDetailsInputs = null;
    _behindDetailsLayout = null;
  }

  /// How the screen beneath a card's details is laid out: whether the
  /// catalogue is beside the rows, and what it and the pane beside it hold.
  Object _homeLayout() => (
    _browserOpen,
    _preview,
    _reordering,
    _moving,
    _homeFilter,
    _kind,
    _group,
    _series,
    _archive,
  );

  /// Everything the screen beneath a card's details is built from.
  Object _homeInputs() => (
    widget.library.revision,
    _homeFilter,
    _recommendationSort,
    _recommendationRevision,
    _trendingRevision,
    _browserOpen,
    _preview,
    _reordering,
    _moving,
  );

  /// The screen as it was last shown. When a video starts it is kept behind
  /// the player as that very widget, so Flutter finds nothing to rebuild:
  /// neither starting playback nor anything the player redraws while it
  /// plays rebuilds the hidden rows. They are brought up to date as the
  /// player is left.
  Widget? _homeBehindPlayer;

  /// Puts the player over [home] rather than in its place. The screen behind
  /// is kept built while a video plays — hidden, out of reach of focus, its
  /// animations stopped — so leaving the player only takes the player away.
  /// Built afresh after every video, it held Back up for over a second on a
  /// TV stick.
  Widget _withPlayer(Widget home) {
    final selected = _selected;
    final playing = selected != null;
    if (!playing) _homeBehindPlayer = home;
    final behind = playing ? (_homeBehindPlayer ?? home) : home;
    // The player stays where it is once the viewer leaves it, stopped and
    // hidden, and the next video opens in it. Taking it down destroyed the
    // native view and released its decoder, which held Back up for over a
    // second on a TV stick.
    final player = selected ?? _keptPlayer;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: playing,
          child: ExcludeFocus(
            excluding: playing,
            child: TickerMode(enabled: !playing, child: behind),
          ),
        ),
        if (player != null)
          Offstage(
            offstage: !playing,
            child: ExcludeFocus(
              excluding: !playing,
              child: TickerMode(
                enabled: playing,
                child: Scaffold(
                  backgroundColor: Colors.black,
                  body: _fullscreenPlayer(player, active: playing),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// What the player last played, kept with the player after the viewer
  /// leaves it.
  Channel? _keptPlayer;

  /// The home screen: rows of cards, in the order they are most likely to be
  /// wanted.
  ///
  /// Reordering is the one thing a row cannot do — moving a tile up or down
  /// means nothing where there is only one row — so it borrows the grid for
  /// as long as it is on, which is what [columns] sizes.
  Widget _favoritesHome({required int columns}) =>
      _reordering ? _favoritesGrid(columns: columns) : _homeRows();

  /// Every favourite as a tile, in the order the user chose. Shown while they
  /// are being rearranged, where the grid is what up and down move through.
  ///
  /// [columns] is worked out from the whole window rather than from the pane
  /// the grid ends up in, so opening the browser beside it shrinks the tiles
  /// instead of reflowing the grid the viewer was reading.
  Widget _favoritesGrid({required int columns}) {
    final favorites = widget.library.favoriteChannels;
    return LayoutBuilder(
      builder: (context, constraints) {
        // How much narrower each tile is than the full-width layout it was
        // sized for. The text inside shrinks with it so a name that fitted on
        // two lines still does.
        final scale = ((constraints.maxWidth / columns) / 150).clamp(0.6, 1.0);
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _favoritesHeader()),
            if (favorites.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                // Nothing starred at all invites starring something; nothing
                // left by the filter only means to look elsewhere.
                child: widget.library.favoriteChannels.isEmpty
                    ? _noFavorites()
                    : const Center(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(24, 8, 24, 40),
                          child: Text(
                            'No favourites of this kind.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white54,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    // Reorder mode adds a row of arrow buttons to each tile.
                    mainAxisExtent: _reordering ? 176 : 136 * scale,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    childCount: favorites.length,
                    // Without this the grid rebuilds a moved tile from
                    // scratch, dropping the focus that is carrying it.
                    findChildIndexCallback: (key) {
                      final url = (key as ValueKey<String>).value;
                      final index = favorites.indexWhere(
                        (channel) => channel.url == url,
                      );
                      return index < 0 ? null : index;
                    },
                    (context, index) {
                      final channel = favorites[index];
                      return FavoriteTile(
                        // Keyed by channel so a tile keeps its element, and so
                        // its focus, as reordering moves it through the grid.
                        key: ValueKey(channel.url),
                        channel: channel,
                        index: index,
                        columns: columns,
                        scale: scale,
                        selected: _selected?.url == channel.url,
                        reordering: _reordering,
                        moving: _moving == index,
                        // The browser keeps the focus it was given when it is
                        // the pane the viewer is working in.
                        autofocus: index == 0 && !_browserOpen,
                        // Left off while tiles are being rearranged: the node
                        // would stay with the first position while the tile
                        // carrying the focus moved out of it.
                        focusNode: index == 0 && !_reordering
                            ? _firstFavoriteFocus
                            : null,
                        onLeftEdge: index % columns == 0
                            ? _revealBrowser
                            : null,
                        onPlay: () => _open(channel),
                        onToggleFavorite: () =>
                            _persist(widget.library.toggleFavorite(channel)),
                        onMenu: () => _showItemMenu(channel, canReorder: true),
                        watchCount: channel.kind == MediaKind.series
                            ? widget.library.seriesWatchCount(channel.url)
                            : null,
                        onPickUp: () => setState(() => _moving = index),
                        onDrop: () => setState(() => _moving = null),
                        onMoveBy: (delta) =>
                            _moveFavorite(index, index + delta),
                        onMoveHere: (from) => _moveFavorite(from, index),
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// The heading over the favourites grid while it is being rearranged. The
  /// kind filter belongs to the home screen as a whole and sits above the
  /// rows instead; reorder mode has no use for it, since the order it is
  /// editing belongs to the whole list.
  Widget _favoritesHeader() {
    final moving = _moving;
    final favorites = widget.library.favoriteChannels;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'FAVOURITE CHANNELS',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    letterSpacing: 2,
                    color: Colors.white54,
                  ),
                ),
              ),
              // The only way out of reorder mode besides Back.
              TextButton.icon(
                key: const Key('reorder-done'),
                onPressed: () => setState(_endReorder),
                icon: const Icon(Icons.check_rounded),
                label: const Text('Done'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              moving != null && moving < favorites.length
                  ? 'Moving ${favorites[moving].name}. Use the arrows to '
                        'place it, then press OK to drop it.'
                  : 'Select a channel to pick it up, then move it with the '
                        'arrows. You can also drag a tile, or use the '
                        '‹ › buttons.',
              style: const TextStyle(color: Colors.white70, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  /// The kind filter sits in a heading rather than a form, so it drops the
  /// app's usual full-height buttons to keep the heading shallow.
  ///
  /// Its height is asked for outright: neither the tap target a button pads
  /// itself out to nor the platform's own visual density has a say, so the
  /// switch is the same height on a television as it is on a desktop, and
  /// Browse All beside it can be drawn to match.
  static final _filterButton = SegmentedButton.styleFrom(
    minimumSize: const Size(0, _headerButtonHeight),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  );

  /// Browse All, drawn as one more of the heading's filter buttons: the same
  /// height, the same padding, the same outline, in the same colours the
  /// switch beside it takes from the theme.
  static ButtonStyle _outlineButton(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return OutlinedButton.styleFrom(
      // Pinned exactly as the switch beside it is, and for the same reason:
      // left to itself this one is as tall as the platform's tap target,
      // which is four pixels taller than the switch on a television and four
      // shorter on a desktop.
      minimumSize: const Size(0, _headerButtonHeight),
      maximumSize: const Size(double.infinity, _headerButtonHeight),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      foregroundColor: colors.onSurface,
      side: BorderSide(color: colors.outline),
      shape: const StadiumBorder(),
      // Nothing is filled in, so hover and focus have the app's own
      // highlight to show against, as they do on every other button.
    ).copyWith(overlayColor: appButtonStyle.overlayColor);
  }

  /// [autofocus] is left off where something else on the home screen has
  /// already taken the focus, so the two do not fight over it.
  Widget _noFavorites({bool autofocus = true}) => Center(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.star_rounded, size: 48, color: Color(0xFF8AE8BE)),
          const SizedBox(height: 16),
          const Text(
            'Pin the channels you watch most',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          const Text(
            'Star a channel in your full list and it appears here, ready to '
            'open in one press.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, height: 1.5),
          ),
          const SizedBox(height: 24),
          TextButton.icon(
            key: const Key('browse-all-empty'),
            autofocus: autofocus,
            onPressed: () => _setBrowserOpen(true, toCategory: true),
            icon: const Icon(Icons.subject_rounded),
            label: const Text('Show All Media'),
          ),
        ],
      ),
    ),
  );

  /// The home screen's rows, top to bottom: what the viewer starred, what
  /// they are part-way through, then what TMDB puts forward — trending first,
  /// since that is about everyone, and recommendations after, since those are
  /// about them.
  Widget _homeRows() => LayoutBuilder(
    builder: (context, constraints) => _homeRowsAt(
      MediaCard.sizeFor(
        constraints.maxHeight,
        fontScale: widget.library.cardFontSize.scale,
      ),
    ),
  );

  /// The rows at the card size this screen can carry.
  Widget _homeRowsAt(({double width, double height, double scale}) card) {
    final rows = _homeRowSpecs();
    // Where the highlight lands when the home screen takes the focus: the
    // first row that has anything to open.
    final firstFilled = rows.indexWhere((row) => row.items.isNotEmpty);
    bool focusable(_HomeRow row) =>
        row.items.isNotEmpty ||
        row.onSearch != null ||
        row.onRetry != null ||
        (row.favorites && row.message == null);
    final lastFocusable = rows.lastIndexWhere(focusable);
    // The row Up or Down from [from] should land on, or null where the plain
    // directional move should stand: a row that is still loading is stepped
    // over as if it were not there, but one offering a Try again or the
    // invitation to star something is a destination in its own right, and
    // skipping past it would put those out of a remote's reach.
    String? neighbour(int from, int step) {
      for (var i = from + step; i >= 0 && i < rows.length; i += step) {
        final row = rows[i];
        if (focusable(row)) return row.title;
      }
      return null;
    }

    return CustomScrollView(
      controller: _homeScroll,
      slivers: [
        SliverToBoxAdapter(child: _homeHeader()),
        // Every row is built rather than only those on screen: a lazy list
        // would leave the row below the fold unbuilt, and a remote can only
        // move the highlight onto a row that exists.
        for (final (index, row) in rows.indexed)
          SliverToBoxAdapter(
            child: _homeRow(
              row,
              card: card,
              rowIndex: index,
              // Nothing asks for the focus while a card is being returned
              // to: the first card taking it would scroll its row back to
              // the head, which is the very thing the return undoes.
              autofocusFirst:
                  index == firstFilled &&
                  !_browserOpen &&
                  _restoreHomeUrl == null,
              nothingToOpen: firstFilled < 0 && !_browserOpen,
              stopDown: index == lastFocusable,
              upRow: neighbour(index, -1),
              downRow: neighbour(index, 1),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  /// The heading the home screen opens with: the app's mark, the way into the
  /// catalogue, the controls that used to sit in a title bar, and the filter
  /// over the rows. It is part of the scrolling content, so running down the
  /// rows takes it off the top rather than leaving a bar over them.
  Widget _homeHeader() {
    final library = widget.library;
    final kinds = {
      for (final kind in MediaKind.values)
        if (kind != MediaKind.catchup && library.countOfKind(kind) > 0) kind,
    };
    // The filter is worth offering only once the library holds more than one
    // kind of thing, since otherwise every choice leaves the same rows. Both
    // it and Browse All stand down while the catalogue is open beside them:
    // the catalogue has its own Live/Movies/TV switch and its own ✕, and two
    // of the same three words on one screen would leave neither saying what
    // it acts on.
    final filter = !_browserOpen && kinds.length > 1;
    final browseAll = !_browserOpen && library.channels.isNotEmpty;
    return Focus(
      focusNode: _headerRegion,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.arrowDown) {
          return KeyEventResult.ignored;
        }
        final first = _homeRowSpecs()
            .where((row) => row.items.isNotEmpty)
            .firstOrNull;
        if (first == null) return KeyEventResult.ignored;
        _focusRowStart(first.title);
        return KeyEventResult.handled;
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: Row(
          // Both start on the heading's first line, so the mark's foot lands
          // on the foot of the buttons rather than half of the gap under
          // them being shared out above it.
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The app's own mark, which already reads as IPTV, so nothing is
            // spelled out beside it. It is drawn as tall as the lines of
            // controls stacked beside it, so its foot lands on the same line
            // as theirs; the mark is square, so that is its width as well.
            SizedBox.square(
              dimension:
                  _headerIconLine +
                  // The foot of the mark lands on the foot of the buttons,
                  // so the gap the filter line keeps under itself is not
                  // part of what the mark is drawn to.
                  (filter || browseAll
                      ? _headerFilterTop + _headerButtonHeight
                      : 0),
              child: Image.asset(
                'assets/icon/iptv.png',
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.sensors,
                  size: 32,
                  color: Color(0xFF8AE8BE),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Drawn to the height the mark beside it is drawn to, so
                  // the two lines and the mark end on the same line whatever
                  // the platform pads its icon buttons out to.
                  SizedBox(
                    height: _headerIconLine,
                    child: Row(
                      children: [
                        const Spacer(),
                        // Only a provider login can be re-read; an imported M3U
                        // file has nothing to ask again.
                        if (library.account != null)
                          IconButton(
                            key: const Key('refresh-catalogue'),
                            tooltip: _refreshing
                                ? 'Refreshing catalogue'
                                : 'Refresh catalogue',
                            onPressed: () {
                              if (!_refreshing) unawaited(_refreshCatalogue());
                              unawaited(_showRefreshProgress());
                            },
                            style: _headerButton,
                            iconSize: 22,
                            icon: _refreshing
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded),
                          ),
                        IconButton(
                          key: const Key('settings-button'),
                          tooltip: 'Settings',
                          onPressed: () async {
                            final deleted = await showDialog<bool>(
                              context: context,
                              builder: (_) => SettingsScreen(
                                library: library,
                                sync: widget.sync,
                                downloader: widget.updateDownloader,
                                installer: widget.updateInstaller,
                                checker: widget.releaseChecker,
                              ),
                            );
                            if (deleted == true) _accountDeleted();
                          },
                          style: _headerButton,
                          iconSize: 22,
                          icon: const Icon(Icons.settings_outlined),
                        ),
                        PopupMenuButton<String>(
                          key: const Key('add-channels-menu'),
                          enabled: !_busy,
                          tooltip: 'Add channels',
                          iconSize: 22,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 36,
                          ),
                          icon: const Icon(Icons.add_circle_outline),
                          onSelected: (value) {
                            if (value == 'xtream') {
                              _importXtream();
                            } else if (value == 'stream') {
                              _openStream();
                            } else {
                              _import(fromFile: value == 'file');
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'xtream',
                              child: Text('Xtream Codes login'),
                            ),
                            PopupMenuItem(
                              value: 'url',
                              child: Text('Import playlist URL'),
                            ),
                            PopupMenuItem(
                              value: 'file',
                              child: Text('Import M3U file'),
                            ),
                            PopupMenuItem(
                              value: 'stream',
                              child: Text('Open stream'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (filter || browseAll)
                    Padding(
                      padding: const EdgeInsets.only(
                        top: _headerFilterTop,
                        bottom: _headerFilterBottom,
                      ),
                      // Opposite ends of the same line where the window is
                      // wide enough for both, and one under the other on a
                      // phone that cannot fit them side by side.
                      child: SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            // The catalogue is opened by name rather than by
                            // an icon, from the end of the line the filter
                            // sits at the other end of.
                            if (browseAll)
                              SizedBox(
                                height: _headerButtonHeight,
                                child: OutlinedButton(
                                  key: const Key('browser-toggle'),
                                  onFocusChange: (focused) {
                                    if (!focused) return;
                                    _afterFrame(() {
                                      if (mounted && _homeScroll.hasClients) {
                                        _homeScroll.jumpTo(0);
                                      }
                                    });
                                  },
                                  style: _outlineButton(context),
                                  onPressed: () =>
                                      _setBrowserOpen(true, toCategory: true),
                                  child: const Text('Browse All'),
                                ),
                              ),
                            if (filter)
                              SizedBox(
                                height: _headerButtonHeight,
                                child: SegmentedButton<MediaKind?>(
                                  key: const Key('home-filter'),
                                  showSelectedIcon: false,
                                  style: _filterButton,
                                  segments: [
                                    const ButtonSegment(
                                      value: null,
                                      label: Text('All'),
                                    ),
                                    if (kinds.contains(MediaKind.live))
                                      const ButtonSegment(
                                        value: MediaKind.live,
                                        label: Text('Live'),
                                      ),
                                    if (kinds.contains(MediaKind.movie))
                                      const ButtonSegment(
                                        value: MediaKind.movie,
                                        label: Text('Movies'),
                                      ),
                                    if (kinds.contains(MediaKind.series))
                                      const ButtonSegment(
                                        value: MediaKind.series,
                                        label: Text(kindLabelTv),
                                      ),
                                  ],
                                  selected: {_homeFilter},
                                  onSelectionChanged: (selection) => setState(
                                    () => _homeFilter = selection.first,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _homeRow(
    _HomeRow row, {
    required ({double width, double height, double scale}) card,
    required int rowIndex,
    required bool autofocusFirst,
    required bool nothingToOpen,
    required bool stopDown,
    required String? upRow,
    required String? downRow,
  }) {
    // A phone uses tap-to-open rather than remote-style row focus. There is
    // no useful point at which to keep an expanded card on screen there.
    final leadingActive =
        _formFactorKnown &&
        !_handheld &&
        !row.favorites &&
        !row.live &&
        (!_desktopPlatform || _desktopArrowCarousel);
    final activeWidth = card.width * 2.15;
    return Focus(
      focusNode: _rowRegion(row.title),
      child: MediaRow(
        key: _rowKey(row.title),
        title: row.title,
        titleTrailing: row.onSearch == null
            ? null
            : Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) {
                  if (event is! KeyDownEvent) return KeyEventResult.ignored;
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                      upRow != null) {
                    _focusRowStart(upRow);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                      row.items.isNotEmpty) {
                    _jumpTo(_rowScrolls[row.title], 0);
                    _afterFrame(() {
                      if (mounted && _attached(_firstUpcomingFocus)) {
                        _firstUpcomingFocus.requestFocus();
                      }
                    });
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                      stopDown) {
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: IconButton(
                  key: const Key('upcoming-search'),
                  focusNode: _upcomingSearchFocus,
                  tooltip: 'Search TMDB to add a title',
                  onPressed: row.onSearch,
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
        controller: _rowScroll(row.title),
        bounce: _rowBounce(row.title),
        leadingActive: leadingActive,
        itemExtent: card.width,
        activeExtent: activeWidth,
        loading: row.loading,
        message: row.message,
        onRetry: row.onRetry,
        // A live channel's badge is square, so the favourites row is as short as
        // that leaves it rather than as tall as a poster.
        height: row.favorites || row.live
            ? MediaCard.squareHeightFor(widget.library.cardFontSize.scale) *
                  card.scale
            : card.height,
        itemCount: row.items.length,
        itemBuilder: (context, index, active, preload, onFocused) =>
            AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              width: active ? activeWidth : card.width,
              child: row.favorites
                  ? _favoriteCard(
                      row.items,
                      index,
                      rowIndex: rowIndex,
                      rowKey: row.title,
                      scale: card.scale,
                      autofocus: autofocusFirst,
                      stopDown: stopDown,
                      upRow: upRow,
                      downRow: downRow,
                    )
                  : _mediaCard(
                      row,
                      index,
                      rowIndex: rowIndex,
                      scale: card.scale,
                      expanded: active,
                      preload: preload,
                      onFocused: onFocused,
                      autofocus: autofocusFirst,
                      stopDown: stopDown,
                      upRow: upRow,
                      downRow: downRow,
                    ),
            ),
        // Nothing starred at all: the row says what favourites are for, and
        // offers the catalogue to start from. It only asks for the focus where
        // no other row has anything to take it.
        child: row.favorites && row.items.isEmpty && row.message == null
            ? SizedBox(
                height: 360,
                child: _noFavorites(autofocus: nothingToOpen),
              )
            : null,
      ),
    );
  }

  /// A favourite, drawn as one more card so that every row on the home screen
  /// reads the same way.
  ///
  /// The grid's own tile takes over in reorder mode, where a tile has to be
  /// picked up and carried between rows; here Shift with an arrow key is the
  /// keyboard shortcut that moves one without turning that mode on.
  Widget _favoriteCard(
    List<Channel> favorites,
    int index, {
    required int rowIndex,
    required String rowKey,
    required double scale,
    required bool autofocus,
    required bool stopDown,
    required String? upRow,
    required String? downRow,
  }) {
    final channel = favorites[index];
    return MediaCard(
      key: ValueKey(channel.url),
      keyPrefix: 'favorite',
      channel: channel,
      details: _tmdbDetails,
      scale: scale,
      fontScale: widget.library.cardFontSize.scale,
      // Every card in this row is a favourite, so a star on one would only
      // say what the heading above it says. The menu still takes it off.
      icons: false,
      autofocus: autofocus && index == 0,
      focusNode: index == 0
          ? _firstFavoriteFocus
          : _returnHomeFocus(channel, rowIndex),
      onLeftEdge: index == 0 ? _revealBrowser : null,
      onRightEdge: index == favorites.length - 1
          ? _rowBounce(rowKey).bounce
          : null,
      onArrowUp: upRow == null ? null : () => _focusRowStart(upRow),
      // Down from the final row has nowhere to go, and is answered with
      // nothing rather than left to escape into the catalogue beside it.
      onArrowDown: stopDown
          ? () {}
          : (downRow == null ? null : () => _focusRowStart(downRow)),
      onMoveBy: (delta) => _moveFavorite(index, index + delta),
      onPlay: () => _openFromHome(channel, row: rowIndex, rowKey: rowKey),
      onMenu: () => _showItemMenu(channel, canReorder: true),
    );
  }

  Widget _mediaCard(
    _HomeRow row,
    int index, {
    required int rowIndex,
    required double scale,
    required bool expanded,
    required bool preload,
    required VoidCallback onFocused,
    required bool autofocus,
    required bool stopDown,
    required String? upRow,
    required String? downRow,
  }) {
    final library = widget.library;
    if (row.upcoming.isNotEmpty) {
      final item = row.upcoming[index];
      final match = _upcomingMatch(item);
      final channel = _upcomingChannel(item, match: match);
      return MediaCard(
        key: ValueKey(item.key),
        keyPrefix: 'upcoming',
        channel: channel,
        details: _tmdbDetails,
        scale: scale,
        fontScale: library.cardFontSize.scale,
        greyedOut: match == null,
        expanded: expanded,
        onFocused: onFocused,
        expandedContent: expanded
            ? _homeCardPreview(
                channel,
                summary: item.releaseDate == null
                    ? (item.kind == MediaKind.movie ? 'Film' : kindLabelTv)
                    : formatReleaseDate(item.releaseDate!.toIso8601String()),
                status: null,
                progress: 0,
                watched: false,
                greyedOut: match == null,
              )
            : null,
        preload: preload,
        onPreload: (context) => _preloadHomeCard(channel, context),
        rasterWarmup: preload ? _backdropRasterWarmup(channel) : null,
        onKeyboardNavigation: _enableDesktopCarousel,
        subtitle: item.releaseDate == null
            ? (item.kind == MediaKind.movie ? 'Film' : kindLabelTv)
            : formatReleaseDate(item.releaseDate!.toIso8601String()),
        autofocus: autofocus && index == 0,
        focusNode: index == 0
            ? _firstUpcomingFocus
            : _returnHomeFocus(channel, rowIndex),
        onLeftEdge: index == 0 ? _revealBrowser : null,
        onRightEdge: index == row.items.length - 1
            ? _rowBounce(row.title).bounce
            : null,
        onArrowUp: _upcomingSearchFocus.requestFocus,
        onArrowDown: stopDown
            ? () {}
            : (downRow == null ? null : () => _focusRowStart(downRow)),
        onPlay: match == null
            ? () => _showUpcoming(item)
            : () => _openFromHome(match, row: rowIndex, rowKey: row.title),
        onMenu: () => _removeUpcoming(item),
      );
    }
    final channel = _scoredIn(row.items[index], row.scope);
    // An episode stands for itself in a row, but the star and the details
    // belong to the series it came out of, as they do everywhere else.
    final series = channel.isEpisode
        ? library.seriesForEpisode(channel.url)
        : null;
    final scope = row.scope;
    final watchLabel = switch (library.seriesWatchCount(channel.url)) {
      (final seen, final total) when seen > 0 => '$seen/$total watched',
      _ => null,
    };
    return MediaCard(
      key: ValueKey(channel.url),
      channel: channel,
      details: _tmdbDetails,
      scale: scale,
      fontScale: library.cardFontSize.scale,
      expanded: expanded,
      onFocused: onFocused,
      expandedContent: expanded
          ? _homeCardPreview(
              channel,
              summary:
                  series?.name ??
                  _newestEpisodeLabel(row, channel) ??
                  channel.group,
              status: watchLabel,
              progress: library.progressFor(channel.url)?.fraction ?? 0,
              watched: library.isWatched(channel.url),
              greyedOut: false,
            )
          : null,
      preload: preload,
      onPreload: (context) => _preloadHomeCard(channel, context),
      rasterWarmup: preload ? _backdropRasterWarmup(channel) : null,
      onKeyboardNavigation: _enableDesktopCarousel,
      // An episode on its own says little: the series it came out of is what
      // tells one "Episode 3" from another. A series keeps its genre here,
      // except in the queue, where what it last aired is what says whether
      // there is anything new to carry on with; how far through it is
      // belongs with the rating in the status row.
      subtitle: series?.name ?? _newestEpisodeLabel(row, channel),
      watchLabel: watchLabel,
      watched: library.isWatched(channel.url),
      progress: library.progressFor(channel.url)?.fraction ?? 0,
      autofocus: autofocus && index == 0,
      focusNode: index == 0
          ? (_returnHomeFocus(channel, rowIndex) ?? _rowFirstCard(row.title))
          : _returnHomeFocus(channel, rowIndex),
      onLeftEdge: index == 0 ? _revealBrowser : null,
      onRightEdge: index == row.items.length - 1
          ? _rowBounce(row.title).bounce
          : null,
      onArrowUp: upRow == null ? null : () => _focusRowStart(upRow),
      onArrowDown: stopDown
          ? () {}
          : (downRow == null ? null : () => _focusRowStart(downRow)),
      onPlay: () => _openFromHome(channel, row: rowIndex, rowKey: row.title),
      onMenu: () => _showItemMenu(
        channel,
        favoriteTarget: series,
        canDismissRecommendation: scope != null,
      ),
    );
  }

  /// A focused title's wide, glanceable home-row treatment. The full details
  /// view remains behind OK; the row itself keeps the artwork, essential
  /// facts and a short synopsis only.
  Widget _homeCardPreview(
    Channel channel, {
    required String summary,
    required String? status,
    required double progress,
    required bool watched,
    required bool greyedOut,
  }) => HomeMediaPreview(
    key: ValueKey('home-preview-${channel.url}'),
    channel: channel,
    library: widget.library,
    loader: widget.infoLoader ?? _loadMediaInfo,
    infoFuture: _previewInfoFor(channel),
    tmdb: _tmdbDetails,
    summary: summary,
    status: status,
    progress: progress,
    watched: watched,
    greyedOut: greyedOut,
    desktop: _desktopPlatform,
  );

  Future<MediaInfo>? _previewInfoFor(Channel channel) {
    final account = widget.library.account;
    if (account == null ||
        channel.isEpisode ||
        channel.kind == MediaKind.live) {
      return null;
    }
    return _homePreviewInfo.putIfAbsent(
      channel.url,
      () => (widget.infoLoader ?? _loadMediaInfo)(account, channel),
    );
  }

  void _preloadHomeCard(Channel channel, BuildContext context) {
    final providerInfo = _previewInfoFor(channel);
    if (providerInfo != null) unawaited(providerInfo);
    if (!TmdbDetails.supported(channel)) return;
    unawaited(
      _tmdbDetails.load(channel).then((details) async {
        final backdrop = tmdbImageUrl(details.backdropPath, size: 'w500');
        if (backdrop == null || !context.mounted) return;
        await precacheImage(
          artworkImageProvider(backdrop, width: 780, height: 440),
          context,
          onError: (_, _) {},
        );
      }),
    );
  }

  /// Paints only a preloaded backdrop at an imperceptible opacity. Image
  /// caching decodes bytes, but this one idle paint also warms the GPU texture
  /// used by the expanded card's first visible frame.
  Widget _backdropRasterWarmup(Channel channel) => FutureBuilder(
    future: _tmdbDetails.load(channel),
    builder: (context, snapshot) {
      final backdrop = tmdbImageUrl(snapshot.data?.backdropPath, size: 'w500');
      if (backdrop == null) return const SizedBox.expand();
      return Image(
        image: artworkImageProvider(backdrop, width: 780, height: 440),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      );
    },
  );

  /// The In Progress row's heading, which its cards read to know they are in
  /// the queue rather than in a catalogue row.
  static const _inProgressTitle = 'IN PROGRESS';

  /// What a series card in the In Progress row writes under its name: when
  /// the newest episode the provider has dated came out. Null everywhere
  /// else, and for a series whose episodes
  /// carry no dates, so the card falls back to its category as before.
  String? _newestEpisodeLabel(_HomeRow row, Channel channel) {
    if (row.title != _inProgressTitle || channel.kind != MediaKind.series) {
      return null;
    }
    final released = widget.library.latestEpisodeRelease(channel.url);
    return released == null ? null : 'New on ${formatCardDate(released)}';
  }

  /// The shared node that marks the card a viewer left the rows from, so that
  /// coming back lands on it. Only the one card is given it: the same title
  /// can sit in more than one row, and a node can only be attached once.
  FocusNode? _returnHomeFocus(Channel channel, int rowIndex) =>
      _restoreHomeUrl == channel.url && _restoreHomeRow == rowIndex
      ? _homeReturnFocus
      : null;

  /// Which rows the home screen has, once the kind filter has had its say.
  /// A row with nothing in it is left out rather than shown empty; only the
  /// favourites keep their heading, since an empty one is worth explaining.
  List<_HomeRow> _homeRowSpecs() {
    final library = widget.library;
    final key = (
      library.revision,
      _homeFilter,
      _recommendationSort,
      _recommendationRevision,
      _trendingRevision,
    );
    if (_homeRowsKey == key && _cachedHomeRows != null) return _cachedHomeRows!;
    _homeRowsKey = key;
    final movies = _homeFilter == null || _homeFilter == MediaKind.movie;
    final series = _homeFilter == null || _homeFilter == MediaKind.series;
    final live = _homeFilter == null || _homeFilter == MediaKind.live;
    return _cachedHomeRows = [
      // Every favourite is a live channel, so the filter either asks for
      // those or asks for something no favourite can be, and the row goes.
      if (live)
        _HomeRow(
          title: 'FAVOURITE CHANNELS',
          favorites: true,
          items: library.favoriteChannels,
        ),
      if (movies || series) _inProgressRow(movies: movies, series: series),
      // Under the queue: carrying on with something half-watched comes first,
      // and going back to a channel that was on is the next thing asked for.
      if (live) _recentChannelsRow(),
      if (series) _trendingRow(MediaKind.series, 'TRENDING TV'),
      if (movies)
        _trendingRow(MediaKind.movie, 'TRENDING MOVIES', documentaries: false),
      if (movies)
        _trendingRow(
          MediaKind.movie,
          'TRENDING DOCUMENTARIES',
          documentaries: true,
        ),
      if (series)
        _recommendedRow((
          kind: MediaKind.series,
          documentaries: false,
        ), 'RECOMMENDED TV'),
      if (movies)
        _recommendedRow((
          kind: MediaKind.movie,
          documentaries: false,
        ), 'RECOMMENDED MOVIES'),
      if (movies)
        _recommendedRow((
          kind: MediaKind.movie,
          documentaries: true,
        ), 'RECOMMENDED DOCUMENTARIES'),
      // Upcoming is a permanent home section rather than an IPTV catalogue
      // category. The Live filter must not make the only way to add a future
      // film or show disappear; Movies and TV still narrow saved entries.
      _upcomingRow(movies: movies, series: series),
    ].nonNulls.toList();
  }

  _HomeRow _upcomingRow({required bool movies, required bool series}) {
    final all = !movies && !series;
    final saved = [
      for (final item in widget.library.upcoming)
        if (all ||
            (movies && item.kind == MediaKind.movie) ||
            (series && item.kind == MediaKind.series))
          item,
    ];
    return _HomeRow(
      title: 'UPCOMING',
      upcoming: saved,
      items: [for (final item in saved) _upcomingChannel(item)],
      message: saved.isEmpty
          ? 'Search TMDB for a film or TV show you want to watch.'
          : null,
      onSearch: _showUpcomingSearch,
    );
  }

  Channel? _upcomingMatch(UpcomingItem item) {
    final wanted = item.titles.map(normalizeMediaTitle).toSet();
    // Availability is a fact about the complete IPTV database, independent
    // of presentation settings such as hiding fully watched series.
    final catalogue = widget.library.channels
        .where((channel) => channel.kind == item.kind)
        .toList();
    final wantedYear = item.releaseDate?.year;

    bool correctYear(Channel channel) =>
        wantedYear == null || _catalogueYear(channel) == wantedYear;
    final datedCatalogue = catalogue.where(correctYear).toList();

    // The year suffix has already been stripped by normalizeMediaTitle, so
    // matching `The Paper` to `The Paper (2025)` now requires both the clean
    // title and the independently supplied catalogue year to agree.
    final titleMatches = datedCatalogue
        .where((channel) => wanted.contains(normalizeMediaTitle(channel.name)))
        .toList();
    if (titleMatches.isEmpty) return null;
    // A correct provider ID only settles duplicate copies of that same title
    // and year; it can never override either part of the match.
    return titleMatches.firstWhere(
      (channel) =>
          int.tryParse(channel.metadata['tmdbId'] ?? '') == item.tmdbId,
      orElse: () => titleMatches.first,
    );
  }

  /// The release year the provider attached to a catalogue title. Xtream's
  /// year metadata is the match source; the displayed suffix is only a
  /// fallback for catalogues that did not supply that field.
  static int? _catalogueYear(Channel channel) {
    for (final value in [
      channel.metadata['year'],
      channel.metadata['released'],
    ]) {
      final match = RegExp(r'(?:19|20)\d{2}').firstMatch(value ?? '');
      if (match != null) return int.parse(match[0]!);
    }
    return mediaTitleYear(channel.name);
  }

  /// Once playback has progressed far enough to enter In Progress, the same
  /// title no longer belongs in Upcoming. Episodes remove their parent series
  /// because [_open] resolves that before playback begins.
  void _removeStartedUpcoming(Channel title) {
    final item = widget.library.upcoming
        .where((item) => _upcomingMatch(item)?.url == title.url)
        .firstOrNull;
    if (item == null) return;
    unawaited(_persist(widget.library.removeUpcoming(item)));
  }

  Channel _upcomingChannel(UpcomingItem item, {Channel? match}) {
    match ??= _upcomingMatch(item);
    final release = item.releaseDate?.toIso8601String();
    final rating = item.rating == null ? null : formatRating(item.rating!);
    return Channel(
      name: item.title,
      url: match?.url ?? 'tmdb://${item.kind.name}/${item.tmdbId}',
      group: 'Upcoming',
      logo: tmdbImageUrl(item.posterPath, size: 'w500'),
      kind: match?.kind ?? item.kind,
      seriesId: match?.seriesId,
      streamId: match?.streamId,
      metadata: {
        ...?match?.metadata,
        'tmdbId': '${item.tmdbId}',
        'plot': ?item.overview,
        'released': ?release,
        'rating': ?rating,
        if (item.posterPath != null)
          'cover': tmdbImageUrl(item.posterPath, size: 'w500')!,
      },
    );
  }

  /// Films left part-way through and series part-way through, in one row:
  /// carrying on with something is a single queue, whichever catalogue it
  /// came from. A series stands for itself, since what is left of one is an
  /// episode to pick rather than a stream to resume.
  _HomeRow? _inProgressRow({required bool movies, required bool series}) {
    final library = widget.library;
    final items = movies && series
        ? library.inProgressAny()
        : movies
        ? library.inProgress(MediaKind.movie)
        : library.inProgressSeries();
    return items.isEmpty
        ? null
        : _HomeRow(title: _inProgressTitle, items: items);
  }

  /// The live channels last watched, newest first — the home screen's own
  /// view of the catalogue's Recently Viewed category. Left out entirely
  /// while nothing has been watched, since an empty row of channels explains
  /// nothing that the favourites row above it does not already say.
  _HomeRow? _recentChannelsRow() {
    final items = widget.library.recentlyViewedLive;
    return items.isEmpty
        ? null
        : _HomeRow(title: 'RECENT CHANNELS', items: items, live: true);
  }

  /// This week's trending titles that the provider actually carries, narrowed
  /// to the factual half of the film catalogue where [documentaries] says so.
  _HomeRow? _trendingRow(MediaKind kind, String title, {bool? documentaries}) {
    if (!_trendingAvailable) return null;
    if (_loadingTrending.contains(kind)) {
      return _HomeRow(title: title, loading: true);
    }
    final error = _trendingErrors[kind];
    if (error != null) {
      return _HomeRow(
        title: title,
        message: error,
        onRetry: () => unawaited(_loadTrending(kind)),
      );
    }
    if (!_trending.containsKey(kind)) return null;
    final items = [
      for (final channel in _trendingVisible(kind))
        if (documentaries == null || channel.isDocumentary == documentaries)
          channel,
    ];
    return items.isEmpty ? null : _HomeRow(title: title, items: items);
  }

  _HomeRow? _recommendedRow(RecommendationScope scope, String title) {
    if (!_recommendations.configured || !_recommendations.hasSources(scope)) {
      return null;
    }
    if (_recommendations.loading(scope)) {
      return _HomeRow(title: title, loading: true);
    }
    final error = _recommendations.error(scope);
    if (error != null) {
      return _HomeRow(
        title: title,
        message: error,
        onRetry: () => unawaited(_recommendations.load(scope, force: true)),
      );
    }
    final items = [
      for (final channel in _recommendations.forScope(
        scope,
        sort: _recommendationSort,
      ))
        // Documentaries have a row of their own, so the films row leaves them
        // to it rather than showing the same title in both.
        if (channel.isDocumentary == scope.documentaries) channel,
    ];
    return items.isEmpty
        ? null
        : _HomeRow(title: title, items: items, scope: scope);
  }

  /// The lists the home rows are drawn from. Asked for once the app is up,
  /// rather than when a category is chosen, since the rows show them all at
  /// once; each is a no-op once it has an answer.
  void _primeHomeRows() {
    if (_trendingAvailable) {
      for (final kind in const [MediaKind.movie, MediaKind.series]) {
        if (!_trending.containsKey(kind) && _trendingErrors[kind] == null) {
          unawaited(_loadTrending(kind));
        }
      }
    }
    if (!_recommendations.configured) return;
    for (final scope in _homeScopes) {
      // Nothing watched of this kind yet means nothing to recommend from, and
      // asking would only store an explanation no row shows.
      if (_recommendations.hasSources(scope)) {
        unawaited(_recommendations.load(scope));
      }
    }
  }

  static const List<RecommendationScope> _homeScopes = [
    (kind: MediaKind.series, documentaries: false),
    (kind: MediaKind.movie, documentaries: false),
    (kind: MediaKind.movie, documentaries: true),
  ];

  /// Replaces the old All/Favourites chips: favourites are the home screen
  /// now, so this switch picks which catalogue the browser lists.
  Widget _kindSwitch() => Row(
    children: [
      Expanded(
        child: SegmentedButton<MediaKind>(
          key: const Key('kind-switch'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: MediaKind.live, label: _kindLabel('Live')),
            ButtonSegment(value: MediaKind.movie, label: _kindLabel('Movies')),
            ButtonSegment(
              value: MediaKind.series,
              label: _kindLabel(kindLabelTv),
            ),
            ButtonSegment(
              value: MediaKind.catchup,
              label: _kindLabel('Catch Up'),
            ),
          ],
          selected: {_kind},
          onSelectionChanged: (selection) {
            setState(() {
              _kind = selection.first;
              _group = _defaultGroup;
              _closeSeries();
            });
            unawaited(_loadSelectedGroup());
          },
        ),
      ),
      // The way out of the catalogue, beside the switch that picks which one
      // is showing. Closing it puts Browse All back on the home screen.
      _browserClose(),
    ],
  );

  /// A segment's label, kept to one line. The four segments share the
  /// sidebar's width equally, so the longest — Catch Up — would otherwise
  /// wrap; on a sidebar too narrow even for that, it shrinks instead.
  static Widget _kindLabel(String text) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );

  /// Closes the catalogue. It sits wherever the catalogue's heading is — beside
  /// the Live/Movies/TV switch, and beside the back button inside a series — so
  /// that there is always one press between the list and the home screen.
  Widget _browserClose() => IconButton(
    key: const Key('browser-close'),
    tooltip: 'Hide all channels',
    onPressed: () => _setBrowserOpen(false),
    style: _headerButton,
    iconSize: 22,
    icon: const Icon(Icons.close_rounded),
  );

  bool get _trendingAvailable =>
      widget.trendingLoader != null ||
      widget.tmdbCredentials.configured ||
      TmdbApi.configured;

  /// Restore each catalogue independently, falling back if its provider no
  /// longer carries the remembered category.
  String? get _defaultGroup {
    final library = widget.library;
    final groups = library
        .channelsOfKind(_kind)
        .map((channel) => channel.group)
        .toSet();
    if (library.hasSavedCategory(_kind)) {
      final saved = library.savedCategory(_kind);
      if (saved == null ||
          groups.contains(saved) ||
          (_kind == MediaKind.live && saved == _recentLiveGroup) ||
          (_onDemand &&
              (saved == _inProgressGroup || saved == _recommendedGroup)) ||
          (_kind == MediaKind.movie &&
              saved == _recommendedDocumentariesGroup) ||
          (_onDemand && _trendingAvailable && saved == _trendingGroup)) {
        return saved;
      }
    }
    if (_kind == MediaKind.live) {
      final exact = groups
          .where((group) => group.trim().toLowerCase() == 'premier league')
          .firstOrNull;
      return exact ??
          groups
              .where(
                (group) => RegExp(
                  r'\bpremier league\b',
                  caseSensitive: false,
                ).hasMatch(group),
              )
              .firstOrNull;
    }
    return _onDemand && _trendingAvailable ? _trendingGroup : null;
  }

  /// Whether the browser is showing films or series, the two catalogues TMDB
  /// knows about and progress is kept for.
  bool get _onDemand => _kind == MediaKind.movie || _kind == MediaKind.series;

  Future<void> _loadSelectedGroup() async {
    if (_trendingView && !_trending.containsKey(_kind)) {
      await _loadTrending(_kind);
    } else if (_recommendedView) {
      await _recommendations.load(_scope);
    }
  }

  bool get _trendingView => _group == _trendingGroup;

  /// Whether the open category is TMDB's recommendations, whole or narrowed
  /// to documentaries.
  bool get _recommendedView =>
      _group == _recommendedGroup || _group == _recommendedDocumentariesGroup;

  bool get _documentariesOnly => _group == _recommendedDocumentariesGroup;

  bool get _inProgressView => _group == _inProgressGroup;

  /// Whether the open category is the live channels last watched. It belongs
  /// to the live catalogue alone, so a stale saved category cannot leave one
  /// of the others showing an empty list under a name it never offers.
  bool get _recentLiveView =>
      _kind == MediaKind.live && _group == _recentLiveGroup;

  /// The list the open category asks TMDB for. Documentaries and films are
  /// recommended from what was watched of each, so they are two lists rather
  /// than one list filtered two ways.
  RecommendationScope get _scope =>
      (kind: _kind, documentaries: _documentariesOnly);

  Future<void> _selectGroup(String? group) async {
    setState(() => _group = group);
    unawaited(
      widget.library.setCategory(_kind, group).catchError((Object _) {}),
    );
    await _loadSelectedGroup();
  }

  Future<void> _loadTrending(MediaKind kind) async {
    if (_loadingTrending.contains(kind)) return;
    setState(() {
      _trendingRevision++;
      _loadingTrending.add(kind);
      _trendingErrors.remove(kind);
    });
    try {
      final injected = widget.trendingLoader;
      late final List<TmdbTrendingItem> items;
      if (injected != null) {
        items = await injected(kind);
      } else {
        final client = http.Client();
        try {
          items = await TmdbApi(
            client,
            readAccessToken: widget.tmdbCredentials.readAccessToken.isNotEmpty
                ? widget.tmdbCredentials.readAccessToken
                : tmdbReadAccessToken,
            apiKey: widget.tmdbCredentials.apiKey.isNotEmpty
                ? widget.tmdbCredentials.apiKey
                : tmdbApiKey,
          ).trending(kind);
        } finally {
          client.close();
        }
      }
      if (!mounted) return;
      setState(() {
        _trending[kind] = items;
        _trendingRatings[kind] = {
          for (final item in items)
            if (item.rating case final rating?)
              for (final title in item.titles) title: rating,
        };
      });
    } on TmdbException catch (error) {
      if (mounted) setState(() => _trendingErrors[kind] = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _trendingErrors[kind] =
              'Unable to load trending titles. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _trendingRevision++;
          _loadingTrending.remove(kind);
        });
      }
    }
  }

  /// [channel] with TMDB's score where the provider supplied none of its own.
  /// The provider's own score always wins: it is the one the viewer's
  /// catalogue is built on. Recommendations come back scored as trending
  /// titles do, so a row in either list carries its stars.
  Channel _scored(Channel channel) =>
      _scoredIn(channel, _recommendedView ? _scope : null);

  /// As [_scored], for a list whose recommendation scope is known outright —
  /// the home rows, each of which is drawn from one of them.
  Channel _scoredIn(Channel channel, RecommendationScope? scope) {
    if (channel.rating != null) return channel;
    final rating =
        (scope == null ? null : _recommendations.ratingFor(scope, channel)) ??
        _trendingRatings[channel.kind]?[normalizeMediaTitle(channel.name)];
    return rating == null ? channel : channel.withRating(rating);
  }

  /// The channels in [channels] that TMDB has trending, newest copy of each
  /// title only, in TMDB's order. [kind] says which trending list to match
  /// against, for the home rows that show more than one at a time.
  /// What TMDB has trending that the catalogue carries, less any series
  /// hidden as fully watched. Matched against the whole catalogue, which is
  /// the same list from one build to the next, so the matching — every title
  /// in the catalogue normalised and looked up — is done once rather than
  /// every time the library changes.
  List<Channel> _trendingVisible(MediaKind kind) {
    final library = widget.library;
    final matched = _trendingChannels(
      library.catalogueOfKind(kind),
      kind: kind,
    );
    if (kind != MediaKind.series || !library.hideWatchedSeries) return matched;
    return [
      for (final channel in matched)
        if (!library.isSeriesWatched(channel.url)) channel,
    ];
  }

  List<Channel> _trendingChannels(List<Channel> channels, {MediaKind? kind}) {
    final mediaKind = kind ?? _kind;
    final items = _trending[mediaKind];
    if (items == null) return const [];
    final cached = _trendingMatches[mediaKind];
    if (cached != null &&
        identical(cached.$1, channels) &&
        identical(cached.$2, items)) {
      return cached.$3;
    }
    final rank = <String, int>{};
    for (final (index, item) in items.indexed) {
      for (final title in item.titles) {
        rank.putIfAbsent(title, () => index);
      }
    }
    // A catalogue often carries the same title several times over, one per
    // release. They all match the one trending entry, so only the newest —
    // the highest year in brackets — is kept. A copy naming no year loses to
    // one that does, and two of those keep the provider's own order. Cinema
    // cams are never offered, so a film shows only once a proper copy is in.
    final best = <String, (int rank, int position, Channel channel)>{};
    for (final (position, channel) in channels.indexed) {
      if (channel.isCinemaCam) continue;
      final title = normalizeMediaTitle(channel.name);
      final itemRank = rank[title];
      if (itemRank == null) continue;
      final held = best[title];
      if (held == null ||
          (mediaTitleYear(channel.name) ?? -1) >
              (mediaTitleYear(held.$3.name) ?? -1)) {
        best[title] = (itemRank, position, channel);
      }
    }
    final matches = best.values.toList();
    matches.sort((a, b) {
      final byRank = a.$1.compareTo(b.$1);
      return byRank != 0 ? byRank : a.$2.compareTo(b.$2);
    });
    final result = [for (final match in matches) match.$3];
    _trendingMatches[mediaKind] = (channels, items, result);
    return result;
  }

  String get _emptyKindMessage => switch (_kind) {
    MediaKind.live => 'No live channels in this library.',
    MediaKind.movie =>
      'No movies in this library. Sign in with Xtream Codes to import a '
          'movie catalogue.',
    MediaKind.series =>
      'No TV series in this library. Sign in with Xtream Codes to import a '
          'series catalogue.',
    MediaKind.catchup =>
      'No channels with catch-up. Your provider keeps no archive for these '
          'channels, or the library needs refreshing to find out.',
  };

  String get _inProgressEmptyMessage => _kind == MediaKind.movie
      ? 'No films part-way through. Start one and it will wait for you here.'
      : 'No series part-way through. Only series you have opened are watched '
            'for, since those are the ones the app knows the episodes of.';

  String get _recommendationEmptyMessage {
    if (!_recommendations.configured) {
      return 'TMDB access has not been configured for this build.';
    }
    if (!_recommendations.hasSources(_scope)) {
      return _kind != MediaKind.movie
          ? 'Watch an episode to start getting recommendations.'
          : _documentariesOnly
          ? 'Watch a documentary to start getting recommendations.'
          : 'Watch a movie to start getting recommendations.';
    }
    return _documentariesOnly
        ? 'TMDB recommends no documentaries currently in your IPTV library.'
        : 'TMDB has no direct recommendations currently available in your IPTV library.';
  }

  /// What a card on the home screen opens: everything known about a film or a
  /// series, with the way to watch it.
  ///
  /// A film carries a Play button, focused, since that is all there is to do
  /// with one. A series carries its episodes instead — the same list the
  /// catalogue drills into — beside the description on a wide window and
  /// under it on a narrow one, opened on the episode to watch next.
  Widget _detailView(Channel channel, {required bool sideBySide}) {
    final library = widget.library;
    final resume = library.resumePoint(channel.url);
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: IconButton(
              key: const Key('detail-back'),
              // Up from the first episode reaches for this, as it reaches for
              // the catalogue's own back button.
              focusNode: _seriesBackFocus,
              tooltip: 'Back to the home screen',
              onPressed: _closeDetail,
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          ),
        ),
        Expanded(
          child: MediaInfoPanel(
            key: ValueKey(channel.url),
            channel: channel,
            library: library,
            loader: widget.infoLoader ?? _loadMediaInfo,
            tmdb: _tmdbDetails,
            onOpenTitle: _openFromCredits,
            actions: Row(
              children: [
                if (channel.kind != MediaKind.series)
                  TextButton.icon(
                    key: const Key('detail-play'),
                    autofocus: true,
                    onPressed: () => _open(channel),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(resume == null ? 'Play' : 'Resume'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    if (channel.kind != MediaKind.series) return details;
    final episodes = _seriesBrowser(
      channel,
      sideBySide: sideBySide,
      inBrowser: false,
    );
    return sideBySide
        ? Row(
            children: [
              Expanded(flex: 3, child: details),
              const VerticalDivider(width: 1),
              Expanded(flex: 2, child: episodes),
            ],
          )
        : Column(
            children: [
              Expanded(child: details),
              const Divider(height: 1),
              Expanded(child: episodes),
            ],
          );
  }

  /// The episodes of one series: drilled into from the Series catalogue, or
  /// shown beside the details a home-screen card opened.
  ///
  /// [inBrowser] is off in the second of those, where the list has the
  /// details' own heading above it and the home screen — not a pane beside a
  /// catalogue — on the other side of it.
  Widget _seriesBrowser(
    Channel series, {
    required bool sideBySide,
    bool inBrowser = true,
  }) {
    final episodes = _episodes;
    return CustomScrollView(
      controller: _episodeScroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 20, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (inBrowser)
                  Row(
                    children: [
                      IconButton(
                        key: const Key('series-back'),
                        focusNode: _seriesBackFocus,
                        autofocus: true,
                        tooltip: 'Back to series',
                        onPressed: _closeSeriesAndRestore,
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      Expanded(
                        child: Text(
                          kindLabelTv,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                letterSpacing: 2,
                                color: Colors.white54,
                              ),
                        ),
                      ),
                      _browserClose(),
                    ],
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 0, 0),
                  child: Text(
                    series.name,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (episodes != null && _episodeError == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 0, 0),
                    child: Text(
                      '${episodes.length} episode'
                      '${episodes.length == 1 ? '' : 's'}',
                      style: const TextStyle(color: Colors.white54),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_episodeError != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 32),
                    const SizedBox(height: 12),
                    Text(_episodeError!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      onPressed: () => _openSeries(series),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (episodes == null)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else
          SliverFixedExtentList.builder(
            itemExtent: _episodeExtent,
            itemCount: episodes.length,
            itemBuilder: (context, index) {
              final episode = episodes[index];
              final resume = index == widget.library.resumeIndex(episodes);
              final progress = widget.library.progressFor(episode.url);
              return ChannelTile(
                channel: episode,
                selected: _selected?.url == episode.url,
                // The star on an episode acts on the series it belongs to.
                focusNode: _restoreEpisodeUrl == episode.url
                    ? _episodeReturnFocus
                    : _resumeFocusUrl == episode.url
                    ? _resumeFocus
                    : null,
                onArrowUp: index == 0
                    ? () => _seriesBackFocus.requestFocus()
                    : null,
                onArrowDown: index == episodes.length - 1 ? () {} : null,
                onArrowRight: sideBySide && inBrowser
                    ? _leaveBrowserForHome
                    : null,
                onHighlighted: (highlighted) {
                  if (!highlighted) return;
                  _episodeReturnUrl = episode.url;
                  if (sideBySide && inBrowser) _previewChannel(episode);
                },
                onHover: (hovering) {
                  if (hovering && inBrowser) _previewChannel(episode);
                },
                watched: widget.library.isWatched(episode.url),
                progress: progress?.fraction ?? 0,
                badge: resume
                    ? (progress?.resumable ?? false ? 'Resume' : 'Next up')
                    : null,
                onMenu: () => _showItemMenu(episode, favoriteTarget: series),
                onPlay: () => _open(episode),
              );
            },
          ),
      ],
    );
  }

  Widget _channelBrowser({bool sideBySide = false}) {
    final series = _series;
    if (series != null) return _seriesBrowser(series, sideBySide: sideBySide);
    final archive = _archive;
    if (archive != null) {
      return _archiveBrowser(archive, sideBySide: sideBySide);
    }
    final library = widget.library;
    final groups = library.groupsOfKind(_kind);
    final query = _search.text.toLowerCase().trim();
    final itemsKey = (
      library.revision,
      _recommendationRevision,
      _trendingRevision,
      _kind,
      _group,
      query,
      _recommendationSort,
    );
    if (_browserItemsKey != itemsKey) {
      _browserItemsKey = itemsKey;
      final kindChannels = library.channelsOfKind(_kind);
      final filteredChannels = _recentLiveView
          // Already newest first, and already one entry per channel: the
          // library keeps this list in the order it is shown in.
          ? library.recentlyViewedLive
          : _trendingView
          ? _trendingVisible(_kind)
          : _recommendedView
          ? _recommendations.forScope(_scope, sort: _recommendationSort)
          : _inProgressView
          // A series answers for itself, as it does in the home screen's own
          // In Progress row: what is left of one is a list to pick from, so
          // the series carries the whole of what has been watched of it rather
          // than showing one episode out of the middle.
          ? (_kind == MediaKind.series
                ? library.inProgressSeries()
                : library.inProgress(_kind))
          : kindChannels;

      _browserItems = filteredChannels
          .where(
            (channel) =>
                (_group == null ||
                    _trendingView ||
                    _recommendedView ||
                    _inProgressView ||
                    _recentLiveView ||
                    channel.group == _group) &&
                (!_documentariesOnly || channel.isDocumentary) &&
                (query.isEmpty ||
                    channel.name.toLowerCase().contains(query) ||
                    channel.group.toLowerCase().contains(query)),
          )
          .toList();
    }
    final visible = _browserItems;
    return CustomScrollView(
      controller: _browserScroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Focus(focusNode: _kindSwitchRegion, child: _kindSwitch()),
                const SizedBox(height: 10),
                // The category comes first: the search below it looks inside
                // whatever the category has narrowed the list to. The dropdown
                // carries no floating label, which the focus ring drawn around
                // the field would sit straight over.
                // Live with no categories at all still gets the dropdown
                // once something has been watched: Recently Viewed would
                // otherwise be the one entry with no way to reach it.
                if (groups.isNotEmpty ||
                    _onDemand ||
                    (_kind == MediaKind.live &&
                        library.recentlyViewedLive.isNotEmpty))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: FocusRing(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(_group),
                        focusNode: _categoryFocus,
                        initialValue:
                            groups.contains(_group) ||
                                _trendingView ||
                                _recommendedView ||
                                _inProgressView ||
                                _recentLiveView
                            ? _group
                            : null,
                        isExpanded: true,
                        decoration: const InputDecoration(isDense: true),
                        items: [
                          const DropdownMenuItem<String>(
                            value: null,
                            child: Text('All categories'),
                          ),
                          // Live's counterpart to In Progress, and offered
                          // in its place: only live channels are recorded
                          // here, and only live has no progress to resume.
                          if (_kind == MediaKind.live)
                            const DropdownMenuItem<String>(
                              value: _recentLiveGroup,
                              child: Text('Recently Viewed'),
                            ),
                          if (_trendingAvailable && _onDemand)
                            DropdownMenuItem<String>(
                              value: _trendingGroup,
                              child: Text(
                                _kind == MediaKind.movie
                                    ? 'Trending Movies'
                                    : 'Trending this week',
                              ),
                            ),
                          if (_onDemand)
                            const DropdownMenuItem<String>(
                              value: _inProgressGroup,
                              child: Text('In Progress'),
                            ),
                          if (_onDemand)
                            DropdownMenuItem<String>(
                              value: _recommendedGroup,
                              child: Text(
                                _kind == MediaKind.movie
                                    ? 'Recommended Movies'
                                    : 'Recommended',
                              ),
                            ),
                          // Documentaries are filed with the films, so the
                          // narrowed list is offered only there.
                          if (_kind == MediaKind.movie)
                            const DropdownMenuItem<String>(
                              value: _recommendedDocumentariesGroup,
                              child: Text('Recommended Documentaries'),
                            ),
                          ...groups.map(
                            (group) => DropdownMenuItem(
                              value: group,
                              child: Text(
                                group,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: _selectGroup,
                      ),
                    ),
                  ),
                if (_recommendedView)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: FocusRing(
                      child: DropdownButtonFormField<RecommendationSort>(
                        key: const Key('recommendation-sort'),
                        initialValue: _recommendationSort,
                        isExpanded: true,
                        decoration: const InputDecoration(isDense: true),
                        items: const [
                          DropdownMenuItem(
                            value: RecommendationSort.newest,
                            child: Text('Newest'),
                          ),
                          DropdownMenuItem(
                            value: RecommendationSort.mostRecommended,
                            child: Text('Most recommended'),
                          ),
                        ],
                        onChanged: (sort) {
                          if (sort != null) {
                            setState(() => _recommendationSort = sort);
                            unawaited(
                              _persist(
                                widget.library.setRecommendationSort(sort.name),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ),
                RemoteSearchField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  hintText: switch (_kind) {
                    MediaKind.live => 'Search channels',
                    MediaKind.movie => 'Search movies',
                    MediaKind.series => 'Search TV series',
                    MediaKind.catchup => 'Search catch-up channels',
                  },
                ),
              ],
            ),
          ),
        ),
        if (_trendingView && _loadingTrending.contains(_kind))
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_trendingView && _trendingErrors[_kind] != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _trendingErrors[_kind]!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      key: const Key('retry-trending'),
                      onPressed: () => _loadTrending(_kind),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (_recommendedView && _recommendations.loading(_scope))
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_recommendedView && _recommendations.error(_scope) != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _recommendations.error(_scope)!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      key: const Key('retry-recommendations'),
                      onPressed: () =>
                          _recommendations.load(_scope, force: true),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  library.countOfKind(_kind) == 0
                      ? _emptyKindMessage
                      : _trendingView
                      ? 'None of this week’s TMDB trending titles are in your library.'
                      : _recommendedView
                      ? _recommendationEmptyMessage
                      : _inProgressView
                      ? _inProgressEmptyMessage
                      : _recentLiveView
                      ? 'No channels watched yet. The last '
                            '${Library.maxRecentLive} you put on will wait '
                            'for you here.'
                      : 'Nothing matches. Try another search or category.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, height: 1.5),
                ),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              // Scored a row at a time rather than up front, so a catalogue of
              // tens of thousands is not copied to show a screenful.
              final channel = _scored(visible[index]);
              final active = _selected?.url == channel.url;
              final score = _recommendedView
                  ? _recommendations.scoreFor(_scope, channel)
                  : null;
              // Favouriting an episode favourites the series it came out of,
              // as it does everywhere else the episode appears.
              // In Progress lists series as themselves, so only the film
              // catalogue's episodes still stand in for one.
              final series = _inProgressView
                  ? library.seriesForEpisode(channel.url)
                  : null;
              final favoriteTarget = series ?? channel;
              final starrable = Library.canFavorite(favoriteTarget);
              return ChannelTile(
                channel: channel,
                subtitle: _recommendedView
                    ? _recommendations.subtitleFor(_scope, channel)
                    // An episode on its own says little: the series it came
                    // out of is what tells one "Episode 3" from another. A
                    // series says how far through it the viewer is, as its
                    // card does on the home screen.
                    : series?.name ??
                          (_inProgressView
                              ? switch (library.seriesWatchCount(channel.url)) {
                                  (final seen, final total) =>
                                    '$seen/$total watched',
                                  null => null,
                                }
                              : _kind == MediaKind.catchup
                              ? switch (channel.catchupDays) {
                                  1 => '1 day of catch-up',
                                  final days => '$days days of catch-up',
                                }
                              : null),
                priority: score == null
                    ? null
                    : RecommendationPriority(
                        rank: score.rank,
                        matches: score.matches,
                        label:
                            _recommendations.subtitleFor(_scope, channel) ?? '',
                      ),
                selected: active,
                favorite: starrable && library.isFavorite(favoriteTarget.url),
                autofocus: index == 0 && _restoreBrowserUrl == null,
                watched: library.isWatched(channel.url),
                progress: library.progressFor(channel.url)?.fraction ?? 0,
                onToggleFavorite: starrable
                    ? () => _persist(library.toggleFavorite(favoriteTarget))
                    : null,
                onMenu: () => _showItemMenu(
                  channel,
                  favoriteTarget: series,
                  canDismissRecommendation: _recommendedView,
                ),
                onArrowRight: sideBySide ? _leaveBrowserForHome : null,
                // The catalogue is one focus region. At its foot Down stops
                // here rather than escaping into the home-screen pane.
                onArrowDown: index == visible.length - 1 ? () {} : null,
                onHighlighted: (highlighted) {
                  if (!highlighted) return;
                  _browserReturnUrl = channel.url;
                  if (sideBySide) _previewChannel(_details(channel));
                },
                onHover: (hovering) {
                  if (hovering) _previewChannel(_details(channel));
                },
                focusNode: _restoreBrowserUrl == channel.url
                    ? _browserReturnFocus
                    : index == 0
                    ? _firstRowFocus
                    : null,
                onPlay: () => _kind == MediaKind.catchup
                    ? _openArchive(channel)
                    : _activateRow(channel),
              );
            },
          ),
      ],
    );
  }

  /// The programmes one channel's archive can replay, drilled into from the
  /// Catch Up catalogue. Each row says when it went out; the list leads with
  /// the most recent, and the day each aired is its category.
  Widget _archiveBrowser(Channel channel, {required bool sideBySide}) {
    final programmes = _programmes;
    final heading = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(letterSpacing: 2, color: Colors.white54);
    return CustomScrollView(
      controller: _episodeScroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 20, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      key: const Key('catchup-back'),
                      focusNode: _seriesBackFocus,
                      autofocus: true,
                      tooltip: 'Back to catch-up channels',
                      onPressed: _closeSeriesAndRestore,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    Expanded(child: Text('CATCH UP', style: heading)),
                    _browserClose(),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 0, 0),
                  child: Text(
                    channel.name,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (programmes != null && _programmeError == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 0, 0),
                    child: Text(
                      '${programmes.length} programme'
                      '${programmes.length == 1 ? '' : 's'}',
                      style: const TextStyle(color: Colors.white54),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_programmeError != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 32),
                    const SizedBox(height: 12),
                    Text(_programmeError!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      key: const Key('retry-catchup'),
                      onPressed: () => _openArchive(channel),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (programmes == null)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (programmes.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Nothing from this channel is archived yet.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, height: 1.5),
                ),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: programmes.length,
            itemBuilder: (context, index) {
              final programme = programmes[index];
              final start = DateTime.tryParse(
                programme.metadata['start'] ?? '',
              );
              final end = DateTime.tryParse(programme.metadata['end'] ?? '');
              return ChannelTile(
                channel: programme,
                selected: _selected?.url == programme.url,
                subtitle: start == null || end == null
                    ? programme.group
                    : '${programme.group} · ${formatGuideSlot(start, end)}',
                focusNode: _restoreEpisodeUrl == programme.url
                    ? _episodeReturnFocus
                    : index == 0
                    ? _resumeFocus
                    : null,
                onArrowUp: index == 0
                    ? () => _seriesBackFocus.requestFocus()
                    : null,
                onArrowDown: index == programmes.length - 1 ? () {} : null,
                onArrowRight: sideBySide ? _leaveBrowserForHome : null,
                onHighlighted: (highlighted) {
                  if (highlighted) _episodeReturnUrl = programme.url;
                },
                progress:
                    widget.library.progressFor(programme.url)?.fraction ?? 0,
                onMenu: () => _showItemMenu(programme),
                onPlay: () => _open(programme),
              );
            },
          ),
      ],
    );
  }

  Widget _emptyLibrary() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.playlist_add_rounded,
            size: 48,
            color: Color(0xFF8AE8BE),
          ),
          const SizedBox(height: 16),
          const Text(
            'Your next channel starts here',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          const Text(
            'Add your provider’s playlist to browse and watch. Your library stays on this device.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, height: 1.5),
          ),
          const SizedBox(height: 24),
          TextButton.icon(
            autofocus: true,
            onPressed: _busy ? null : _importXtream,
            icon: const Icon(Icons.login),
            label: const Text('Xtream Codes login'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy ? null : () => _import(fromFile: false),
            icon: const Icon(Icons.link),
            label: const Text('Add playlist URL'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy ? null : () => _import(fromFile: true),
            icon: const Icon(Icons.folder_open),
            label: const Text('Choose M3U file'),
          ),
        ],
      ),
    ),
  );

  /// How far through the stream is, over the controls: the elapsed time, a
  /// bar to drag, and what is left to run. A live stream has no length to
  /// measure against, so nothing is shown for one.
  Widget _playerProgress() {
    final duration = _playbackController.duration;
    if (duration <= Duration.zero) return const SizedBox.shrink();
    final position = _scrubTo ?? _playbackController.position;
    final shown = position < duration ? position : duration;
    final fraction = (shown.inMilliseconds / duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    const style = TextStyle(
      color: Colors.white70,
      fontSize: 12,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 4),
      // The focus stop spans the whole row, clocks included, rather than the
      // track alone: a direction moves between things that overlap, and the
      // close button sits out beyond the track's right edge — up from it
      // found nothing to go to and dropped the focus altogether.
      child: Focus(
        focusNode: _playerScrubFocus,
        onFocusChange: (focused) {
          // Moving off the bar commits wherever it was left, rather than
          // abandoning a scrub the viewer meant.
          if (!focused) _commitScrub();
          setState(() {});
        },
        onKeyEvent: _onScrubKey,
        child: Row(
          children: [
            Text(formatPlaybackTime(shown), style: style),
            Expanded(
              // The Slider itself never takes the focus: it would swallow
              // those keys and step by a size of its own choosing.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _playerScrubFocus.hasFocus
                        ? const Color(0xFF8AE8BE)
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: ExcludeFocus(
                  child: SliderTheme(
                    data: SliderThemeData(
                      trackHeight: _playerScrubFocus.hasFocus ? 7 : 5,
                      activeTrackColor: const Color(0xFF8AE8BE),
                      inactiveTrackColor: Colors.white24,
                      thumbColor: const Color(0xFF8AE8BE),
                      overlayColor: const Color(0x338AE8BE),
                      thumbShape: RoundSliderThumbShape(
                        enabledThumbRadius: _playerScrubFocus.hasFocus ? 10 : 7,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 16,
                      ),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: Slider(
                      key: const Key('playback-progress'),
                      value: fraction,
                      onChanged: (value) {
                        // Scrubbing keeps the controls up: they must not fade
                        // out from under the finger holding them.
                        _showControls();
                        setState(() => _scrubTo = duration * value);
                      },
                      onChangeEnd: (value) {
                        final target = duration * value;
                        setState(() => _scrubTo = target);
                        _scrubCommitTimer?.cancel();
                        unawaited(_playbackController.seekTo(target));
                      },
                    ),
                  ),
                ),
              ),
            ),
            // Time left rather than the total, which is the number a viewer
            // deciding whether to carry on is actually after.
            Text('-${formatPlaybackTime(duration - shown)}', style: style),
          ],
        ),
      ),
    );
  }

  /// Where a drag has taken the bar, held until the player reports arriving
  /// there. Without it the bar snaps back to the old position for the moment
  /// the seek takes, which reads as the drag having been refused.
  Duration? _scrubTo;

  /// A remote scrubs in steps, so the seek waits for the presses to stop
  /// rather than reopening the stream at every one of them.
  Timer? _scrubCommitTimer;
  static const _scrubCommitDelay = Duration(milliseconds: 700);

  /// The button the bar was reached from, so down goes back to it rather
  /// than to wherever a direction happens to land.
  FocusNode? _scrubCameFrom;

  /// Up from the buttons goes to the bar. Directional traversal decides by
  /// what overlaps what, and the close button sits out beyond the track's
  /// right edge: up from it found nothing and dropped the focus. The row the
  /// buttons sit in has one thing above it, so this says so outright.
  KeyEventResult _onControlsKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    // A live stream has no bar to go up to.
    if (_playbackController.duration <= Duration.zero) {
      return KeyEventResult.ignored;
    }
    _scrubCameFrom = FocusManager.instance.primaryFocus;
    _showControls();
    _playerScrubFocus.requestFocus();
    return KeyEventResult.handled;
  }

  /// Left and right on the bar, OK to go there without waiting, and down back
  /// to the button the bar was reached from.
  KeyEventResult _onScrubKey(FocusNode node, KeyEvent event) {
    // Held keys arrive as repeats, which is what scrubbing a long film needs.
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _showControls();
      (_scrubCameFrom ?? _playerPlayFocus).requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _nudgeScrub(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _nudgeScrub(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select) {
      if (_scrubTo == null) return KeyEventResult.ignored;
      _showControls();
      _commitScrub();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Moves the bar a step, sized as a hundredth of the stream so crossing a
  /// film takes the same number of presses whatever its length, and never
  /// less than fifteen seconds.
  void _nudgeScrub(int direction) {
    final duration = _playbackController.duration;
    if (duration <= Duration.zero) return;
    final step = Duration(seconds: (duration.inSeconds ~/ 100).clamp(15, 120));
    var target = (_scrubTo ?? _playbackController.position) + step * direction;
    if (target < Duration.zero) target = Duration.zero;
    if (target > duration) target = duration;
    _showControls();
    setState(() => _scrubTo = target);
    _scrubCommitTimer?.cancel();
    _scrubCommitTimer = Timer(_scrubCommitDelay, _commitScrub);
  }

  void _commitScrub() {
    _scrubCommitTimer?.cancel();
    _scrubCommitTimer = null;
    final target = _scrubTo;
    if (target == null) return;
    unawaited(_playbackController.seekTo(target));
  }

  void _onPlaybackProgress() {
    final target = _scrubTo;
    if (target == null) return;
    final drift = _playbackController.position - target;
    if (drift.abs() < const Duration(seconds: 1)) {
      setState(() => _scrubTo = null);
    }
  }

  /// Playback fills the screen on every platform. The controls sit over the
  /// video so nothing shrinks the picture, and Back closes the player.
  Widget _fullscreenPlayer(Channel channel, {required bool active}) {
    // Favouriting an episode favourites its whole series.
    final favoriteTarget = _selectedSeries ?? channel;
    final favorite = widget.library.isFavorite(favoriteTarget.url);
    return Focus(
      focusNode: _playerFocus,
      // Focused only on purpose, never by a direction: it covers the screen,
      // so traversal would land on it rather than on the bar above the
      // buttons.
      skipTraversal: true,
      onKeyEvent: (node, event) {
        final key = event.logicalKey;
        // Back puts the controls away, or leaves the player when they are
        // already away. The release is claimed too: Android turns a Back
        // release nobody claimed into a second Back of its own, which closed
        // the player a moment after the press had only put the controls away.
        if (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.browserBack) {
          if (event is KeyDownEvent) {
            _claimBackRelease = true;
            _handleBack();
          }
          return KeyEventResult.handled;
        }
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        // OK on a failed stream tries it again, wherever focus happens to be.
        if (_playerError &&
            (key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter ||
                key == LogicalKeyboardKey.select ||
                key == LogicalKeyboardKey.space)) {
          _retryPlayback();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.mediaPlayPause ||
            key == LogicalKeyboardKey.pause ||
            key == LogicalKeyboardKey.space) {
          unawaited(_playbackController.playOrPause());
          _showControls();
          return KeyEventResult.handled;
        }
        // Left and right skip while the picture is clear, and move between
        // the control bar's buttons while it is up — a remote has no other
        // way to reach them.
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          if (_controlsVisible) {
            // Nothing in the bar holds the focus when it came up without a
            // key — the player opening, or a tap — so a direction has nothing
            // to move between. It lands on the buttons first.
            _showControls(takeFocus: _playerFocus.hasPrimaryFocus);
            return KeyEventResult.ignored;
          }
          unawaited(
            _playbackController.seekBy(
              Duration(seconds: key == LogicalKeyboardKey.arrowLeft ? -30 : 30),
            ),
          );
          // The bar stays down so the next press skips again rather than
          // being spent on bringing it back.
          return KeyEventResult.handled;
        }
        // The first press after the controls fade only brings them back.
        if (!_controlsVisible) {
          _showControls(takeFocus: true);
          return KeyEventResult.handled;
        }
        // Controls that came up without a key — a tap, or the player opening —
        // leave the focus on the player itself, where a direction has nothing
        // to move between. This puts it on the buttons instead.
        if (_playerFocus.hasPrimaryFocus) {
          _showControls(takeFocus: true);
          return KeyEventResult.handled;
        }
        _showControls();
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        onHover: (_) => _showControls(),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => _controlsVisible ? _hideControls() : _showControls(),
          child: _playerLayers(
            channel,
            favoriteTarget,
            favorite,
            active: active,
          ),
        ),
      ),
    );
  }

  Widget _playerLayers(
    Channel channel,
    Channel favoriteTarget,
    bool favorite, {
    required bool active,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Builder(
          builder: (context) {
            // Progress is best-effort: a failed write must not interrupt
            // playback with a message.
            void report(Duration position, Duration duration) {
              _resumeAt = position;
              if (duration > Duration.zero) {
                final fraction =
                    position.inMilliseconds / duration.inMilliseconds;
                if (fraction >= watchedFraction) {
                  _watchedThresholdReached = true;
                }
                if (!_upcomingClearedForPlayback &&
                    channel.kind != MediaKind.catchup &&
                    WatchProgress(
                      position: position,
                      duration: duration,
                    ).started) {
                  _upcomingClearedForPlayback = true;
                  _removeStartedUpcoming(_selectedSeries ?? channel);
                }
              }
              unawaited(
                widget.library
                    .recordProgress(channel.url, position, duration)
                    .catchError((Object _) {}),
              );
            }

            final request = PlaybackRequest(
              channel: channel,
              startAt: _resumeAt,
              onProgress: report,
              onCompleted: _onPlaybackCompleted,
              retryToken: _retryToken,
              onErrorChanged: _onPlayerError,
              controller: _playbackController,
              matchDisplay: (playerFrameRate) =>
                  _matchDisplay(channel, playerFrameRate),
              subtitlePreferences: widget.library.subtitlePreferencesFor(
                _selectedSeries?.url ?? channel.url,
              ),
              active: active,
            );
            final build = widget.playbackBuilder;
            return build != null
                ? build(request)
                : Playback(
                    channel: channel,
                    startAt: request.startAt,
                    onProgress: request.onProgress,
                    onCompleted: request.onCompleted,
                    retryToken: request.retryToken,
                    onErrorChanged: request.onErrorChanged,
                    controller: request.controller,
                    matchDisplay: request.matchDisplay,
                    subtitlePreferences: request.subtitlePreferences,
                    active: active,
                  );
          },
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            ignoring: !_controlsVisible,
            child: ExcludeFocus(
              excluding: !_controlsVisible,
              // The bar and its buttons are a world of their own for the
              // directional buttons, so a direction can only ever move
              // between them and never onto the screen behind the player.
              child: FocusScope(
                node: _playerControlsScope,
                child: AnimatedOpacity(
                  opacity: _controlsVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xE6000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 24, 12, 6),
                        child: AnimatedBuilder(
                          // Only while it can be seen. The clock changes every
                          // second, and on Android every frame drawn over the
                          // video is drawn on the thread that delivers the
                          // remote's keys: a bar redrawn behind a clear picture
                          // is what kept Back waiting.
                          animation: _controlsVisible
                              ? _playbackController
                              : const AlwaysStoppedAnimation<double>(0),
                          builder: (context, _) => Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _playerProgress(),
                              Focus(
                                // Never focused itself: it is here to hear the
                                // keys its buttons did not use.
                                canRequestFocus: false,
                                skipTraversal: true,
                                onKeyEvent: _onControlsKey,
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.play_circle_outline,
                                      color: Color(0xFF8AE8BE),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        channel.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ),
                                    // Only shown once the display has actually been
                                    // put into the stream's own refresh rate.
                                    if (_playbackController.displayMatch !=
                                        null)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          left: 10,
                                          right: 4,
                                        ),
                                        child: Text(
                                          _playbackController.displayMatch!,
                                          style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 12,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ),
                                    IconButton(
                                      tooltip: 'Back 30 seconds',
                                      onPressed: () => unawaited(
                                        _playbackController.seekBy(
                                          const Duration(seconds: -30),
                                        ),
                                      ),
                                      icon: const Icon(Icons.replay_30_rounded),
                                    ),
                                    IconButton(
                                      focusNode: _playerPlayFocus,
                                      tooltip: _playbackController.playing
                                          ? 'Pause'
                                          : 'Play',
                                      onPressed: () => unawaited(
                                        _playbackController.playOrPause(),
                                      ),
                                      icon: Icon(
                                        _playbackController.playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Forward 30 seconds',
                                      onPressed: () => unawaited(
                                        _playbackController.seekBy(
                                          const Duration(seconds: 30),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.forward_30_rounded,
                                      ),
                                    ),
                                    if (_displayRates.length > 1)
                                      IconButton(
                                        key: const Key('display-rate'),
                                        tooltip: 'Display refresh rate',
                                        onPressed: () =>
                                            _chooseDisplayRate(channel),
                                        icon: Icon(
                                          Icons.display_settings_outlined,
                                          color:
                                              widget.library.displayRateFor(
                                                    channel.url,
                                                  ) ==
                                                  null
                                              ? Colors.white70
                                              : const Color(0xFF8AE8BE),
                                        ),
                                      ),
                                    IconButton(
                                      key: const Key('subtitle-settings'),
                                      tooltip: 'Subtitle settings',
                                      onPressed:
                                          _playbackController.hasSubtitles
                                          ? () => _showSubtitleSettings(channel)
                                          : null,
                                      icon: Icon(
                                        _playbackController.subtitlesEnabled
                                            ? Icons.subtitles_rounded
                                            : Icons.subtitles_off_rounded,
                                      ),
                                    ),
                                    // Live channels alone are starrable, so a
                                    // film or an episode has no star here.
                                    if (Library.canFavorite(favoriteTarget))
                                      IconButton(
                                        tooltip: _favoriteLabel(
                                          favoriteTarget,
                                          favorite: favorite,
                                        ),
                                        onPressed: () => _persist(
                                          widget.library.toggleFavorite(
                                            favoriteTarget,
                                          ),
                                        ),
                                        icon: Icon(
                                          favorite
                                              ? Icons.star_rounded
                                              : Icons.star_outline_rounded,
                                          color: favorite
                                              ? const Color(0xFF8AE8BE)
                                              : Colors.white70,
                                        ),
                                      ),
                                    IconButton(
                                      focusNode: _playerCloseFocus,
                                      tooltip: 'Close player',
                                      onPressed: _closePlayer,
                                      icon: const Icon(Icons.close),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
