import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'channel.dart';
import 'channel_tile.dart';
import 'favorite_tile.dart';
import 'hls_playlist.dart';
import 'library.dart';
import 'media_info_dialog.dart';
import 'playback.dart';
import 'remote_search_field.dart';
import 'settings_screen.dart';
import 'system_channel.dart';
import 'tmdb_api.dart';
import 'tmdb_recommendations.dart';
import 'xtream_api.dart';
import 'xtream_login_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  final library = Library(preferences);
  var tmdbCredentials = const TmdbCredentials();
  try {
    tmdbCredentials = TmdbCredentials.fromEnv(
      await rootBundle.loadString('assets/config/tmdb.env'),
    );
  } catch (_) {
    // The ignored local file is optional; build-time defines remain useful
    // for automated builds that do not keep a workspace credential file.
  }
  runApp(IptvApp(library: library, tmdbCredentials: tmdbCredentials));
}

/// Everything the video surface needs, gathered so the builder below stays
/// stable as the player grows.
class PlaybackRequest {
  const PlaybackRequest({
    required this.channel,
    required this.startAt,
    required this.onProgress,
    required this.retryToken,
    required this.onErrorChanged,
    required this.controller,
    required this.matchDisplay,
  });

  final Channel channel;
  final Duration? startAt;
  final void Function(Duration position, Duration duration) onProgress;

  /// Bumped to reopen the stream, which is how a remote retries a failure.
  final int retryToken;
  final ValueChanged<bool> onErrorChanged;
  final PlaybackController controller;

  /// Puts the display into the right refresh rate once the stream is running,
  /// given what the player itself could read.
  final Future<void> Function(double? playerFrameRate) matchDisplay;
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
    this.playbackBuilder,
    this.infoLoader,
    this.trendingLoader,
    this.recommendationLoader,
    this.tmdbCredentials = const TmdbCredentials(),
    this.updateDownloader,
    this.updateInstaller,
    this.releaseChecker,
  });
  final Library library;
  final XtreamLoader? xtreamLoader;

  /// Re-reads the catalogue with the stored login. Left null outside tests,
  /// where the real provider request is used.
  final CatalogueRefresher? catalogueRefresher;
  final SeriesLoader? seriesLoader;
  final PlaybackBuilder? playbackBuilder;
  final InfoLoader? infoLoader;
  final TrendingLoader? trendingLoader;
  final RecommendationLoader? recommendationLoader;
  final TmdbCredentials tmdbCredentials;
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
      xtreamLoader: xtreamLoader,
      catalogueRefresher: catalogueRefresher,
      seriesLoader: seriesLoader,
      playbackBuilder: playbackBuilder,
      infoLoader: infoLoader,
      trendingLoader: trendingLoader,
      recommendationLoader: recommendationLoader,
      tmdbCredentials: tmdbCredentials,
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
    this.playbackBuilder,
    this.infoLoader,
    this.trendingLoader,
    this.recommendationLoader,
    this.tmdbCredentials = const TmdbCredentials(),
    this.updateDownloader,
    this.updateInstaller,
    this.releaseChecker,
  });
  final Library library;
  final XtreamLoader? xtreamLoader;

  /// Re-reads the catalogue with the stored login. Left null outside tests,
  /// where the real provider request is used.
  final CatalogueRefresher? catalogueRefresher;
  final SeriesLoader? seriesLoader;
  final PlaybackBuilder? playbackBuilder;
  final InfoLoader? infoLoader;
  final TrendingLoader? trendingLoader;
  final RecommendationLoader? recommendationLoader;
  final TmdbCredentials tmdbCredentials;
  final UpdateDownloader? updateDownloader;
  final Future<InstallOutcome> Function(String path)? updateInstaller;
  final ReleaseChecker? releaseChecker;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// What the series catalogue is called throughout the app. Providers call it
/// "series"; on a television it reads as TV, which is what the switch, the
/// headings and the favourites filter all say.
const kindLabelTv = 'TV';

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
  final _search = TextEditingController();
  late final TmdbRecommendations _recommendations;
  RecommendationSort _recommendationSort = RecommendationSort.newest;

  /// The title bar is deliberately shallow so the catalogue starts as near the
  /// top of a television screen as it can. Its buttons drop the app's usual
  /// 52 px minimum to match, rather than forcing the bar taller.
  static const _titleBarHeight = 40.0;
  static final _titleBarButton = IconButton.styleFrom(
    minimumSize: const Size(40, 36),
    padding: EdgeInsets.zero,
  );

  /// Favourites and the channel browser are marked as regions so that showing
  /// or hiding the browser can hand focus to the right place. These are plain
  /// focus parents rather than scopes: a scope would confine the directional
  /// buttons to one region, cutting the title bar and the other region off
  /// from a TV remote.
  final _homeRegion = FocusNode(debugLabel: 'favourites', skipTraversal: true)
    ..canRequestFocus = false;
  final _browserRegion = FocusNode(debugLabel: 'browser', skipTraversal: true)
    ..canRequestFocus = false;

  /// The title bar, marked so it can be held out of reach while Up is being
  /// held down, and so an empty list can still be left through it.
  final _headerRegion = FocusNode(debugLabel: 'title bar', skipTraversal: true)
    ..canRequestFocus = false;

  /// The Live/Movies/TV switch. Reaching a list with nothing in it lands here:
  /// picking another catalogue is the only way out of an empty one.
  final _kindSwitchRegion =
      FocusNode(debugLabel: 'kind switch', skipTraversal: true)
        ..canRequestFocus = false;

  /// Holding Up runs the highlight to the top of a list, and letting it carry
  /// straight on into the title bar overshoots the Live/Movies/TV switch most
  /// viewers were heading for. The bar is shut off for as long as Up keeps
  /// arriving, and stays shut until the button has been released and settled,
  /// so reaching it takes a fresh press.
  static const _headerHoldGap = Duration(milliseconds: 250);
  static const _headerSettle = Duration(milliseconds: 450);
  Timer? _headerTimer;
  DateTime? _lastUpAt;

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
  Timer? _previewTimer;
  static const _previewDelay = Duration(milliseconds: 300);

  /// Fullscreen playback: where to pick up, and the fading controls.
  Duration? _resumeAt;

  /// The series the playing episode belongs to, if any.
  Channel? _selectedSeries;
  final _playerFocus = FocusNode(debugLabel: 'player');
  final _playerCloseFocus = FocusNode(debugLabel: 'close player');
  final _playerScrubFocus = FocusNode(debugLabel: 'seek bar');
  final _playerControlsScope = FocusScopeNode(debugLabel: 'player controls');
  final _playbackController = PlaybackController();
  bool _controlsVisible = true;
  Timer? _controlsTimer;

  /// A failed stream keeps its controls up, and OK retries it: the button on
  /// the failure overlay cannot be reached by a remote.
  bool _playerError = false;
  int _retryToken = 0;
  bool _watchedThresholdReached = false;
  bool _watchedBeforePlayback = false;

  /// When the player last closed. Back is easy to press twice on a remote, and
  /// the second press would otherwise land on the browser behind and close it,
  /// losing the viewer's place.
  DateTime? _playerClosedAt;
  static const _backGuard = Duration(milliseconds: 700);
  Channel? _selected;
  String? _group;

  /// Which kind of favourite the home grid is showing, or null for all of
  /// them. Reorder mode ignores it: order is a property of the whole list, so
  /// it cannot be rearranged through a partial view of it.
  MediaKind? _favoritesFilter;

  /// The refresh rates the display offers, read once. Empty where the host
  /// cannot switch modes, which is where the choice is not offered at all.
  List<double> _displayRates = const [];

  /// A catalogue read is running. It only disables the refresh button; the
  /// rest of the app stays usable, since the work is on another isolate and
  /// the viewer did not ask to wait for it.
  bool _refreshing = false;

  /// Checks whether the catalogue has gone stale. A television app is left
  /// running for days at a time, so a check at startup is not enough.
  Timer? _refreshTimer;
  static const _refreshCheckEvery = Duration(hours: 1);

  final Map<MediaKind, List<TmdbTrendingItem>> _trending = {};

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
    _recommendationSort =
        RecommendationSort.values
            .asNameMap()[widget.library.recommendationSort] ??
        RecommendationSort.newest;
    FocusManager.instance.addListener(_trackFocus);
    _playbackController.addListener(_onPlaybackProgress);
    HardwareKeyboard.instance.addHandler(_guardHeader);
    // The channel list opens with the app, and takes the focus, unless the
    // viewer has turned that off in Settings.
    _browserOpen =
        widget.library.browserOnStart && widget.library.channels.isNotEmpty;
    if (_browserOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusBrowser();
      });
    }
    unawaited(_loadHandheld());
    unawaited(_loadDisplayRates());
    unawaited(_applyAppRefreshRate());
    _watchForStaleCatalogue();
    // Trending is the catalogue most worth opening on, so it is the category
    // each of the on-demand lists starts in.
    _group = _defaultGroup;
    if (_group == _trendingGroup) unawaited(_loadTrending(_kind));
    if (widget.library.loadError != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _message(widget.library.loadError!),
      );
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_trackFocus);
    HardwareKeyboard.instance.removeHandler(_guardHeader);
    _search.dispose();
    _homeRegion.dispose();
    _browserRegion.dispose();
    _headerTimer?.cancel();
    _headerRegion.dispose();
    _kindSwitchRegion.dispose();
    _firstRowFocus.dispose();
    _firstFavoriteFocus.dispose();
    _resumeFocus.dispose();
    _episodeScroll.dispose();
    _browserScroll.dispose();
    _seriesBackFocus.dispose();
    _browserReturnFocus.dispose();
    _episodeReturnFocus.dispose();
    _controlsTimer?.cancel();
    _previewTimer?.cancel();
    _refreshTimer?.cancel();
    _playerFocus.dispose();
    _playerCloseFocus.dispose();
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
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
    try {
      final refresh = widget.catalogueRefresher ?? refreshCatalogue;
      final result = await refresh(account);
      if (!mounted) return;
      await _persist(
        widget.library.replace(
          result.channels,
          result.sourceName,
          account: account,
        ),
      );
      _recommendationsCatalogueChanged();
      if (!automatic && mounted) {
        _message('Catalogue refreshed: ${result.channels.length} items.');
      }
    } on XtreamException catch (error) {
      if (!automatic) _message(error.message);
    } catch (_) {
      if (!automatic) {
        _message(
          'Unable to refresh the catalogue. Check your connection and try '
          'again.',
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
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
      _browserLastFocus = node;
    }
  }

  /// Watches Up on its way down the focus chain, so a held button cannot run
  /// the highlight out of the top of a list and on into the title bar.
  /// Reads the key before the focus manager gets it, so the bar is already
  /// shut off by the time the press is turned into a move. Nothing is
  /// consumed: every handler here reports the event as still unhandled.
  bool _guardHeader(KeyEvent event) {
    if (event is KeyUpEvent || event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return false;
    }
    final now = DateTime.now();
    final previous = _lastUpAt;
    _lastUpAt = now;
    // A held button arrives as repeats on most remotes and as a stream of
    // separate presses on the rest. Either way the viewer is running up the
    // list rather than aiming at the title bar.
    final held =
        event is KeyRepeatEvent ||
        (previous != null && now.difference(previous) < _headerHoldGap);
    // Shutting the bar off while the focus is already inside it would drop
    // the focus altogether.
    final inHeader =
        FocusManager.instance.primaryFocus?.ancestors.contains(_headerRegion) ??
        false;
    if (!held || inHeader) return false;
    _headerRegion.descendantsAreFocusable = false;
    _headerTimer?.cancel();
    _headerTimer = Timer(_headerSettle, () {
      _headerRegion.descendantsAreFocusable = true;
    });
    return false;
  }

  /// The first control inside [region] that a remote can reach. Walked here
  /// rather than read from traversalDescendants, which is empty for a node
  /// that cannot take the focus itself — which every region here is.
  static FocusNode? _firstFocusable(FocusNode region) => region.descendants
      .where((node) => node.canRequestFocus && !node.skipTraversal)
      .firstOrNull;

  /// Returns focus to where the user left a region, or to a sensible first
  /// control when that is gone.
  void _focusRegion(FocusNode region, FocusNode? last, {FocusNode? preferred}) {
    for (final node in [last, preferred]) {
      // A node left behind by a list that has since been rebuilt still holds
      // the context it was given and still answers to canRequestFocus, so it
      // has to be asked whether that context is still in the tree. Without
      // that it takes the request and quietly drops it, stranding the viewer
      // wherever they pressed from — which is what an empty list used to do.
      if (node != null &&
          (node.context?.mounted ?? false) &&
          node.canRequestFocus) {
        node.requestFocus();
        return;
      }
    }
    _firstFocusable(region)?.requestFocus();
  }

  void _setBrowserOpen(bool open) {
    setState(() {
      _browserOpen = open;
      if (open) {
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
    // The newly shown region has to build before it can take focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (open) {
        _focusBrowser();
      } else {
        _focusRegion(_homeRegion, _homeLastFocus);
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
    if (mounted && handheld != _handheld) setState(() => _handheld = handheld);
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusBrowser();
    });
  }

  /// Puts a lazy list back where it was. Restoring the offset before focus is
  /// what builds the row that is about to be focused.
  static void _jumpTo(ScrollController controller, double? offset) {
    if (offset == null || !controller.hasClients) return;
    controller.jumpTo(offset.clamp(0.0, controller.position.maxScrollExtent));
  }

  void _focusBrowser() {
    // With nothing in the list there is no first row to land on, so the
    // Live/Movies/TV switch takes the focus instead: a catalogue or a
    // recommendation list with nothing in it still has to be reachable, and
    // picking another one is the way out of it.
    final preferred = (_firstRowFocus.context?.mounted ?? false)
        ? _firstRowFocus
        : _firstFocusable(_kindSwitchRegion);
    _focusRegion(
      _browserRegion,
      _series != null && (_episodeReturnFocus.context?.mounted ?? false)
          ? _episodeReturnFocus
          : (_browserReturnFocus.context?.mounted ?? false)
          ? _browserReturnFocus
          : _browserLastFocus,
      preferred: preferred,
    );
  }

  void _endReorder() {
    _reordering = false;
    _moving = null;
  }

  /// Names the star's effect, which for an episode is on its whole series.
  static String _favoriteLabel(Channel target, {required bool favorite}) {
    final series = target.kind == MediaKind.series;
    if (favorite) {
      return series
          ? 'Remove series from favourites'
          : 'Remove from favourites';
    }
    return series ? 'Add series to favourites' : 'Add to favourites';
  }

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

    final options = <(String, IconData, VoidCallback)>[
      if (canReorder)
        (
          'Reorder favourites',
          Icons.swap_horiz_rounded,
          () => setState(() => _reordering = true),
        ),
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
      if (trackable && watched)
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
    _recommendations.invalidate();
    if (_recommendedView) {
      unawaited(_recommendations.load(_scope, force: true));
    }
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
    _recommendations.invalidate();
    if (_recommendedView) {
      unawaited(_recommendations.load(_scope, force: true));
    }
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
    _recommendations.invalidate();
    if (_recommendedView) {
      unawaited(_recommendations.load(_scope, force: true));
    }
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
    isEpisode: _episodeIndexOf(channel) >= 0,
    recommendation: _recommendedView
        ? _recommendations.subtitleFor(_scope, channel)
        : null,
  );

  Future<void> _showInfo(Channel channel) => showDialog<void>(
    context: context,
    builder: (_) => MediaInfoDialog(
      channel: channel,
      library: widget.library,
      loader: widget.infoLoader ?? _loadMediaInfo,
      isEpisode: _episodeIndexOf(channel) >= 0,
    ),
  );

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

  void _closeSeries() {
    _series = null;
    _episodes = null;
    _episodeError = null;
  }

  void _closeSeriesAndRestore() {
    final offset = _seriesReturnOffset;
    setState(() {
      _closeSeries();
      _markBrowserRestore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _jumpTo(_browserScroll, offset);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusBrowser();
      });
    });
  }

  /// Opens a channel, film or episode. A series is a folder, so it drills the
  /// browser into its episode list instead.
  void _open(Channel channel) {
    if (channel.kind == MediaKind.series) {
      unawaited(_openSeries(channel));
      return;
    }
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
      _endReorder();
    });
    _setImmersive(true);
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controlsVisible) return;
        // Before the bar has built there is no button to land on, and focus
        // has to go somewhere: the player itself answers the remote's keys,
        // retry included.
        if (_playerCloseFocus.context != null) {
          _playerCloseFocus.requestFocus();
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
      _selected = null;
      _selectedSeries = null;
      _resumeAt = null;
      _playerError = false;
      _watchedThresholdReached = false;
      _watchedBeforePlayback = false;
      // The view behind the player is rebuilt from scratch, so it has to be
      // told which row the viewer came out of.
      _markBrowserRestore();
    });
    _playerClosedAt = DateTime.now();
    _setImmersive(false);
    unawaited(SystemChannel.keepScreenOn(false));
    // Playback hands the display back to the system as it shuts down, which
    // undoes the rate chosen for the menus.
    unawaited(_applyAppRefreshRate());
    if (newlyWatched) {
      unawaited(_markWatched(channel, series: series));
    }
    // Hand focus back to whichever view is behind the player.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_browserOpen) {
        _focusRegion(_homeRegion, _homeLastFocus);
        return;
      }
      _jumpTo(_browserScroll, browserOffset);
      _jumpTo(_episodeScroll, episodeOffset);
      // The rows build during the scroll, so focus waits one more frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusBrowser();
      });
    });
  }

  /// Playback hides the system bars so the picture fills a phone or TV screen.
  void _setImmersive(bool immersive) => unawaited(
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    ),
  );

  Future<void> _openSeries(Channel series) async {
    _browserReturnUrl = series.url;
    _seriesReturnOffset = _browserScroll.hasClients ? _browserScroll.offset : 0;
    setState(() {
      _series = series;
      _episodes = null;
      _episodeError = null;
      _browserOpen = true;
      // A newly opened series opens on its resume episode, not on a row left
      // over from the series before it.
      _restoreEpisodeUrl = null;
      _episodeReturnUrl = null;
      _endReorder();
    });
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
      _revealResumeEpisode(series, widget.library.resumeIndex(episodes));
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

  /// Scrolls the episode list to the episode to watch next, then focuses it.
  ///
  /// The list is lazy, so the row has to be scrolled into range before it
  /// exists to take focus. A fixed row height makes that offset exact.
  void _revealResumeEpisode(Channel series, int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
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
        _group = null;
        _kind = MediaKind.live;
        _closeSeries();
        _endReorder();
        _search.clear();
      });
      await _persist(widget.library.replace(channels, name));
      _recommendationsCatalogueChanged();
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
        _group = null;
        _kind = MediaKind.live;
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
      _recommendationsCatalogueChanged();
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

  void _recommendationsCatalogueChanged() {
    _recommendations.invalidate();
    if (_recommendedView) {
      unawaited(_recommendations.load(_scope, force: true));
    }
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
        _group = null;
        _closeSeries();
        _endReorder();
        _search.clear();
      });
    }
  }

  void _handleBack() {
    final closed = _playerClosedAt;
    if (_selected == null &&
        closed != null &&
        DateTime.now().difference(closed) < _backGuard) {
      // Still the press that left the player, not one meant for the browser.
      return;
    }
    if (_moving != null) {
      setState(() => _moving = null);
    } else if (_reordering) {
      setState(_endReorder);
    } else if (_selected != null) {
      _closePlayer();
    } else if (_series != null) {
      _closeSeriesAndRestore();
    } else if (_browserOpen) {
      _setBrowserOpen(false);
    } else {
      unawaited(_confirmExit());
    }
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
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      // The group spans the app bar as well as the body, so the directional
      // buttons can reach the title bar controls from the content below.
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: _selected != null
            ? Scaffold(backgroundColor: Colors.black, body: _fullscreenPlayer())
            : Scaffold(
                resizeToAvoidBottomInset: _browserOpen,
                appBar: PreferredSize(
                  preferredSize: const Size.fromHeight(_titleBarHeight),
                  child: Focus(
                    focusNode: _headerRegion,
                    onKeyEvent: (_, event) {
                      if (event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.arrowDown &&
                          _browserOpen) {
                        _focusBrowser();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: AppBar(
                      backgroundColor: const Color(0xFF0C1017),
                      toolbarHeight: _titleBarHeight,
                      titleSpacing: 6,
                      // The app's own mark, which already reads as IPTV, so
                      // nothing is spelled out beside it.
                      title: Image.asset(
                        'assets/icon/iptv.png',
                        height: 30,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.sensors,
                          size: 20,
                          color: Color(0xFF8AE8BE),
                        ),
                      ),
                      actions: [
                        if (widget.library.channels.isNotEmpty)
                          IconButton(
                            key: const Key('browser-toggle'),
                            tooltip: _browserOpen
                                ? 'Hide all channels'
                                : 'Show all channels',
                            onPressed: () => _setBrowserOpen(!_browserOpen),
                            style: _titleBarButton,
                            iconSize: 22,
                            icon: Icon(
                              _browserOpen
                                  ? Icons.menu_open_rounded
                                  : Icons.subject_rounded,
                            ),
                          ),
                        // Only a provider login can be re-read; an imported
                        // M3U file has nothing to ask again.
                        if (widget.library.account != null)
                          IconButton(
                            key: const Key('refresh-catalogue'),
                            tooltip: _refreshing
                                ? 'Refreshing catalogue'
                                : 'Refresh catalogue',
                            onPressed: _refreshing
                                ? null
                                : () => unawaited(_refreshCatalogue()),
                            style: _titleBarButton,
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
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => SettingsScreen(
                              library: widget.library,
                              downloader: widget.updateDownloader,
                              installer: widget.updateInstaller,
                              checker: widget.releaseChecker,
                            ),
                          ),
                          style: _titleBarButton,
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
                        const SizedBox(width: 2),
                      ],
                    ),
                  ),
                ),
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
                            final browser = Focus(
                              focusNode: _browserRegion,
                              child: _channelBrowser(sideBySide: sideBySide),
                            );
                            if (widget.library.channels.isEmpty) {
                              return Focus(
                                focusNode: _homeRegion,
                                child: _emptyLibrary(),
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
                                      child: browser,
                                    ),
                                    const VerticalDivider(width: 1),
                                  ],
                                  Expanded(
                                    child: Focus(
                                      focusNode: _homeRegion,
                                      child:
                                          _browserOpen &&
                                              _preview != null &&
                                              _preview!.kind != MediaKind.live
                                          ? _infoPanel(_preview!)
                                          : _favoritesHome(columns: columns),
                                    ),
                                  ),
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
                                return browser;
                              }
                              final panel = _infoPanel(preview);
                              return constraints.maxWidth >=
                                      constraints.maxHeight
                                  ? Row(
                                      children: [
                                        Expanded(child: browser),
                                        const VerticalDivider(width: 1),
                                        Expanded(child: panel),
                                      ],
                                    )
                                  : Column(
                                      children: [
                                        Expanded(child: browser),
                                        const Divider(height: 1),
                                        Expanded(child: panel),
                                      ],
                                    );
                            }
                            return Focus(
                              focusNode: _homeRegion,
                              child: _favoritesHome(columns: columns),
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
  );

  /// The favourites the grid is showing: the filter the viewer picked, less
  /// any series they have finished while those are set to be hidden.
  ///
  /// Reorder mode sees the whole list. Order belongs to the list as a whole,
  /// and moving a tile through a partial view of it would land it somewhere
  /// the viewer could not see.
  List<Channel> get _visibleFavorites {
    final favorites = widget.library.favoriteChannels;
    if (_reordering) return favorites;
    return [
      for (final channel in favorites)
        if ((_favoritesFilter == null || channel.kind == _favoritesFilter) &&
            !(widget.library.hideWatchedSeries &&
                channel.kind == MediaKind.series &&
                widget.library.isSeriesWatched(channel.url)))
          channel,
    ];
  }

  /// The default view: every favourite as a tile, in the order the user chose.
  ///
  /// [columns] is worked out from the whole window rather than from the pane
  /// the grid ends up in, so opening the browser beside it shrinks the tiles
  /// instead of reflowing the grid the viewer was reading.
  Widget _favoritesHome({required int columns}) {
    final favorites = _visibleFavorites;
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

  Widget _favoritesHeader() {
    final moving = _moving;
    final favorites = widget.library.favoriteChannels;
    final kinds = favorites.map((channel) => channel.kind).toSet();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'FAVOURITES',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    letterSpacing: 2,
                    color: Colors.white54,
                  ),
                ),
              ),
              if (_reordering)
                // The only way out of reorder mode besides Back.
                TextButton.icon(
                  key: const Key('reorder-done'),
                  onPressed: () => setState(_endReorder),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Done'),
                )
              // Worth offering only once there is more than one kind of thing
              // starred, since otherwise every filter shows the same grid.
              else if (kinds.length > 1)
                SegmentedButton<MediaKind?>(
                  key: const Key('favourites-filter'),
                  showSelectedIcon: false,
                  style: _filterButton,
                  segments: [
                    const ButtonSegment(value: null, label: Text('All')),
                    if (kinds.contains(MediaKind.live))
                      const ButtonSegment(
                        value: MediaKind.live,
                        label: Text('Live'),
                      ),
                    if (kinds.contains(MediaKind.series))
                      const ButtonSegment(
                        value: MediaKind.series,
                        label: Text(kindLabelTv),
                      ),
                  ],
                  selected: {_favoritesFilter},
                  onSelectionChanged: (selection) =>
                      setState(() => _favoritesFilter = selection.first),
                ),
            ],
          ),
          if (_reordering)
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

  /// The favourites filter sits in a heading rather than a form, so it drops
  /// the app's usual full-height buttons to keep the heading shallow.
  static final _filterButton = SegmentedButton.styleFrom(
    minimumSize: const Size(0, 34),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    visualDensity: VisualDensity.compact,
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  );

  Widget _noFavorites() => Center(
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
            autofocus: true,
            onPressed: () => _setBrowserOpen(true),
            icon: const Icon(Icons.subject_rounded),
            label: const Text('Show All Media'),
          ),
        ],
      ),
    ),
  );

  /// Replaces the old All/Favourites chips: favourites are the home screen
  /// now, so this switch picks which catalogue the browser lists.
  Widget _kindSwitch() => SizedBox(
    width: double.infinity,
    child: SegmentedButton<MediaKind>(
      key: const Key('kind-switch'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: MediaKind.live, label: Text('Live')),
        ButtonSegment(value: MediaKind.movie, label: Text('Movies')),
        ButtonSegment(value: MediaKind.series, label: Text(kindLabelTv)),
      ],
      selected: {_kind},
      onSelectionChanged: (selection) {
        setState(() {
          _kind = selection.first;
          _group = _defaultGroup;
          _closeSeries();
        });
        if (_group == _trendingGroup) unawaited(_selectGroup(_trendingGroup));
      },
    ),
  );

  bool get _trendingAvailable =>
      widget.trendingLoader != null ||
      widget.tmdbCredentials.configured ||
      TmdbApi.configured;

  /// The category a catalogue opens in. Live channels have no TMDB equivalent,
  /// so they still open on everything they have.
  String? get _defaultGroup =>
      _trendingAvailable && _kind != MediaKind.live ? _trendingGroup : null;

  bool get _trendingView => _group == _trendingGroup;

  /// Whether the open category is TMDB's recommendations, whole or narrowed
  /// to documentaries.
  bool get _recommendedView =>
      _group == _recommendedGroup || _group == _recommendedDocumentariesGroup;

  bool get _documentariesOnly => _group == _recommendedDocumentariesGroup;

  bool get _inProgressView => _group == _inProgressGroup;

  /// The list the open category asks TMDB for. Documentaries and films are
  /// recommended from what was watched of each, so they are two lists rather
  /// than one list filtered two ways.
  RecommendationScope get _scope =>
      (kind: _kind, documentaries: _documentariesOnly);

  Future<void> _selectGroup(String? group) async {
    setState(() => _group = group);
    if (group == _trendingGroup && !_trending.containsKey(_kind)) {
      await _loadTrending(_kind);
    } else if (group == _recommendedGroup ||
        group == _recommendedDocumentariesGroup) {
      await _recommendations.load(_scope);
    }
  }

  Future<void> _loadTrending(MediaKind kind) async {
    if (_loadingTrending.contains(kind)) return;
    setState(() {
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
      if (mounted) setState(() => _loadingTrending.remove(kind));
    }
  }

  /// [channel] with TMDB's score where the provider supplied none of its own.
  /// The provider's own score always wins: it is the one the viewer's
  /// catalogue is built on. Recommendations come back scored as trending
  /// titles do, so a row in either list carries its stars.
  Channel _scored(Channel channel) {
    if (channel.rating != null) return channel;
    final rating =
        (_recommendedView
            ? _recommendations.ratingFor(_scope, channel)
            : null) ??
        _trendingRatings[channel.kind]?[normalizeMediaTitle(channel.name)];
    return rating == null ? channel : channel.withRating(rating);
  }

  List<Channel> _trendingChannels(List<Channel> channels) {
    final items = _trending[_kind];
    if (items == null) return const [];
    final rank = <String, int>{};
    for (final (index, item) in items.indexed) {
      for (final title in item.titles) {
        rank.putIfAbsent(title, () => index);
      }
    }
    // A catalogue often carries the same title several times over, one per
    // release. They all match the one trending entry, so only the newest —
    // the highest year in brackets — is kept. A copy naming no year loses to
    // one that does, and two of those keep the provider's own order.
    final best = <String, (int rank, int position, Channel channel)>{};
    for (final (position, channel) in channels.indexed) {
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
    return [for (final match in matches) match.$3];
  }

  String get _emptyKindMessage => switch (_kind) {
    MediaKind.live => 'No live channels in this library.',
    MediaKind.movie =>
      'No movies in this library. Sign in with Xtream Codes to import a '
          'movie catalogue.',
    MediaKind.series =>
      'No TV series in this library. Sign in with Xtream Codes to import a '
          'series catalogue.',
  };

  String get _inProgressEmptyMessage => _kind == MediaKind.movie
      ? 'No films part-way through. Start one and it will wait for you here.'
      : 'No episodes part-way through. Only series you have opened are '
            'watched for, since those are the ones the app knows the '
            'episodes of.';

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

  /// The episodes of one series, drilled into from the Series catalogue.
  Widget _seriesBrowser(Channel series, {required bool sideBySide}) {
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
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          letterSpacing: 2,
                          color: Colors.white54,
                        ),
                      ),
                    ),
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
                favorite: widget.library.isFavorite(series.url),
                favoriteTooltip: _favoriteLabel(
                  series,
                  favorite: widget.library.isFavorite(series.url),
                ),
                focusNode: _restoreEpisodeUrl == episode.url
                    ? _episodeReturnFocus
                    : resume
                    ? _resumeFocus
                    : null,
                onArrowUp: index == 0
                    ? () => _seriesBackFocus.requestFocus()
                    : null,
                onArrowRight: sideBySide ? _leaveBrowserForHome : null,
                onHighlighted: (highlighted) {
                  if (!highlighted) return;
                  _episodeReturnUrl = episode.url;
                  if (sideBySide) _previewChannel(episode);
                },
                onHover: (hovering) {
                  if (hovering) _previewChannel(episode);
                },
                watched: widget.library.isWatched(episode.url),
                progress: progress?.fraction ?? 0,
                badge: resume
                    ? (progress?.resumable ?? false ? 'Resume' : 'Next up')
                    : null,
                onToggleFavorite: () =>
                    _persist(widget.library.toggleFavorite(series)),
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
    final library = widget.library;
    final groups =
        library
            .channelsOfKind(_kind)
            .map((channel) => channel.group)
            .toSet()
            .toList()
          ..sort();
    final query = _search.text.toLowerCase().trim();
    final kindChannels = library.channelsOfKind(_kind);
    final filteredChannels = _trendingView
        ? _trendingChannels(kindChannels)
        : _recommendedView
        ? _recommendations.forScope(_scope, sort: _recommendationSort)
        : _inProgressView
        ? library.inProgress(_kind)
        : kindChannels;
    final visible = filteredChannels
        .where(
          (channel) =>
              (_group == null ||
                  _trendingView ||
                  _recommendedView ||
                  _inProgressView ||
                  channel.group == _group) &&
              (!_documentariesOnly || channel.isDocumentary) &&
              (channel.name.toLowerCase().contains(query) ||
                  channel.group.toLowerCase().contains(query)),
        )
        .toList();
    return CustomScrollView(
      controller: _browserScroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Focus(
                  focusNode: _kindSwitchRegion,
                  child: _kindSwitch(),
                ),
                const SizedBox(height: 10),
                // The category comes first: the search below it looks inside
                // whatever the category has narrowed the list to. The dropdown
                // carries no floating label, which the focus ring drawn around
                // the field would sit straight over.
                if (groups.isNotEmpty || _kind != MediaKind.live)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: FocusRing(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(_group),
                        initialValue:
                            groups.contains(_group) ||
                                _trendingView ||
                                _recommendedView ||
                                _inProgressView
                            ? _group
                            : null,
                        isExpanded: true,
                        decoration: const InputDecoration(isDense: true),
                        items: [
                          const DropdownMenuItem<String>(
                            value: null,
                            child: Text('All categories'),
                          ),
                          if (_trendingAvailable && _kind != MediaKind.live)
                            DropdownMenuItem<String>(
                              value: _trendingGroup,
                              child: Text(
                                _kind == MediaKind.movie
                                    ? 'Trending Movies'
                                    : 'Trending this week',
                              ),
                            ),
                          if (_kind != MediaKind.live)
                            const DropdownMenuItem<String>(
                              value: _inProgressGroup,
                              child: Text('In Progress'),
                            ),
                          if (_kind != MediaKind.live)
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
              final series = _inProgressView
                  ? library.seriesForEpisode(channel.url)
                  : null;
              final favoriteTarget = series ?? channel;
              return ChannelTile(
                channel: channel,
                subtitle: _recommendedView
                    ? _recommendations.subtitleFor(_scope, channel)
                    // An episode on its own says little: the series it came
                    // out of is what tells one "Episode 3" from another.
                    : series?.name,
                priority: score == null
                    ? null
                    : RecommendationPriority(
                        rank: score.rank,
                        matches: score.matches,
                        label:
                            _recommendations.subtitleFor(_scope, channel) ?? '',
                      ),
                selected: active,
                favorite: library.isFavorite(favoriteTarget.url),
                autofocus: index == 0 && _restoreBrowserUrl == null,
                favoriteTooltip: favoriteTarget.kind == MediaKind.series
                    ? _favoriteLabel(
                        favoriteTarget,
                        favorite: library.isFavorite(favoriteTarget.url),
                      )
                    : null,
                watched: library.isWatched(channel.url),
                progress: library.progressFor(channel.url)?.fraction ?? 0,
                onToggleFavorite: () =>
                    _persist(library.toggleFavorite(favoriteTarget)),
                onMenu: () => _showItemMenu(
                  channel,
                  favoriteTarget: series,
                  canDismissRecommendation: _recommendedView,
                ),
                onArrowRight: sideBySide ? _leaveBrowserForHome : null,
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
                onPlay: () => _activateRow(channel),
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
      (_scrubCameFrom ?? _playerCloseFocus).requestFocus();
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
  Widget _fullscreenPlayer() {
    final channel = _selected!;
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
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        // Back always leaves the player, even with the controls hidden. A
        // press that appears to do nothing invites a second one, which used
        // to fall through to the screen behind and close the browser.
        if (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.browserBack) {
          _closePlayer();
          return KeyEventResult.handled;
        }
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
          child: _playerLayers(channel, favoriteTarget, favorite),
        ),
      ),
    );
  }

  Widget _playerLayers(Channel channel, Channel favoriteTarget, bool favorite) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Builder(
          builder: (context) {
            // Progress is best-effort: a failed write must not interrupt
            // playback with a message.
            void report(Duration position, Duration duration) {
              _resumeAt = position;
              if (duration > Duration.zero &&
                  position.inMilliseconds / duration.inMilliseconds >=
                      watchedFraction) {
                _watchedThresholdReached = true;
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
              retryToken: _retryToken,
              onErrorChanged: _onPlayerError,
              controller: _playbackController,
              matchDisplay: (playerFrameRate) =>
                  _matchDisplay(channel, playerFrameRate),
            );
            final build = widget.playbackBuilder;
            return build != null
                ? build(request)
                : Playback(
                    channel: channel,
                    startAt: request.startAt,
                    onProgress: request.onProgress,
                    retryToken: request.retryToken,
                    onErrorChanged: request.onErrorChanged,
                    controller: request.controller,
                    matchDisplay: request.matchDisplay,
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
                          animation: _playbackController,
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
                                      tooltip:
                                          _playbackController.subtitlesEnabled
                                          ? 'Turn subtitles off'
                                          : 'Turn subtitles on',
                                      onPressed:
                                          _playbackController.hasSubtitles
                                          ? () => unawaited(
                                              _playbackController
                                                  .toggleSubtitles(),
                                            )
                                          : null,
                                      icon: Icon(
                                        _playbackController.subtitlesEnabled
                                            ? Icons.subtitles_rounded
                                            : Icons.subtitles_off_rounded,
                                      ),
                                    ),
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
