import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'channel.dart';
import 'card_font_size.dart';
import 'catalogue_store.dart';
import 'subtitle_preferences.dart';
import 'upcoming.dart';
import 'xtream_api.dart';

/// How much of an item must be seen before it counts as watched, and so before
/// a series moves on to the next episode.
const watchedFraction = 0.9;

/// How long an item must be watched before it counts as started, and so
/// before the In Progress category offers to carry on with it. Less than this
/// is a title card and a change of mind.
const startedPosition = Duration(minutes: 1);

/// How far through an item the viewer got.
class WatchProgress {
  const WatchProgress({
    required this.position,
    required this.duration,
    this.at,
  });

  final Duration position;
  final Duration duration;

  /// When this was recorded. Null for progress saved before it was stamped.
  final DateTime? at;

  double get fraction => duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  bool get watched => fraction >= watchedFraction;

  /// Watched for more than [startedPosition] and not yet finished: what the
  /// In Progress queue carries on with.
  bool get started => position > startedPosition && !watched;

  /// True once enough has been seen to be worth offering to resume, but not so
  /// much that the item counts as finished.
  bool get resumable => fraction > 0.02 && !watched;

  Map<String, dynamic> toJson() => {
    'position': position.inMilliseconds,
    'duration': duration.inMilliseconds,
    if (at != null) 'at': at!.millisecondsSinceEpoch,
  };

  static WatchProgress? fromJson(Object? value) {
    if (value is! Map) return null;
    final position = (value['position'] as num?)?.toInt();
    final duration = (value['duration'] as num?)?.toInt();
    if (position == null || duration == null || duration <= 0) return null;
    final at = (value['at'] as num?)?.toInt();
    return WatchProgress(
      position: Duration(milliseconds: position.clamp(0, duration)),
      duration: Duration(milliseconds: duration),
      at: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}

/// Told of each change to what is synced between a viewer's devices, as it
/// is made here. Changes that arrive from another device come in through
/// [Library.applySyncedProgress] and [Library.applySyncedFavorites] instead,
/// and are not told back.
abstract interface class SyncedChanges {
  /// [progress] is null where it was cleared.
  void progressChanged(String url, WatchProgress? progress, DateTime at);

  /// [position] orders the favourites; null where [url] was unstarred.
  void favoriteChanged(String url, double? position, DateTime at);

  /// A series' episodes, newly listed or with new ones in them.
  void episodesChanged(String seriesUrl, List<Channel> episodes, DateTime at);

  /// A live channel put on, or taken off the list when it was cleared.
  void recentLiveChanged(String url, DateTime at, {required bool cleared});

  void upcomingChanged(UpcomingItem item, DateTime at, {required bool removed});

  /// A title dropped from the recommendations for good.
  void dismissedChanged(String url, DateTime at);

  void subtitlesChanged(
    String mediaKey,
    SubtitlePreferences value,
    DateTime at,
  );

  /// One of [Library.syncedSettings], by name.
  void settingChanged(String name, Object value, DateTime at);
}

class Library extends ChangeNotifier {
  Library(SharedPreferences preferences) : this._(preferences);

  /// Restore the large catalogue away from the UI isolate. Small settings
  /// remain synchronous, and the existing on-disk format stays compatible.
  static Future<Library> load(
    SharedPreferences preferences, {
    CatalogueStore? catalogueStore,
  }) async {
    // Prefer the dedicated file after migration. Keep the legacy value until
    // a refresh has successfully written its replacement to disk.
    if (catalogueStore != null) {
      try {
        final saved = await catalogueStore.read();
        if (saved != null) {
          final restored = await compute(_decodeCatalogue, saved);
          final library = Library._(
            preferences,
            restoredCatalogue: restored,
            catalogueStore: catalogueStore,
          );
          if (library.loadError == null ||
              preferences.getString('library.v1') == null) {
            return library;
          }
        }
      } catch (_) {
        // An older preferences copy may still be available during migration.
        if (preferences.getString('library.v1') == null) {
          return Library._(
            preferences,
            restoredCatalogue: const {},
            catalogueStore: catalogueStore,
          );
        }
      }
    }
    final saved = preferences.getString('library.v1');
    if (saved == null) {
      return Library._(preferences, catalogueStore: catalogueStore);
    }
    try {
      final restored = await compute(_decodeCatalogue, saved);
      return Library._(
        preferences,
        restoredCatalogue: restored,
        catalogueStore: catalogueStore,
      );
    } catch (_) {
      // An invalid payload follows the same recovery path as a sync restore.
      return Library._(
        preferences,
        restoredCatalogue: const {},
        catalogueStore: catalogueStore,
      );
    }
  }

  Library._(
    this.preferences, {
    Map<String, dynamic>? restoredCatalogue,
    CatalogueStore? catalogueStore,
  }) : _catalogueStore = catalogueStore {
    List<String>? catalogueFavorites;
    try {
      for (final kind in MediaKind.values) {
        final savedCategory = preferences.getStringList(
          'settings.category.${kind.name}',
        );
        if (savedCategory != null) {
          _lastCategories[kind] = savedCategory.firstOrNull;
        }
      }
      final savedFontSize = preferences.getString(_cardFontSizeKey);
      cardFontSize =
          CardFontSize.values
              .where((size) => size.name == savedFontSize)
              .firstOrNull ??
          CardFontSize.medium;
      final rate = preferences.getDouble(_appRefreshRateKey);
      // A rate of zero, or one the display no longer offers, simply means the
      // system's own choice — which is what leaving it alone does.
      if (rate != null && rate > 1) appRefreshRate = rate;
      final saved = preferences.getString('library.v1');
      if (saved != null || restoredCatalogue != null) {
        final json = restoredCatalogue ?? _decodeCatalogue(saved!);
        channels = json['channels'] as List<Channel>;
        // Favourites are stored in display order. Older releases wrote an
        // unordered set to the same field, so any order is acceptable input.
        catalogueFavorites = (json['favorites'] as List).cast<String>();
        sourceName = json['sourceName'] as String? ?? 'My playlist';
        final refreshed = (json['lastRefresh'] as num?)?.toInt();
        // A library stored before refreshing existed has no stamp, and so is
        // treated as overdue — which fills in the facts it was saved without.
        if (refreshed != null) {
          lastRefresh = DateTime.fromMillisecondsSinceEpoch(refreshed);
        }
      }
      final savedAccount = preferences.getString('xtream.account');
      if (savedAccount != null) {
        account = XtreamAccount.fromJson(
          jsonDecode(savedAccount) as Map<String, dynamic>,
        );
      }
      final savedRates = preferences.getString(_displayRatesKey);
      if (savedRates != null) {
        final json = jsonDecode(savedRates) as Map<String, dynamic>;
        for (final entry in json.entries) {
          final rate = (entry.value as num?)?.toDouble();
          if (rate != null && rate > 1) _displayRates[entry.key] = rate;
        }
      }
      final savedRecommendationCache = preferences.getString(
        _recommendationCacheKey,
      );
      if (savedRecommendationCache != null) {
        final json =
            jsonDecode(savedRecommendationCache) as Map<String, dynamic>;
        for (final entry in json.entries) {
          final value = entry.value;
          if (value is Map) {
            _recommendationCache[entry.key] = Map<String, dynamic>.from(value);
          }
        }
      }
      final savedTitleDetails = preferences.getString(_titleDetailsKey);
      if (savedTitleDetails != null) {
        final json = jsonDecode(savedTitleDetails) as Map<String, dynamic>;
        for (final entry in json.entries) {
          final value = entry.value;
          if (value is Map) {
            _titleDetails[entry.key] = Map<String, dynamic>.from(value);
          }
        }
      }
      _legacyAdopted = preferences.getBool(_legacyAdoptedKey) ?? false;
      final user = account?.username;
      // What was recorded before there were users is read from the shared
      // keys and then handed to this login; see [_adoptLegacyData].
      if (user != null && _legacyAdopted) _userPrefix = _prefixFor(user);
      _loadUserState(fallbackFavorites: catalogueFavorites);
      if (user != null && !_legacyAdopted) {
        _pendingAdoption = _adoptLegacyData(user).catchError((Object _) {});
      }
    } catch (_) {
      loadError =
          'The saved playlist could not be restored. Please import it again.';
    }
  }

  /// Reads everything kept per user from the current user's keys, replacing
  /// whatever the previous user left in memory.
  ///
  /// [fallbackFavorites] are the favourites that a library saved before they
  /// had a key of their own carries inside the catalogue payload.
  void _loadUserState({List<String>? fallbackFavorites}) {
    String? read(String key) => preferences.getString(_userKey(key));
    browserOnStart = preferences.getBool(_userKey(_browserOnStartKey)) ?? true;
    showEpisodePlots =
        preferences.getBool(_userKey(_showEpisodePlotsKey)) ?? false;
    hideWatchedSeries =
        preferences.getBool(_userKey(_hideWatchedSeriesKey)) ?? false;
    recommendationSort = read(_recommendationSortKey) == 'mostRecommended'
        ? 'mostRecommended'
        : 'newest';
    _favoritePositions.clear();
    final savedPositions = read(_favoritePositionsKey);
    if (savedPositions != null) {
      final json = jsonDecode(savedPositions) as Map<String, dynamic>;
      for (final entry in json.entries) {
        final position = (entry.value as num?)?.toDouble();
        if (position != null) _favoritePositions[entry.key] = position;
      }
    }
    final savedFavorites = read(_favoritesKey);
    _setFavorites(
      savedFavorites == null
          ? fallbackFavorites ?? const []
          : (jsonDecode(savedFavorites) as List).cast<String>(),
    );
    _recentLiveAt.clear();
    final savedRecentLiveAt = read(_recentLiveAtKey);
    if (savedRecentLiveAt != null) {
      final json = jsonDecode(savedRecentLiveAt) as Map<String, dynamic>;
      for (final entry in json.entries) {
        final at = (entry.value as num?)?.toInt();
        if (at != null) _recentLiveAt[entry.key] = at;
      }
    }
    final savedRecentLive = read(_recentLiveKey);
    _setRecentLive(
      savedRecentLive == null
          ? const []
          : (jsonDecode(savedRecentLive) as List).cast<String>(),
    );
    // Channels viewed before times were kept count as older than any that
    // were, and keep their order among themselves, so merging another
    // device's list cannot shuffle them.
    for (final (index, url) in _recentLive.indexed) {
      _recentLiveAt.putIfAbsent(url, () => _recentLive.length - index);
    }
    _subtitlePreferences.clear();
    final savedSubtitles = read(_subtitlePreferencesKey);
    if (savedSubtitles != null) {
      final json = jsonDecode(savedSubtitles) as Map<String, dynamic>;
      for (final entry in json.entries) {
        final setting = SubtitlePreferences.fromJson(entry.value);
        if (setting != null) _subtitlePreferences[entry.key] = setting;
      }
    }
    _progress.clear();
    final savedProgress = read(_progressKey);
    if (savedProgress != null) {
      final json = jsonDecode(savedProgress) as Map<String, dynamic>;
      for (final entry in json.entries) {
        final progress = WatchProgress.fromJson(entry.value);
        if (progress != null) _progress[entry.key] = progress;
      }
    }
    _seriesEpisodes.clear();
    final savedSeries = read(_seriesKey);
    if (savedSeries != null) {
      final json = jsonDecode(savedSeries) as Map<String, dynamic>;
      for (final entry in json.entries) {
        final episodes = entry.value;
        if (episodes is List) {
          _seriesEpisodes[entry.key] = episodes.cast<String>();
        }
      }
    }
    _notInterested.clear();
    final savedNotInterested = read(_notInterestedKey);
    if (savedNotInterested != null) {
      _notInterested.addAll(
        (jsonDecode(savedNotInterested) as List).cast<String>(),
      );
    }
    _upcoming.clear();
    final savedUpcoming = read(_upcomingKey);
    if (savedUpcoming != null) {
      final values = jsonDecode(savedUpcoming);
      if (values is List) {
        _upcoming.addAll(values.map(UpcomingItem.fromJson).nonNulls);
      }
    }
    _episodeChannels.clear();
    final savedEpisodeChannels = read(_episodeChannelsKey);
    if (savedEpisodeChannels != null) {
      final json = jsonDecode(savedEpisodeChannels) as Map<String, dynamic>;
      for (final entry in json.entries) {
        final episodes = entry.value;
        if (episodes is List) {
          _episodeChannels[entry.key] = [
            for (final value in episodes)
              if (value is Map)
                Channel.fromJson(Map<String, dynamic>.from(value)),
          ];
        }
      }
    }
    _visibleKindChannels.clear();
  }

  /// Makes [username] the current user, or nobody for an M3U or direct-stream
  /// library, and loads what is kept for them.
  Future<void> _useUser(String? username) {
    // What the last user was watching is theirs: written under their keys
    // before the keys move on.
    unawaited(flushProgress().catchError((Object _) {}));
    _playbackSavedAt = null;
    if (username != null && !_legacyAdopted) {
      final adoption = _adoptLegacyData(username);
      _pendingAdoption = adoption.catchError((Object _) {});
      return adoption;
    }
    _userPrefix = username == null ? '' : _prefixFor(username);
    try {
      _loadUserState();
    } catch (error) {
      return Future.error(error);
    }
    return Future.value();
  }

  /// Hands what was recorded before there were users to [username], the first
  /// Xtream login this device sees. It is all in memory already, so it is
  /// written again under that user's keys, and only once those writes have
  /// landed is it dropped from the shared ones.
  ///
  /// Writing from memory, rather than copying stored values across, keeps any
  /// save still on its way to a shared key: each save queues behind the one
  /// before it, so a shared key is only removed after it has landed.
  Future<void> _adoptLegacyData(String username) async {
    _legacyAdopted = true;
    // Read from the shared keys before the prefix moves off them.
    final chosen = [
      for (final MapEntry(key: name, value: key) in _settingKeys.entries)
        if (preferences.containsKey(key)) name,
    ];
    _userPrefix = _prefixFor(username);
    await Future.wait([
      _saveFavorites(notify: false),
      _saveRecentLive(),
      _saveSubtitlePreferences(),
      _saveProgress(),
      _saveSeriesEpisodes(),
      _saveEpisodeChannels(),
      _saveNotInterested(),
      _saveUpcoming(),
      _saveUserSettings(chosen),
    ]);
    // Marked before the shared keys go, so that being cut off between the
    // two leaves stray copies behind rather than an empty user to adopt them.
    if (!await preferences.setBool(_legacyAdoptedKey, true)) {
      throw StateError('Could not finish moving your history.');
    }
    for (final key in _userKeys) {
      await preferences.remove(key);
    }
  }

  /// Settles once the history recorded before there were users has been
  /// written under the first user's keys.
  @visibleForTesting
  Future<void> get legacyAdoption => _pendingAdoption;

  /// Favourites are written under their own key as well as inside the library
  /// payload. Reordering them must not re-encode and rewrite a catalogue of
  /// tens of thousands of channels on every nudge of an arrow key.
  static const _favoritesKey = 'favorites.v1';
  static const _cardFontSizeKey = 'settings.cardFontSize';
  CardFontSize cardFontSize = CardFontSize.medium;

  static const _browserOnStartKey = 'settings.browserOnStart';
  static const _showEpisodePlotsKey = 'settings.showEpisodePlots';
  static const _hideWatchedSeriesKey = 'settings.hideWatchedSeries';
  static const _appRefreshRateKey = 'settings.appRefreshRate';
  static const _recommendationSortKey = 'settings.recommendationSort';
  static const _episodeChannelsKey = 'series.channels.v1';
  static const _notInterestedKey = 'recommendations.dismissed.v1';
  static const _recommendationCacheKey = 'recommendations.cache.v1';
  static const _titleDetailsKey = 'tmdb.details.v1';
  static const _upcomingKey = 'upcoming.v1';

  /// Recently viewed live channels, under their own key: the list is written
  /// every time one is opened, and must not rewrite the channel list with it.
  static const _recentLiveKey = 'recent.live.v1';

  /// Refresh rates chosen by hand, under their own key so that saving one
  /// does not rewrite the channel list.
  static const _displayRatesKey = 'display.v1';

  /// Subtitle choices and presentation, keyed by a series URL (or by the
  /// media URL for something that is not an episode).
  static const _subtitlePreferencesKey = 'subtitles.v1';
  static const _progressKey = 'progress.v1';
  static const _seriesKey = 'series.v1';

  /// Where each favourite sits, as a number rather than an index: moving one
  /// gives it a number between its new neighbours' and changes nothing else,
  /// so two devices reordering different channels both keep their moves.
  static const _favoritePositionsKey = 'favorites.positions.v1';

  /// When each recently viewed channel was put on, so two devices' lists can
  /// be merged into one in the order they were watched in.
  static const _recentLiveAtKey = 'recent.live.at.v1';

  /// What is kept per user rather than per device: what they watched, starred
  /// and chose. The catalogue, the artwork, the TMDB caches, refresh rates and
  /// card sizes belong to the device and its screen, and stay shared.
  static const _userKeys = [
    _favoritesKey,
    _favoritePositionsKey,
    _recentLiveKey,
    _recentLiveAtKey,
    _subtitlePreferencesKey,
    _progressKey,
    _seriesKey,
    _episodeChannelsKey,
    _notInterestedKey,
    _upcomingKey,
    _browserOnStartKey,
    _showEpisodePlotsKey,
    _hideWatchedSeriesKey,
    _recommendationSortKey,
  ];

  /// Set once what was recorded before there were users has been handed to
  /// the first Xtream login, so that no later login inherits it too.
  static const _legacyAdoptedKey = 'users.legacyAdopted.v1';
  bool _legacyAdopted = false;
  Future<void> _pendingAdoption = Future.value();

  /// Each Xtream username keeps its own copy of [_userKeys], so two logins on
  /// one television each see their own history. M3U and direct-stream
  /// libraries have no user, and use the keys unprefixed.
  String _userPrefix = '';
  static String _prefixFor(String username) => 'u.$username.';
  String _userKey(String key) => '$_userPrefix$key';

  /// [key] as kept for [username], for state that belongs to a user but not
  /// to the library, such as what has been synced of theirs.
  static String userKey(String username, String key) =>
      '${_prefixFor(username)}$key';

  /// Told of each change worth carrying to the viewer's other devices.
  SyncedChanges? syncedChanges;

  final SharedPreferences preferences;
  final CatalogueStore? _catalogueStore;
  int _revision = 0;
  int get revision => _revision;
  List<Channel> _channels = const [];
  List<Channel> get channels => _channels;
  set channels(List<Channel> value) {
    _revision++;
    _channels = List.unmodifiable(value);
    _kindChannels.clear();
    _kindByUrl.clear();
    _groups.clear();
    _byUrl = null;
    _favoriteChannels = null;
    _recentLiveChannels = null;
    _visibleKindChannels.clear();
  }

  final Map<MediaKind, List<Channel>> _kindChannels = {};
  final Map<MediaKind, Map<String, Channel>> _kindByUrl = {};
  final Map<MediaKind, List<Channel>> _visibleKindChannels = {};
  final Map<MediaKind, (List<Channel>, List<String>)> _groups = {};
  Map<String, Channel>? _byUrl;

  /// Shared by recommendations and watch-history lookups instead of building
  /// a catalogue-sized map for every row and every focus change.
  Channel? channelForUrl(String url) =>
      (_byUrl ??= {for (final channel in channels) channel.url: channel})[url];

  /// Catch Up is the live channels the provider keeps an archive of, filed
  /// under their own live categories; its programmes are fetched as a
  /// channel is opened and are never part of the library.
  List<Channel> _allOfKind(MediaKind kind) => _kindChannels.putIfAbsent(
    kind,
    () => List.unmodifiable(
      kind == MediaKind.catchup
          ? channels.where(
              (channel) =>
                  channel.kind == MediaKind.live && channel.catchupDays != null,
            )
          : channels.where((channel) => channel.kind == kind),
    ),
  );

  List<String> groupsOfKind(MediaKind kind) {
    final items = channelsOfKind(kind);
    final cached = _groups[kind];
    if (cached != null && identical(cached.$1, items)) return cached.$2;
    final groups = items.map((channel) => channel.group).toSet().toList()
      ..sort();
    _groups[kind] = (items, List.unmodifiable(groups));
    return _groups[kind]!.$2;
  }

  @override
  void notifyListeners() {
    _revision++;
    _visibleKindChannels.clear();
    super.notifyListeners();
  }

  /// The Xtream login the current library came from, kept so a series can be
  /// expanded into episodes later. Null for M3U and direct-stream libraries.
  XtreamAccount? account;

  /// Favourite channel URLs, in the order the home screen shows them.
  List<String> favorites = [];
  Set<String> _favoriteUrls = {};

  /// [favoriteChannels] resolved against the current playlist. Rebuilding it
  /// walks every channel, and the home screen asks for it several times per
  /// frame, so it is kept until something changes it.
  List<Channel>? _favoriteChannels;
  Future<void> _pendingFavorites = Future.value();

  String sourceName = 'My library';

  /// Whether the channel browser opens with the app. On by default: choosing
  /// something to watch is what most sessions start with.
  bool browserOnStart = true;

  /// Whether an episode's own description is shown. Off by default: it usually
  /// gives away what happens in the episode about to be watched.
  bool showEpisodePlots = false;

  /// Whether a series every episode of which has been watched is kept out of
  /// the lists. Off by default, so nothing disappears unasked.
  bool hideWatchedSeries = false;

  /// The name of the ordering used by the Recommended category. Stored as
  /// text so this preference stays independent of the recommendation UI.
  String recommendationSort = 'newest';

  /// The refresh rate the app itself runs the display at, in Hz, or null to
  /// leave whatever the system chose alone — which is the default.
  double? appRefreshRate;

  /// When the catalogue was last read from the provider, or null for a library
  /// stored before that was recorded.
  DateTime? lastRefresh;

  /// How long a catalogue is used before it is read again. Providers add
  /// titles daily, and the facts a row shows — its score, its genre — only
  /// arrive with the catalogue that carries them.
  static const refreshInterval = Duration(hours: 24);

  /// Whether the catalogue is old enough to be worth reading again. Only a
  /// library with a stored provider login can be refreshed at all.
  bool get refreshDue =>
      account != null &&
      (lastRefresh == null ||
          DateTime.now().difference(lastRefresh!) >= refreshInterval);

  /// The display refresh rate the viewer chose for a stream, in Hz. A channel
  /// judged once never has to be judged again.
  final Map<String, double> _displayRates = {};
  Future<void> _pendingDisplayRates = Future.value();

  final Map<String, SubtitlePreferences> _subtitlePreferences = {};
  Future<void> _pendingSubtitlePreferences = Future.value();
  String? loadError;
  Future<void> _pending = Future.value();

  /// Watch progress by URL. Kept under its own preferences key so that saving
  /// it every few seconds during playback does not re-encode the whole
  /// channel list.
  final Map<String, WatchProgress> _progress = {};
  Future<void> _pendingProgress = Future.value();

  /// Stamps recorded progress. Tests replace it to order watches in time.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// The episode URLs of each series that has been opened, so the home screen
  /// can show a watched count for it.
  final Map<String, List<String>> _seriesEpisodes = {};
  Future<void> _pendingSeries = Future.value();

  /// Episode identity and numbering for series that have been opened. URLs
  /// alone are enough for resume, while the full records preserve episode
  /// identity and numbering for future library features.
  final Map<String, List<Channel>> _episodeChannels = {};
  Future<void> _pendingEpisodeChannels = Future.value();

  /// Titles the viewer said they are not interested in, which the Recommended
  /// category never offers again.
  final Set<String> _notInterested = {};
  Future<void> _pendingNotInterested = Future.value();

  /// TMDB titles the viewer is waiting for, in the order they were added.
  final List<UpcomingItem> _upcoming = [];
  List<UpcomingItem> get upcoming => List.unmodifiable(_upcoming);
  Future<void> _pendingUpcoming = Future.value();

  /// TMDB answers for each watched title, by seed key, so a category that is
  /// opened repeatedly does not ask the same questions again. Ordered by how
  /// recently each was written, so the oldest are the ones dropped.
  final Map<String, Map<String, dynamic>> _recommendationCache = {};
  Future<void> _pendingRecommendationCache = Future.value();

  /// What TMDB said about each title looked up — its people and certificate —
  /// so that a card can show a certificate the moment a row is built again,
  /// without asking TMDB about the same film every time it scrolls past.
  final Map<String, Map<String, dynamic>> _titleDetails = {};
  Future<void> _pendingTitleDetails = Future.value();
  bool _titleDetailsQueued = false;
  bool _titleDetailsUnwritten = false;

  /// The live channels most recently watched, newest first, by URL. Live
  /// streams report no duration, so nothing of them reaches [_progress] and
  /// this is the only record that one was ever put on.
  ///
  /// One entry per channel: flicking through the same few channels should
  /// leave a list of those few, not twenty copies of the last one.
  final List<String> _recentLive = [];
  final Set<String> _recentLiveUrls = {};
  List<Channel>? _recentLiveChannels;
  Future<void> _pendingRecentLive = Future.value();

  /// Both caches are capped so a long-running library cannot grow without
  /// bound; the least recently touched entries go first.
  static const maxProgressEntries = 20000;
  static const maxSeriesRemembered = 200;

  /// How many live channels the Recently Viewed category holds.
  static const maxRecentLive = 20;
  static const _maxRecommendationCacheEntries = 120;

  /// Far more than the recommendation cache holds, because every card that
  /// scrolls past writes one and a catalogue row is hundreds of films.
  static const _maxTitleDetailEntries = 2000;

  /// How long a watched title's TMDB answer is reused. Recommendations for a
  /// film do not change week to week, and the whole point of the cache is that
  /// opening the category costs nothing.
  static const recommendationCacheTtl = Duration(days: 7);

  /// The refresh rate the viewer chose for [url], or null to work it out.
  double? displayRateFor(String url) => _displayRates[url];

  /// Remembers the refresh rate for [url] for good, or forgets it when
  /// [refreshRate] is null and the choice goes back to automatic.
  Future<void> setDisplayRate(String url, double? refreshRate) {
    _displayRates.remove(url);
    if (refreshRate != null) _displayRates[url] = refreshRate;
    // Re-inserting keeps the map ordered by how recently each was chosen, so
    // the oldest are the ones dropped.
    while (_displayRates.length > maxProgressEntries) {
      _displayRates.remove(_displayRates.keys.first);
    }
    notifyListeners();
    final payload = jsonEncode(_displayRates);
    final operation = _pendingDisplayRates.then((_) async {
      if (!await preferences.setString(_displayRatesKey, payload)) {
        throw StateError('Could not save the refresh rate.');
      }
    });
    _pendingDisplayRates = operation.catchError((Object _) {});
    return operation;
  }

  SubtitlePreferences subtitlePreferencesFor(String mediaKey) =>
      _subtitlePreferences[mediaKey] ??
      (_isSeries(mediaKey)
          ? seriesSubtitleDefaults
          : const SubtitlePreferences());

  /// Where a series nobody has set subtitles for starts: smaller text, held
  /// well toward the edge of the picture.
  static const seriesSubtitleDefaults = SubtitlePreferences(
    textScale: 0.8,
    verticalPosition: 0.8,
  );

  bool _isSeries(String url) =>
      _seriesEpisodes.containsKey(url) ||
      _channelsOfKind(MediaKind.series).containsKey(url);

  Future<void> setSubtitlePreferences(
    String mediaKey,
    SubtitlePreferences value,
  ) {
    _subtitlePreferences[mediaKey] = value;
    syncedChanges?.subtitlesChanged(mediaKey, value, clock());
    notifyListeners();
    return _saveSubtitlePreferences();
  }

  /// Every subtitle choice made, by media key, for a first sync.
  Map<String, SubtitlePreferences> get allSubtitlePreferences =>
      UnmodifiableMapView(_subtitlePreferences);

  /// Takes subtitle choices made on another device.
  Future<void> applySyncedSubtitles(Map<String, SubtitlePreferences> values) {
    if (values.isEmpty) return Future.value();
    _subtitlePreferences.addAll(values);
    notifyListeners();
    return _saveSubtitlePreferences();
  }

  Future<void> _saveSubtitlePreferences() {
    final key = _userKey(_subtitlePreferencesKey);
    final payload = jsonEncode({
      for (final entry in _subtitlePreferences.entries)
        entry.key: entry.value.toJson(),
    });
    final operation = _pendingSubtitlePreferences.then((_) async {
      if (!await preferences.setString(key, payload)) {
        throw StateError('Could not save subtitle settings.');
      }
    });
    _pendingSubtitlePreferences = operation.catchError((Object _) {});
    return operation;
  }

  WatchProgress? progressFor(String url) => _progress[url];

  /// Films and episodes left part-way through: past [startedPosition] and not
  /// yet watched. Most recently watched first, since that is the one most
  /// likely to be carried on with.
  ///
  /// Series answer with their episodes rather than themselves — carrying on
  /// means an episode, not a folder — and only the series that have been
  /// opened are known, since those are the ones whose episodes were recorded.
  List<Channel> inProgress(MediaKind kind) {
    final known = <String, Channel>{};
    if (kind == MediaKind.series) {
      for (final episodes in _episodeChannels.values) {
        for (final episode in episodes) {
          known[episode.url] = episode;
        }
      }
    } else {
      for (final channel in channels) {
        if (channel.kind == kind) known[channel.url] = channel;
      }
    }
    return [
      for (final url in _progress.keys.toList().reversed)
        if (_partWatched(url) && known[url] != null) known[url]!,
    ];
  }

  /// Series part-way through: something of them is watched, or an episode is
  /// mid-play, and something is left. Each series is placed by whichever is
  /// newer of when its next episode to watch aired and when any of it was last
  /// watched, newest first — so either carrying on with a series or a fresh
  /// episode arriving for it brings it back to the head of the row. Watch
  /// order breaks ties and orders series with neither date known.
  ///
  /// A series answers for itself here rather than through its episodes: what
  /// is left of one is a list to pick from, and its card opens on the episode
  /// to watch next. Only a series that has been opened is known, since those
  /// are the ones whose episodes were recorded.
  List<Channel> inProgressSeries() {
    final series = _channelsOfKind(MediaKind.series);
    final started = _startedSeries().toList();
    final watchOrder = {for (final (index, url) in started.indexed) url: index};
    final activity = {for (final url in started) url: _seriesActivity(url)};
    started.sort((left, right) {
      final leftAt = activity[left];
      final rightAt = activity[right];
      if (leftAt != null || rightAt != null) {
        if (leftAt == null) return 1;
        if (rightAt == null) return -1;
        final byActivity = rightAt.compareTo(leftAt);
        if (byActivity != 0) return byActivity;
      }
      return watchOrder[left]!.compareTo(watchOrder[right]!);
    });
    return [for (final url in started) ?series[url]];
  }

  /// The later of when the episode to watch next in [seriesUrl] aired and
  /// when any of its episodes was last watched, or null when neither is known.
  /// This is what orders the In Progress queue.
  DateTime? _seriesActivity(String seriesUrl) {
    final episodes = _episodeChannels[seriesUrl] ?? const <Channel>[];
    DateTime? latest;
    void consider(DateTime? at) {
      if (at != null && (latest == null || at.isAfter(latest!))) latest = at;
    }

    for (final episode in episodes) {
      consider(_progress[episode.url]?.at);
    }
    if (episodes.isNotEmpty) {
      final next = episodes[resumeIndex(episodes)];
      if (!isWatched(next.url)) consider(_episodeRelease(next));
    }
    return latest;
  }

  /// When the newest episode of [seriesUrl] was released, of the episodes
  /// that have been recorded for it, or null where the provider dated none of
  /// them. This is what a series card in the In Progress queue says of itself.
  DateTime? latestEpisodeRelease(String seriesUrl) {
    DateTime? latest;
    for (final episode in _episodeChannels[seriesUrl] ?? const <Channel>[]) {
      final released = _episodeRelease(episode);
      if (released != null && (latest == null || released.isAfter(latest))) {
        latest = released;
      }
    }
    return latest;
  }

  /// When the provider says [episode] was released, or null where it gave no
  /// date or one that cannot be read.
  static DateTime? _episodeRelease(Channel episode) {
    final raw = episode.metadata['released']?.trim();
    if (raw == null || raw.isEmpty) return null;
    final released = DateTime.tryParse(raw);
    if (released != null) return released;
    final timestamp = int.tryParse(raw);
    if (timestamp == null) return null;
    // Xtream providers use both seconds and milliseconds for timestamps.
    return DateTime.fromMillisecondsSinceEpoch(
      raw.length <= 10 ? timestamp * 1000 : timestamp,
      isUtc: true,
    );
  }

  /// What there is to carry on with, of every kind at once: films left
  /// part-way through, and the series behind every episode watched or left
  /// part-way through. The home screen's queue is a single one rather than
  /// one per catalogue.
  ///
  /// Films come in order of recency, most recently watched first. The series
  /// hold the places recency gives them, but fill those places in the order
  /// [inProgressSeries] puts them in, so the series with the newest activity
  /// comes first among the series wherever the row is shown — this
  /// list and the one the TV filter shows agree on which series leads.
  List<Channel> inProgressAny() {
    final films = _channelsOfKind(MediaKind.movie);
    final seriesOfEpisode = _seriesOfEpisode();
    final ordered = inProgressSeries();
    final queued = {for (final item in ordered) item.url};
    final seen = <String>{};
    var next = 0;
    return [
      for (final url in _progress.keys.toList().reversed)
        if (seriesOfEpisode[url] case final seriesUrl?) ...[
          // One entry per series, wherever in it the viewer has reached, and
          // the series that leads rather than the one this place earned.
          if (seen.add(seriesUrl) && queued.contains(seriesUrl))
            ordered[next++],
        ] else if (_partWatched(url))
          ?films[url],
    ];
  }

  /// The series with something watched of them and something left, most
  /// recently watched first.
  Iterable<String> _startedSeries() sync* {
    final seriesOfEpisode = _seriesOfEpisode();
    final seen = <String>{};
    for (final url in _progress.keys.toList().reversed) {
      final seriesUrl = seriesOfEpisode[url];
      if (seriesUrl == null || !seen.add(seriesUrl)) continue;
      if (!isSeriesWatched(seriesUrl)) yield seriesUrl;
    }
  }

  /// Which series each known episode belongs to, by URL.
  Map<String, String> _seriesOfEpisode() => {
    for (final entry in _seriesEpisodes.entries)
      for (final episode in entry.value) episode: entry.key,
  };

  Map<String, Channel> _channelsOfKind(MediaKind kind) =>
      _kindByUrl.putIfAbsent(
        kind,
        () => {for (final channel in _allOfKind(kind)) channel.url: channel},
      );

  bool _partWatched(String url) {
    return _progress[url]?.started ?? false;
  }

  /// The series an episode came out of, where the episode belongs to one that
  /// has been opened. Favouriting and the details pane both act on the series
  /// rather than on the single episode.
  Channel? seriesForEpisode(String episodeUrl) {
    for (final entry in _episodeChannels.entries) {
      if (entry.value.any((episode) => episode.url == episodeUrl)) {
        for (final channel in channels) {
          if (channel.url == entry.key) return channel;
        }
        return null;
      }
    }
    return null;
  }

  bool isWatched(String url) => _progress[url]?.watched ?? false;

  /// Watched URLs, most recently marked first. Progress is re-inserted every
  /// time it is recorded, so the map's own order is watch recency.
  Iterable<String> get watchedUrls => _progress.entries
      .where((entry) => entry.value.watched)
      .map((entry) => entry.key)
      .toList()
      .reversed;

  /// Where to resume [url], or null to start from the beginning.
  Duration? resumePoint(String url) {
    final progress = _progress[url];
    return progress != null && progress.resumable ? progress.position : null;
  }

  /// Records playback position. Live streams report no duration and are
  /// skipped, since there is nothing to be part-way through.
  Future<void> recordProgress(
    String url,
    Duration position,
    Duration duration,
  ) {
    if (duration <= Duration.zero) return Future.value();
    return _setProgress(
      url,
      WatchProgress(position: position, duration: duration, at: clock()),
      playing: true,
    );
  }

  /// Playback reports where it has got to every few seconds, and each save
  /// writes out everything ever watched. While something plays its position
  /// is kept at once, but written at most this often; [flushProgress] writes
  /// the rest as it stops.
  static const progressSaveInterval = Duration(seconds: 15);

  /// When playback last had its position written. Only playback's own saves
  /// count: the first report of a stream is written at once.
  DateTime? _playbackSavedAt;
  bool _progressUnsaved = false;

  /// Writes any position recorded during playback and not yet saved.
  Future<void> flushProgress() =>
      _progressUnsaved ? _saveProgress() : Future.value();

  /// Marks several items at once, for "mark all up to here".
  Future<void> markManyWatched(Iterable<String> urls) {
    final at = clock();
    for (final url in urls) {
      final duration = _progress[url]?.duration ?? const Duration(seconds: 1);
      final progress = WatchProgress(
        position: duration,
        duration: duration,
        at: at,
      );
      _progress
        ..remove(url)
        ..[url] = progress;
      syncedChanges?.progressChanged(url, progress, at);
    }
    while (_progress.length > maxProgressEntries) {
      _progress.remove(_progress.keys.first);
    }
    notifyListeners();
    return _saveProgress();
  }

  Future<void> markWatched(String url) {
    final existing = _progress[url];
    // Without a known duration a nominal one still yields a full fraction.
    final duration = existing?.duration ?? const Duration(seconds: 1);
    return _setProgress(
      url,
      WatchProgress(position: duration, duration: duration, at: clock()),
      notify: true,
    );
  }

  /// Remembers which episodes a series has, so the home screen can show how
  /// far through it the viewer is without asking the provider again. Only
  /// series that have been opened at least once are known.
  Future<void> rememberSeriesEpisodes(
    String seriesUrl,
    List<Channel> episodes,
  ) => rememberManySeriesEpisodes({seriesUrl: episodes});

  /// A catalogue refresh updates many series at once. Encode and persist each
  /// cache once for the whole refresh instead of twice for every series.
  Future<void> rememberManySeriesEpisodes(Map<String, List<Channel>> updates) {
    final at = clock();
    var changed = false;
    for (final MapEntry(key: seriesUrl, value: episodes) in updates.entries) {
      // Opening a series lists its episodes again, almost always just as they
      // were. A list that is the same changes nothing, and counting it as a
      // change made the home rows work everything out afresh behind it.
      if (_sameEpisodeDetails(_episodeChannels[seriesUrl], episodes)) {
        continue;
      }
      // A daily refresh lists every series with progress again; only a list
      // that is new, or has new episodes in it, is worth sending anywhere.
      if (!_sameEpisodes(_seriesEpisodes[seriesUrl], episodes)) {
        syncedChanges?.episodesChanged(seriesUrl, episodes, at);
      }
      _rememberSeriesEpisodes(seriesUrl, episodes);
      changed = true;
    }
    if (!changed) return Future.value();
    _visibleKindChannels.clear();
    _revision++;
    return Future.wait([_saveSeriesEpisodes(), _saveEpisodeChannels()]);
  }

  /// Whether [episodes] are what is already listed, down to their details.
  static bool _sameEpisodeDetails(
    List<Channel>? known,
    List<Channel> episodes,
  ) {
    if (known == null || known.length != episodes.length) return false;
    for (var index = 0; index < known.length; index++) {
      final was = known[index];
      final now = episodes[index];
      if (was.url != now.url ||
          was.name != now.name ||
          was.group != now.group ||
          was.logo != now.logo ||
          !mapEquals(was.metadata, now.metadata)) {
        return false;
      }
    }
    return true;
  }

  static bool _sameEpisodes(List<String>? known, List<Channel> episodes) {
    if (known == null || known.length != episodes.length) return false;
    for (var index = 0; index < known.length; index++) {
      if (known[index] != episodes[index].url) return false;
    }
    return true;
  }

  /// Every series whose episodes have been listed, for a first sync.
  Map<String, List<Channel>> get allSeriesEpisodes =>
      UnmodifiableMapView(_episodeChannels);

  /// Takes series' episode lists from another device. They come without the
  /// descriptions and artwork the provider gave, which are fetched as the
  /// series is opened; an episode already listed here keeps its own.
  Future<void> applySyncedEpisodes(Map<String, List<Channel>> lists) {
    var changed = false;
    for (final MapEntry(key: seriesUrl, value: episodes) in lists.entries) {
      final known = {
        for (final episode in _episodeChannels[seriesUrl] ?? const <Channel>[])
          episode.url: episode,
      };
      // Nothing new in it: an older list, from a device that last listed the
      // series before episodes were added, must not shorten this one.
      if (known.isNotEmpty &&
          episodes.every((episode) => known.containsKey(episode.url))) {
        continue;
      }
      _rememberSeriesEpisodes(seriesUrl, [
        for (final episode in episodes) known[episode.url] ?? episode,
      ]);
      changed = true;
    }
    if (!changed) return Future.value();
    _visibleKindChannels.clear();
    notifyListeners();
    return Future.wait([_saveSeriesEpisodes(), _saveEpisodeChannels()]);
  }

  void _rememberSeriesEpisodes(String seriesUrl, List<Channel> episodes) {
    _seriesEpisodes
      ..remove(seriesUrl)
      ..[seriesUrl] = [for (final episode in episodes) episode.url];
    while (_seriesEpisodes.length > maxSeriesRemembered) {
      final removed = _seriesEpisodes.keys.first;
      _seriesEpisodes.remove(removed);
      _episodeChannels.remove(removed);
    }
    _episodeChannels
      ..remove(seriesUrl)
      ..[seriesUrl] = List.of(episodes);
  }

  List<Channel>? knownEpisodesForSeries(String seriesUrl) {
    final episodes = _episodeChannels[seriesUrl];
    return episodes == null ? null : List.unmodifiable(episodes);
  }

  /// Series with watched episodes, the most recently watched first. A series
  /// is placed by its latest episode, not by when it was first opened, so
  /// what is being watched now leads the recommendations.
  Iterable<String> get seriesUrlsWithProgress {
    final recency = <String, int>{};
    for (final (index, url) in _progress.keys.indexed) {
      recency[url] = index;
    }
    int lastWatched(List<String> episodes) {
      var latest = -1;
      for (final episode in episodes) {
        final at = recency[episode];
        if (at != null && at > latest) latest = at;
      }
      return latest;
    }

    final entries =
        _seriesEpisodes.entries
            .where((entry) => entry.value.any(_progress.containsKey))
            .toList()
          ..sort(
            (left, right) =>
                lastWatched(right.value).compareTo(lastWatched(left.value)),
          );
    return entries.map((entry) => entry.key);
  }

  bool isNotInterested(String url) => _notInterested.contains(url);

  /// Drops a title from the Recommended category for good.
  Future<void> markNotInterested(String url) {
    if (!_notInterested.add(url)) return Future.value();
    syncedChanges?.dismissedChanged(url, clock());
    notifyListeners();
    return _saveNotInterested();
  }

  /// Every title dropped from the recommendations, for a first sync.
  Set<String> get notInterested => UnmodifiableSetView(_notInterested);

  /// Takes titles dropped from the recommendations on another device.
  Future<void> applySyncedDismissed(Iterable<String> urls) {
    final before = _notInterested.length;
    _notInterested.addAll(urls);
    if (_notInterested.length == before) return Future.value();
    notifyListeners();
    return _saveNotInterested();
  }

  Future<void> _saveNotInterested() {
    final key = _userKey(_notInterestedKey);
    final payload = jsonEncode(_notInterested.toList());
    final operation = _pendingNotInterested.then((_) async {
      if (!await preferences.setString(key, payload)) {
        throw StateError('Could not save your recommendation preferences.');
      }
    });
    _pendingNotInterested = operation.catchError((Object _) {});
    return operation;
  }

  /// The stored TMDB answer for a watched title, or null when nothing was
  /// stored for it or what was stored has gone stale.
  Map<String, dynamic>? cachedRecommendation(String key) {
    final entry = _recommendationCache[key];
    if (entry == null) return null;
    final at = (entry['at'] as num?)?.toInt();
    if (at == null ||
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)) >=
            recommendationCacheTtl) {
      return null;
    }
    return entry;
  }

  /// Stores a TMDB answer under [key], stamped with the time it arrived.
  Future<void> cacheRecommendation(String key, Map<String, dynamic> value) =>
      cacheRecommendations({key: value});

  /// Stores several TMDB answers at once. The whole cache is re-encoded to be
  /// written, so a load that asks about fifty watched titles writes once here
  /// rather than fifty times over.
  Future<void> cacheRecommendations(Map<String, Map<String, dynamic>> values) {
    final at = DateTime.now().millisecondsSinceEpoch;
    for (final entry in values.entries) {
      _recommendationCache
        ..remove(entry.key)
        ..[entry.key] = {...entry.value, 'at': at};
    }
    while (_recommendationCache.length > _maxRecommendationCacheEntries) {
      _recommendationCache.remove(_recommendationCache.keys.first);
    }
    final payload = jsonEncode(_recommendationCache);
    final operation = _pendingRecommendationCache.then((_) async {
      if (!await preferences.setString(_recommendationCacheKey, payload)) {
        throw StateError('Could not save the recommendation cache.');
      }
    });
    _pendingRecommendationCache = operation.catchError((Object _) {});
    return operation;
  }

  /// How long a title's TMDB details are reused. A film's director and
  /// certificate do not change, so this is long enough that a catalogue
  /// settles down and short enough that a correction reaches it.
  static const titleDetailsTtl = Duration(days: 30);

  /// What TMDB last said about [key], or null when nothing was stored for it
  /// or what was stored has gone stale.
  Map<String, dynamic>? cachedTitleDetails(String key) {
    final entry = _titleDetails[key];
    if (entry == null) return null;
    final at = (entry['at'] as num?)?.toInt();
    if (at == null ||
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)) >=
            titleDetailsTtl) {
      return null;
    }
    return entry;
  }

  /// Stores what TMDB said about [key], stamped with the time it arrived.
  /// A title TMDB knows nothing about is stored as an empty answer, so it is
  /// not asked about again on every pass of the row it sits in.
  ///
  /// The answers arrive in bursts — a row of cards asks at once — and the
  /// whole cache is re-encoded to be written. Only one write is ever queued,
  /// and it encodes whatever the cache holds by the time it runs, so a burst
  /// costs a write or two rather than one apiece.
  void cacheTitleDetails(String key, Map<String, dynamic> value) {
    _titleDetails
      ..remove(key)
      ..[key] = {...value, 'at': DateTime.now().millisecondsSinceEpoch};
    while (_titleDetails.length > _maxTitleDetailEntries) {
      _titleDetails.remove(_titleDetails.keys.first);
    }
    _titleDetailsUnwritten = true;
    if (_titleDetailsQueued) return;
    _titleDetailsQueued = true;
    _pendingTitleDetails = _pendingTitleDetails.then((_) async {
      _titleDetailsQueued = false;
      if (!_titleDetailsUnwritten) return;
      _titleDetailsUnwritten = false;
      try {
        await preferences.setString(
          _titleDetailsKey,
          jsonEncode(_titleDetails),
        );
      } catch (_) {
        // Losing the cache costs a lookup, not an answer.
      }
    });
  }

  /// How many of a series' episodes are watched, as watched and total, or null
  /// for a series whose episodes have never been listed.
  (int watched, int total)? seriesWatchCount(String seriesUrl) {
    final episodes = _seriesEpisodes[seriesUrl];
    if (episodes == null || episodes.isEmpty) return null;
    return (episodes.where(isWatched).length, episodes.length);
  }

  Future<void> _saveSeriesEpisodes() {
    final key = _userKey(_seriesKey);
    final payload = jsonEncode(_seriesEpisodes);
    final operation = _pendingSeries.then((_) async {
      if (!await preferences.setString(key, payload)) {
        throw StateError('Could not save series episodes.');
      }
    });
    _pendingSeries = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _saveEpisodeChannels() {
    final key = _userKey(_episodeChannelsKey);
    // Lists are replaced, never mutated, so a shallow snapshot owns this save.
    final snapshot = Map<String, List<Channel>>.of(_episodeChannels);
    final count = snapshot.values.fold(
      0,
      (sum, episodes) => sum + episodes.length,
    );
    final operation = _pendingEpisodeChannels.then((_) async {
      final payload = count < 500
          ? _encodeEpisodeChannels(snapshot)
          : await compute(_encodeEpisodeChannels, snapshot);
      if (!await preferences.setString(key, payload)) {
        throw StateError('Could not save series episode details.');
      }
    });
    _pendingEpisodeChannels = operation.catchError((Object _) {});
    return operation;
  }

  /// Which episode to offer next: the last one started if it is unfinished,
  /// otherwise the one after it. Falls back to the first episode.
  int resumeIndex(List<Channel> episodes) {
    var last = -1;
    for (var index = 0; index < episodes.length; index++) {
      if (_progress.containsKey(episodes[index].url)) last = index;
    }
    if (last < 0) return 0;
    if (!_progress[episodes[last].url]!.watched) return last;
    return last + 1 < episodes.length ? last + 1 : last;
  }

  /// Whether any episode a series is known to have has been started. False
  /// for a series never opened, whose episodes are not known.
  bool hasSeriesProgress(String seriesUrl) =>
      _seriesEpisodes[seriesUrl]?.any(_progress.containsKey) ?? false;

  /// Forgets how far through every episode of a series the viewer got, so it
  /// can be started again from the beginning.
  Future<void> markSeriesUnwatched(String seriesUrl) {
    final episodes = _seriesEpisodes[seriesUrl];
    if (episodes == null) return Future.value();
    var cleared = false;
    final at = clock();
    for (final url in episodes) {
      if (_progress.remove(url) != null) {
        cleared = true;
        syncedChanges?.progressChanged(url, null, at);
      }
    }
    if (!cleared) return Future.value();
    notifyListeners();
    return _saveProgress();
  }

  Future<void> markUnwatched(String url) {
    if (_progress.remove(url) == null) return Future.value();
    syncedChanges?.progressChanged(url, null, clock());
    notifyListeners();
    return _saveProgress();
  }

  /// Everything recorded of how far through each item the viewer got, for a
  /// device's first sync.
  Map<String, WatchProgress> get allProgress => UnmodifiableMapView(_progress);

  /// Takes what another device recorded, wherever it is newer than what was
  /// recorded here: a progress sets it, and null clears it.
  Future<void> applySyncedProgress(
    Map<String, (WatchProgress?, DateTime)> changes,
  ) {
    var changed = false;
    for (final MapEntry(key: url, value: (progress, at)) in changes.entries) {
      final local = _progress[url];
      // Progress saved before it was stamped is older than anything stamped.
      if (local != null && !at.isAfter(local.at ?? DateTime(0))) continue;
      if (progress == null) {
        if (_progress.remove(url) != null) changed = true;
      } else {
        _progress[url] = progress;
        changed = true;
      }
    }
    if (!changed) return Future.value();
    _orderProgressByTime();
    while (_progress.length > maxProgressEntries) {
      _progress.remove(_progress.keys.first);
    }
    _visibleKindChannels.clear();
    notifyListeners();
    return _saveProgress();
  }

  /// Puts [_progress] back in the order things were watched in, which is what
  /// In Progress and the recommendations read it in. A watch from another
  /// device lands wherever its time puts it, not at the end as though it had
  /// just happened. Unstamped progress keeps its place at the front.
  void _orderProgressByTime() {
    final ordered = _progress.entries.indexed.toList()
      ..sort((left, right) {
        final byTime = (left.$2.value.at?.millisecondsSinceEpoch ?? 0)
            .compareTo(right.$2.value.at?.millisecondsSinceEpoch ?? 0);
        return byTime != 0 ? byTime : left.$1.compareTo(right.$1);
      });
    _progress
      ..clear()
      ..addEntries([for (final (_, entry) in ordered) entry]);
  }

  /// [notify] is left off for the steady stream of position updates during
  /// playback, which nothing on screen is showing at the time, and [playing]
  /// marks that stream, whose saves are spaced out.
  Future<void> _setProgress(
    String url,
    WatchProgress progress, {
    bool notify = false,
    bool playing = false,
  }) {
    // Re-inserting keeps the map ordered by how recently each item was seen,
    // so the oldest entries are the ones dropped.
    _progress
      ..remove(url)
      ..[url] = progress;
    syncedChanges?.progressChanged(url, progress, progress.at ?? clock());
    while (_progress.length > maxProgressEntries) {
      _progress.remove(_progress.keys.first);
    }
    _visibleKindChannels.clear();
    if (notify) {
      notifyListeners();
    } else {
      _revision++;
    }
    if (playing) {
      final now = DateTime.now();
      final saved = _playbackSavedAt;
      if (saved != null && now.difference(saved) < progressSaveInterval) {
        _progressUnsaved = true;
        return Future.value();
      }
      _playbackSavedAt = now;
    }
    return _saveProgress();
  }

  Future<void> _saveProgress() {
    _progressUnsaved = false;
    final key = _userKey(_progressKey);
    final payload = jsonEncode({
      for (final entry in _progress.entries) entry.key: entry.value.toJson(),
    });
    final operation = _pendingProgress.then((_) async {
      if (!await preferences.setString(key, payload)) {
        throw StateError('Could not save watch progress.');
      }
    });
    _pendingProgress = operation.catchError((Object _) {});
    return operation;
  }

  final Map<MediaKind, String?> _lastCategories = {};

  bool hasSavedCategory(MediaKind kind) => _lastCategories.containsKey(kind);
  String? savedCategory(MediaKind kind) => _lastCategories[kind];

  Future<void> setCategory(MediaKind kind, String? category) async {
    _lastCategories[kind] = category;
    // An empty list means an explicit All choice; a missing key means no
    // choice has been made yet and the default should be used.
    if (!await preferences.setStringList('settings.category.${kind.name}', [
      ?category,
    ])) {
      throw StateError('Could not save your category.');
    }
  }

  Future<void> setCardFontSize(CardFontSize value) async {
    if (cardFontSize == value) return;
    cardFontSize = value;
    notifyListeners();
    if (!await preferences.setString(_cardFontSizeKey, value.name)) {
      throw StateError('Could not save your settings.');
    }
  }

  /// The settings that follow a user between devices, by the name they are
  /// synced under. The rest belong to the device and its screen.
  static Iterable<String> get syncedSettings => _settingKeys.keys;

  /// The synced settings this user has actually chosen, by name. One left at
  /// its default is not sent: another device's choice should win over it.
  Map<String, Object> get chosenSettings => {
    for (final MapEntry(key: name, value: key) in _settingKeys.entries)
      if (preferences.containsKey(_userKey(key)))
        name: switch (name) {
          'browserOnStart' => browserOnStart,
          'showEpisodePlots' => showEpisodePlots,
          'hideWatchedSeries' => hideWatchedSeries,
          _ => recommendationSort,
        },
  };

  /// Takes settings changed on another device, ignoring any this version
  /// does not know or that arrive as the wrong type.
  Future<void> applySyncedSettings(Map<String, Object?> values) async {
    final changed = <String>[];
    for (final MapEntry(key: name, value: value) in values.entries) {
      switch ((name, value)) {
        case ('browserOnStart', final bool value) when value != browserOnStart:
          browserOnStart = value;
        case ('showEpisodePlots', final bool value)
            when value != showEpisodePlots:
          showEpisodePlots = value;
        case ('hideWatchedSeries', final bool value)
            when value != hideWatchedSeries:
          hideWatchedSeries = value;
          _visibleKindChannels.clear();
        case ('recommendationSort', final String value)
            when value != recommendationSort &&
                (value == 'newest' || value == 'mostRecommended'):
          recommendationSort = value;
        default:
          continue;
      }
      changed.add(name);
    }
    if (changed.isEmpty) return;
    notifyListeners();
    await _saveUserSettings(changed);
  }

  Future<void> setBrowserOnStart(bool value) async {
    if (browserOnStart == value) return;
    browserOnStart = value;
    syncedChanges?.settingChanged('browserOnStart', value, clock());
    notifyListeners();
    if (!await preferences.setBool(_userKey(_browserOnStartKey), value)) {
      throw StateError('Could not save your settings.');
    }
  }

  Future<void> setShowEpisodePlots(bool value) async {
    if (showEpisodePlots == value) return;
    showEpisodePlots = value;
    syncedChanges?.settingChanged('showEpisodePlots', value, clock());
    notifyListeners();
    if (!await preferences.setBool(_userKey(_showEpisodePlotsKey), value)) {
      throw StateError('Could not save your settings.');
    }
  }

  Future<void> setHideWatchedSeries(bool value) async {
    if (hideWatchedSeries == value) return;
    hideWatchedSeries = value;
    syncedChanges?.settingChanged('hideWatchedSeries', value, clock());
    notifyListeners();
    if (!await preferences.setBool(_userKey(_hideWatchedSeriesKey), value)) {
      throw StateError('Could not save your settings.');
    }
  }

  Future<void> setRecommendationSort(String value) async {
    if (value != 'newest' && value != 'mostRecommended') {
      throw ArgumentError.value(value, 'value', 'Unknown recommendation sort');
    }
    if (recommendationSort == value) return;
    recommendationSort = value;
    syncedChanges?.settingChanged('recommendationSort', value, clock());
    notifyListeners();
    if (!await preferences.setString(_userKey(_recommendationSortKey), value)) {
      throw StateError('Could not save the recommendation sort order.');
    }
  }

  /// Each synced setting's own key, by the name it is synced under.
  static const _settingKeys = {
    'browserOnStart': _browserOnStartKey,
    'showEpisodePlots': _showEpisodePlotsKey,
    'hideWatchedSeries': _hideWatchedSeriesKey,
    'recommendationSort': _recommendationSortKey,
  };

  /// Writes the settings [names]. Only those are written, so that a setting
  /// left at its default stays unchosen, and another device's choice of it
  /// still wins.
  Future<void> _saveUserSettings(Iterable<String> names) async {
    final stored = await Future.wait([
      for (final name in names)
        switch (name) {
          'browserOnStart' => preferences.setBool(
            _userKey(_browserOnStartKey),
            browserOnStart,
          ),
          'showEpisodePlots' => preferences.setBool(
            _userKey(_showEpisodePlotsKey),
            showEpisodePlots,
          ),
          'hideWatchedSeries' => preferences.setBool(
            _userKey(_hideWatchedSeriesKey),
            hideWatchedSeries,
          ),
          _ => preferences.setString(
            _userKey(_recommendationSortKey),
            recommendationSort,
          ),
        },
    ]);
    if (stored.contains(false)) {
      throw StateError('Could not save your settings.');
    }
  }

  bool hasUpcoming(UpcomingItem item) =>
      _upcoming.any((saved) => saved.key == item.key);

  Future<void> addUpcoming(UpcomingItem item) async {
    if (hasUpcoming(item)) return;
    _upcoming.add(item);
    syncedChanges?.upcomingChanged(item, clock(), removed: false);
    notifyListeners();
    return _saveUpcoming();
  }

  Future<void> removeUpcoming(UpcomingItem item) async {
    final before = _upcoming.length;
    _upcoming.removeWhere((saved) => saved.key == item.key);
    if (_upcoming.length == before) return;
    syncedChanges?.upcomingChanged(item, clock(), removed: true);
    notifyListeners();
    return _saveUpcoming();
  }

  /// Takes titles added to or removed from Upcoming on another device. Added
  /// ones go at the end, in the order they arrive.
  Future<void> applySyncedUpcoming({
    List<UpcomingItem> added = const [],
    Set<String> removed = const {},
  }) {
    final before = _upcoming.map((item) => item.key).toList();
    _upcoming.removeWhere((item) => removed.contains(item.key));
    for (final item in added) {
      if (!hasUpcoming(item)) _upcoming.add(item);
    }
    final after = _upcoming.map((item) => item.key).toList();
    if (before.length == after.length && before.every(after.contains)) {
      return Future.value();
    }
    notifyListeners();
    return _saveUpcoming();
  }

  Future<void> _saveUpcoming() {
    final key = _userKey(_upcomingKey);
    final payload = jsonEncode([for (final item in _upcoming) item.toJson()]);
    final operation = _pendingUpcoming.then((_) async {
      if (!await preferences.setString(key, payload)) {
        throw StateError('Could not save the upcoming list.');
      }
    });
    _pendingUpcoming = operation.catchError((Object _) {});
    return operation;
  }

  /// Records the refresh rate the app should run at. Null hands the choice
  /// back to the system, which is stored as the absent setting it is.
  Future<void> setAppRefreshRate(double? value) async {
    if (appRefreshRate == value) return;
    appRefreshRate = value;
    notifyListeners();
    final stored = value == null
        ? await preferences.remove(_appRefreshRateKey)
        : await preferences.setDouble(_appRefreshRateKey, value);
    if (!stored) throw StateError('Could not save your settings.');
  }

  /// True once every episode a series is known to have is watched. A series
  /// that has never been opened has no known episodes, and so is never hidden.
  bool isSeriesWatched(String seriesUrl) {
    final count = seriesWatchCount(seriesUrl);
    return count != null && count.$1 >= count.$2;
  }

  bool isFavorite(String url) => _favoriteUrls.contains(url);

  /// The catalogue of one kind, less any fully watched series while the
  /// viewer has chosen to hide those.
  List<Channel> channelsOfKind(MediaKind kind) {
    final all = _allOfKind(kind);
    if (!hideWatchedSeries || kind != MediaKind.series) return all;
    return _visibleKindChannels.putIfAbsent(
      kind,
      () => List.unmodifiable(
        all.where((channel) => !isSeriesWatched(channel.url)),
      ),
    );
  }

  int countOfKind(MediaKind kind) => _allOfKind(kind).length;

  /// The whole catalogue of one kind, watched series and all. Unlike
  /// [channelsOfKind] it stays the same list until the catalogue itself
  /// changes, so work matched against it can be kept.
  List<Channel> catalogueOfKind(MediaKind kind) => _allOfKind(kind);

  /// The favourite channels in display order, skipping any that the current
  /// playlist no longer contains.
  List<Channel> get favoriteChannels {
    final cached = _favoriteChannels;
    if (cached != null) return cached;
    final byUrl = {
      for (final channel in channels)
        // Films and series were starrable once. Anything left over from then
        // is left out rather than shown in a row that no longer takes them.
        if (canFavorite(channel)) channel.url: channel,
    };
    return _favoriteChannels = [for (final url in favorites) ?byUrl[url]];
  }

  void _setFavorites(Iterable<String> urls) {
    favorites = [];
    _favoriteUrls = {};
    _favoriteChannels = null;
    for (final url in urls) {
      if (_favoriteUrls.add(url)) favorites.add(url);
    }
    _placeFavorites();
  }

  final Map<String, double> _favoritePositions = {};

  /// Where each favourite sits, for carrying the order to other devices.
  Map<String, double> get favoritePositions =>
      UnmodifiableMapView(_favoritePositions);

  /// Keeps every favourite's position in step with the list's own order,
  /// numbering them afresh where any is missing or out of order — which is
  /// only ever a list saved before positions existed. Equal positions are in
  /// step: two devices each starring a channel at the end give both the same
  /// one, and their keys decide between them.
  void _placeFavorites() {
    double? previous;
    for (final url in favorites) {
      final position = _favoritePositions[url];
      if (position == null || (previous != null && position < previous)) {
        _favoritePositions
          ..clear()
          ..addEntries([
            for (final (index, url) in favorites.indexed)
              MapEntry(url, index + 1.0),
          ]);
        return;
      }
      previous = position;
    }
    _favoritePositions.removeWhere((url, _) => !_favoriteUrls.contains(url));
  }

  /// A position between [previous] and [next], either of which may be absent
  /// at the ends of the list.
  static double _positionBetween(double? previous, double? next) =>
      switch ((previous, next)) {
        (null, null) => 1,
        (null, final next?) => next - 1,
        (final previous?, null) => previous + 1,
        (final previous?, final next?) => (previous + next) / 2,
      };

  /// Takes favourites starred, unstarred or moved on another device: a
  /// position stars or moves [url], and null unstars it.
  Future<void> applySyncedFavorites(Map<String, double?> changes) {
    if (changes.isEmpty) return Future.value();
    for (final MapEntry(key: url, value: position) in changes.entries) {
      if (position == null) {
        _favoritePositions.remove(url);
      } else {
        _favoritePositions[url] = position;
      }
    }
    final starred = {
      for (final url in favorites)
        if (!changes.containsKey(url) || changes[url] != null) url,
      for (final MapEntry(key: url, value: position) in changes.entries)
        if (position != null) url,
    }.toList();
    starred.sort((left, right) {
      final byPosition = _favoritePositions[left]!.compareTo(
        _favoritePositions[right]!,
      );
      return byPosition != 0 ? byPosition : left.compareTo(right);
    });
    _setFavorites(starred);
    return _saveFavorites();
  }

  /// Replaces the library. Passing [account] records the Xtream login it came
  /// from; passing null clears any stored login, so an M3U import does not
  /// leave the previous provider's credentials behind.
  Future<void> replace(
    List<Channel> imported,
    String name, {
    XtreamAccount? account,
  }) {
    channels = imported;
    sourceName = name;
    // A different login is a different viewer, with a history of their own.
    // A refresh signs in as the same one, and keeps theirs where it is.
    final switching = account?.username != this.account?.username;
    this.account = account;
    final switched = switching ? _useUser(account?.username) : Future.value();
    // Importing is itself a read of the catalogue, so it starts the clock on
    // the next automatic one.
    lastRefresh = DateTime.now();
    _favoriteChannels = null;
    final kept = imported.map((channel) => channel.url).toSet();
    _setFavorites(favorites.where(kept.contains));
    return Future.wait([switched, _save()]);
  }

  /// Signs this device out of the current Xtream login and forgets all that
  /// was kept here for it: the login, the catalogue, and what was watched,
  /// starred and chosen under it, along with what was synced of it. Whatever
  /// reached the sync service stays there, so signing in again brings it back.
  /// Device-wide things — artwork, TMDB caches, refresh rates — are kept.
  Future<void> deleteAccount() async {
    final user = account?.username;
    await flushProgress().catchError((Object _) {});
    await replace(const [], 'My library');
    if (user == null) return;
    await _pendingAdoption;
    final prefix = _prefixFor(user);
    final keys = preferences.getKeys().where((key) => key.startsWith(prefix));
    for (final key in keys.toList()) {
      if (!await preferences.remove(key)) {
        throw StateError('Could not remove everything saved for $user.');
      }
    }
  }

  Future<void> add(Channel channel) {
    if (!channels.any((item) => item.url == channel.url)) {
      channels = [...channels, channel];
      _favoriteChannels = null;
    }
    return _save();
  }

  /// Adds a favourite at the end of the list, or removes an existing one.
  /// Whether [channel] is something that can be starred.
  ///
  /// Only live channels are. A film or a series is remembered by what has been
  /// watched of it, which is what the In Progress queue carries, so a star on
  /// one would only be a second list saying the same thing.
  static bool canFavorite(Channel channel) => channel.kind == MediaKind.live;

  Future<void> toggleFavorite(Channel channel) {
    if (!canFavorite(channel)) return Future.value();
    final url = channel.url;
    final at = clock();
    if (_favoriteUrls.remove(url)) {
      favorites.remove(url);
      _favoritePositions.remove(url);
      syncedChanges?.favoriteChanged(url, null, at);
    } else {
      final position = _positionBetween(
        favorites.isEmpty ? null : _favoritePositions[favorites.last],
        null,
      );
      _favoriteUrls.add(url);
      favorites.add(url);
      _favoritePositions[url] = position;
      syncedChanges?.favoriteChanged(url, position, at);
    }
    _favoriteChannels = null;
    return _saveFavorites();
  }

  /// Moves [url] into the place currently held by [targetUrl], shifting the
  /// others along. Both are identified by URL rather than position so that a
  /// favourite the current playlist no longer contains — hidden from the grid
  /// but still stored — cannot shift the move onto the wrong channel.
  Future<void> moveFavorite(String url, String targetUrl) {
    final from = favorites.indexOf(url);
    final to = favorites.indexOf(targetUrl);
    if (from < 0 || to < 0 || from == to) return Future.value();
    favorites.removeAt(from);
    favorites.insert(to, url);
    // Only the one that moved changes: it takes a place between its new
    // neighbours, and everything else keeps its own.
    final position = _positionBetween(
      to > 0 ? _favoritePositions[favorites[to - 1]] : null,
      to + 1 < favorites.length ? _favoritePositions[favorites[to + 1]] : null,
    );
    _favoritePositions[url] = position;
    syncedChanges?.favoriteChanged(url, position, clock());
    _favoriteChannels = null;
    return _saveFavorites();
  }

  /// Writes only the favourites. Starring and reordering are the two things
  /// done repeatedly on a remote, and neither touches the channel list.
  Future<void> _saveFavorites({bool notify = true}) {
    final key = _userKey(_favoritesKey);
    final positionsKey = _userKey(_favoritePositionsKey);
    final payload = jsonEncode(favorites);
    final positions = jsonEncode(_favoritePositions);
    if (notify) notifyListeners();
    final operation = _pendingFavorites.then((_) async {
      if (!await preferences.setString(key, payload) ||
          !await preferences.setString(positionsKey, positions)) {
        throw StateError('Could not save your favourites.');
      }
    });
    _pendingFavorites = operation.catchError((Object _) {});
    return operation;
  }

  /// The live channels most recently watched, newest first, resolved against
  /// the current playlist. A channel the provider has since dropped simply
  /// falls out of the list rather than leaving a tile that cannot be played.
  ///
  /// Rebuilt only when something changes it: the catalogue browser asks for
  /// this every time its list is rebuilt.
  List<Channel> get recentlyViewedLive {
    final cached = _recentLiveChannels;
    if (cached != null) return cached;
    final byUrl = _channelsOfKind(MediaKind.live);
    return _recentLiveChannels = [for (final url in _recentLive) ?byUrl[url]];
  }

  /// Notes that [channel] was put on, for the Recently Viewed category.
  ///
  /// Only live channels are recorded. A film or an episode is remembered by
  /// what has been watched of it, which In Progress already carries.
  ///
  /// Watching a channel again moves it to the head rather than adding a
  /// second entry, so the list holds the last [maxRecentLive] *distinct*
  /// channels however many times they were flicked between.
  Future<void> recordLiveView(Channel channel) {
    if (channel.kind != MediaKind.live) return Future.value();
    if (_recentLive.firstOrNull == channel.url) return Future.value();
    if (_recentLiveUrls.remove(channel.url)) _recentLive.remove(channel.url);
    _recentLive.insert(0, channel.url);
    _recentLiveUrls.add(channel.url);
    final at = clock();
    _recentLiveAt[channel.url] = at.millisecondsSinceEpoch;
    syncedChanges?.recentLiveChanged(channel.url, at, cleared: false);
    while (_recentLive.length > maxRecentLive) {
      final dropped = _recentLive.removeLast();
      _recentLiveUrls.remove(dropped);
      _recentLiveAt.remove(dropped);
    }
    _recentLiveChannels = null;
    return _saveRecentLive();
  }

  /// Forgets every recently viewed channel.
  Future<void> clearRecentlyViewedLive() {
    if (_recentLive.isEmpty) return Future.value();
    final at = clock();
    for (final url in _recentLive) {
      syncedChanges?.recentLiveChanged(url, at, cleared: true);
    }
    _recentLive.clear();
    _recentLiveUrls.clear();
    _recentLiveAt.clear();
    _recentLiveChannels = null;
    return _saveRecentLive();
  }

  /// When each recently viewed channel was put on, in milliseconds. Absent for
  /// one viewed before this was recorded.
  final Map<String, int> _recentLiveAt = {};

  /// The recently viewed channels, newest first, with when each was put on.
  List<(String, DateTime?)> get recentLiveViews => [
    for (final url in _recentLive)
      (
        url,
        _recentLiveAt[url] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(_recentLiveAt[url]!),
      ),
  ];

  /// Merges another device's recently viewed channels into these, in the
  /// order they were watched in across both. A clear removes only what was
  /// put on before it.
  Future<void> applySyncedRecentLive({
    Map<String, DateTime> viewed = const {},
    Map<String, DateTime> cleared = const {},
  }) {
    if (viewed.isEmpty && cleared.isEmpty) return Future.value();
    final urls = List.of(_recentLive);
    for (final MapEntry(key: url, value: at) in cleared.entries) {
      if ((_recentLiveAt[url] ?? 0) < at.millisecondsSinceEpoch) {
        urls.remove(url);
        _recentLiveAt.remove(url);
      }
    }
    for (final MapEntry(key: url, value: at) in viewed.entries) {
      final ms = at.millisecondsSinceEpoch;
      if ((_recentLiveAt[url] ?? 0) >= ms) continue;
      _recentLiveAt[url] = ms;
      if (!urls.contains(url)) urls.add(url);
    }
    final ordered = urls.indexed.toList()
      ..sort((left, right) {
        final byTime = (_recentLiveAt[right.$2] ?? 0).compareTo(
          _recentLiveAt[left.$2] ?? 0,
        );
        return byTime != 0 ? byTime : left.$1.compareTo(right.$1);
      });
    _setRecentLive([for (final (_, url) in ordered) url]);
    return _saveRecentLive();
  }

  /// Takes the stored order as given, less duplicates and anything past the
  /// cap, so a hand-edited or older payload cannot leave the list inconsistent
  /// with what [recordLiveView] maintains.
  void _setRecentLive(Iterable<String> urls) {
    _recentLive.clear();
    _recentLiveUrls.clear();
    _recentLiveChannels = null;
    for (final url in urls) {
      if (_recentLive.length >= maxRecentLive) break;
      if (_recentLiveUrls.add(url)) _recentLive.add(url);
    }
    _recentLiveAt.removeWhere((url, _) => !_recentLiveUrls.contains(url));
  }

  Future<void> _saveRecentLive() {
    final key = _userKey(_recentLiveKey);
    final timesKey = _userKey(_recentLiveAtKey);
    final payload = jsonEncode(_recentLive);
    final times = jsonEncode(_recentLiveAt);
    // The catalogue browser caches its list against the revision, so the
    // Recently Viewed category has to count as a change to the library for
    // the new channel to reach the list it is showing.
    _revision++;
    notifyListeners();
    final operation = _pendingRecentLive.then((_) async {
      if (!await preferences.setString(key, payload) ||
          !await preferences.setString(timesKey, times)) {
        throw StateError('Could not save your recently viewed channels.');
      }
    });
    _pendingRecentLive = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _save() {
    final snapshot = <String, dynamic>{
      'channels': channels,
      'favorites': List<String>.of(favorites),
      'sourceName': sourceName,
      'lastRefresh': lastRefresh?.millisecondsSinceEpoch,
    };
    final savedAccount = account;
    notifyListeners();
    final operation = _pending.then((_) async {
      final payload = (snapshot['channels'] as List).length < 500
          ? _encodeCatalogue(snapshot)
          : await compute(_encodeCatalogue, snapshot);
      final store = _catalogueStore;
      if (store != null) {
        await store.write(payload);
        if (preferences.containsKey('library.v1') &&
            !await preferences.remove('library.v1')) {
          throw StateError('Could not finish moving the catalogue.');
        }
      } else if (!await preferences.setString('library.v1', payload)) {
        throw StateError('Could not save the library.');
      }
      // Favourite changes can finish while the catalogue encodes. Queue the
      // latest favourites so an older import cannot overwrite a newer star.
      await _saveFavorites(notify: false);
      final stored = savedAccount == null
          ? await preferences.remove('xtream.account')
          : await preferences.setString(
              'xtream.account',
              jsonEncode(savedAccount.toJson()),
            );
      if (!stored) throw StateError('Could not save the login.');
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}

Map<String, dynamic> _decodeCatalogue(String saved) {
  final json = jsonDecode(saved) as Map<String, dynamic>;
  json['channels'] = (json['channels'] as List)
      .map((item) => Channel.fromJson(Map<String, dynamic>.from(item as Map)))
      .where((channel) => networkUri(channel.url) != null)
      .toList();
  return json;
}

String _encodeCatalogue(Map<String, dynamic> snapshot) => jsonEncode({
  ...snapshot,
  'channels': [
    for (final channel in snapshot['channels'] as List<Channel>)
      channel.toJson(),
  ],
});

String _encodeEpisodeChannels(Map<String, List<Channel>> snapshot) =>
    jsonEncode({
      for (final entry in snapshot.entries)
        entry.key: [for (final episode in entry.value) episode.toJson()],
    });
