import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'channel.dart';
import 'library.dart';
import 'portable_key.dart';
import 'subtitle_preferences.dart';
import 'upcoming.dart';
import 'xtream_api.dart';

/// Carries a viewer's watch progress and favourites between the devices
/// signed in with the same Xtream username. See docs/user-sync-spec.md.
///
/// Every item is its own record, and the newest change to each wins, so two
/// devices with different histories end up with both. This device stays the
/// source of truth for itself: nothing here waits on the service, and a
/// change made offline is kept until it can be sent.
const syncServiceUrl = String.fromEnvironment(
  'SYNC_URL',
  defaultValue: 'https://wonderful-sand-01d18cf0f.8.azurestaticapps.net/api',
);

/// One synced item, as the service stores it.
class SyncRecord {
  const SyncRecord({
    required this.id,
    required this.type,
    required this.updatedAt,
    this.data,
    this.deleted = false,
  });

  /// `<type>:<portable key>`, for example `progress:movie:202`.
  final String id;
  final String type;

  /// When the change was made, in milliseconds since the epoch.
  final int updatedAt;
  final Map<String, dynamic>? data;

  /// Cleared or unstarred. The service keeps the record so that every
  /// device hears of it, but drops its data.
  final bool deleted;

  String get key => id.substring(type.length + 1);

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'updatedAt': updatedAt,
    'data': data,
    'deleted': deleted,
  };

  static SyncRecord? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final type = value['type'];
    final updatedAt = value['updatedAt'];
    final data = value['data'];
    if (id is! String || type is! String || updatedAt is! int) return null;
    if (!id.startsWith('$type:')) return null;
    return SyncRecord(
      id: id,
      type: type,
      updatedAt: updatedAt,
      data: data is Map ? Map<String, dynamic>.from(data) : null,
      deleted: value['deleted'] == true,
    );
  }
}

class SyncException implements Exception {
  const SyncException(
    this.message, {
    this.unauthorised = false,
    this.rejected = false,
  });

  /// Fit to show the viewer.
  final String message;

  /// The token or the password was turned down.
  final bool unauthorised;

  /// The service would not take what was sent, and never will: sending the
  /// same again cannot help.
  final bool rejected;

  @override
  String toString() => message;
}

class SyncToken {
  const SyncToken(this.token, this.expiresAt);
  final String token;
  final DateTime expiresAt;
}

class SyncPage {
  const SyncPage(this.changes, this.cursor, this.page);
  final List<SyncRecord> changes;

  /// The `since` to ask from next time.
  final int cursor;

  /// Set while there is more of this answer to fetch.
  final String? page;
}

/// The service's four calls.
class SyncApi {
  SyncApi(
    this.client, {
    String base = syncServiceUrl,
    this.timeout = const Duration(seconds: 30),
  }) : base = Uri.parse(base.endsWith('/') ? base : '$base/');

  final http.Client client;
  final Uri base;
  final Duration timeout;

  /// The most changes one push may carry.
  static const maxChanges = 500;

  Future<SyncToken> session(String username, String password) async => _token(
    await _call(
      'POST',
      'session',
      body: {'username': username, 'password': password},
    ),
  );

  /// Replaces the password the service checks, after the provider's changed.
  Future<SyncToken> changePassword(String token, String password) async =>
      _token(
        await _call(
          'POST',
          'session/password',
          token: token,
          body: {'password': password},
        ),
      );

  Future<SyncPage> pull(String token, int since, String? page) async {
    final json = await _call(
      'GET',
      'sync',
      token: token,
      query: {'since': '$since', 'page': ?page},
    );
    final changes = json['changes'];
    final cursor = json['cursor'];
    if (changes is! List || cursor is! int) {
      throw const SyncException('The sync service gave an unreadable answer.');
    }
    return SyncPage(
      changes.map(SyncRecord.fromJson).nonNulls.toList(),
      cursor,
      json['page'] as String?,
    );
  }

  Future<void> push(String token, List<SyncRecord> records) => _call(
    'POST',
    'sync',
    token: token,
    body: {
      'changes': [for (final record in records) record.toJson()],
    },
  );

  SyncToken _token(Map<String, dynamic> json) {
    final token = json['token'];
    final expiresAt = json['expiresAt'];
    if (token is! String || expiresAt is! int) {
      throw const SyncException('The sync service gave an unreadable answer.');
    }
    return SyncToken(token, DateTime.fromMillisecondsSinceEpoch(expiresAt));
  }

  Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    final uri = base.resolve(path).replace(queryParameters: query);
    final request = http.Request(method, uri)
      ..headers['content-type'] = 'application/json';
    if (token != null) request.headers['x-sync-token'] = token;
    if (body != null) request.body = jsonEncode(body);
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await client.send(request).timeout(timeout),
      ).timeout(timeout);
    } on TimeoutException {
      throw const SyncException('The sync service did not answer.');
    } on http.ClientException {
      throw const SyncException('The sync service could not be reached.');
    }
    if (response.statusCode == 401) {
      throw const SyncException('Sign in again.', unauthorised: true);
    }
    if (response.statusCode == 429) {
      throw const SyncException('Too many sign-in attempts. Try again later.');
    }
    if (response.statusCode == 400 || response.statusCode == 413) {
      throw SyncException(
        'The sync service turned down a change.',
        rejected: true,
      );
    }
    if (response.statusCode != 200) {
      throw SyncException('The sync service answered ${response.statusCode}.');
    }
    try {
      final json = jsonDecode(response.body);
      if (json is Map<String, dynamic>) return json;
    } on FormatException {
      // Answered below, as anything else unreadable is.
    }
    throw const SyncException('The sync service gave an unreadable answer.');
  }
}

/// The sync bookkeeping kept per user: kept apart from the library's own
/// keys, since none of it is history to hand to anyone.
const _tokenKey = 'sync.token.v1';
const _cursorKey = 'sync.cursor.v1';
const _seededKey = 'sync.seeded.v2';
const _outboxKey = 'sync.outbox.v1';

/// What follows the password in a synced record's path. It is pasted onto a
/// URL, so nothing that could climb out of the account's own folder passes.
final _safeFile = RegExp(r'^[A-Za-z0-9._:-]+(/[A-Za-z0-9._:-]+)*$');

/// Keeps a [Library]'s progress and favourites in step with the viewer's
/// other devices.
class LibrarySync extends ChangeNotifier
    with WidgetsBindingObserver
    implements SyncedChanges {
  LibrarySync(
    this.library, {
    required this.api,
    this.pushDelay = const Duration(seconds: 30),
    this.pullEvery = const Duration(minutes: 10),
    this.retryAfter = const Duration(minutes: 2),
    this.afterPlayback = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final Library library;
  final SyncApi api;

  /// How long changes gather before they are sent. Playback records its
  /// position every few seconds, and one push covers all of them.
  final Duration pushDelay;

  /// How often another device's changes are asked for while the app is open.
  /// A television app is left running for days, and opening it again is not
  /// the only time something worth knowing has happened elsewhere.
  final Duration pullEvery;
  final Duration retryAfter;

  /// How long after playback stops before syncing, so that the screen
  /// behind the player has drawn and settled first.
  final Duration afterPlayback;
  final DateTime Function() clock;

  bool _playing = false;
  Timer? _afterPlaybackTimer;

  /// Whether something is playing. Nothing is synced while it is: on a TV
  /// stick the remote has to be answered at once, and the one thing playback
  /// changes, progress, is sent as soon as it stops.
  bool get playing => _playing;
  set playing(bool value) {
    if (_playing == value) return;
    _playing = value;
    _afterPlaybackTimer?.cancel();
    _afterPlaybackTimer = value
        ? null
        : Timer(afterPlayback, () {
            _afterPlaybackTimer = null;
            unawaited(syncNow());
          });
  }

  /// What this device has pushed and not yet seen come back, by record id.
  /// A pull returns this device's own changes along with everyone else's,
  /// and taking them in again would only repeat what is already here.
  final Map<String, int> _echoes = {};

  /// When this device last finished a sync, this session.
  DateTime? lastSynced;

  /// What stopped the last sync, fit to show; null once one succeeds.
  String? problem;

  bool _syncing = false;
  bool get syncing => _syncing;

  /// Only an Xtream login has a user to sync for.
  bool get available => library.account != null;

  /// Changes made here and not yet sent, by record id, for [_outboxUser].
  /// Only the newest change to each record is kept: it is the only one the
  /// service would take.
  final Map<String, SyncRecord> _outbox = {};
  String? _outboxUser;
  String? _syncedUser;

  Timer? _pushTimer;
  Timer? _pullTimer;
  Timer? _retryTimer;
  bool _watchingLifecycle = false;
  bool _inBackground = false;
  Future<void>? _running;
  bool _again = false;

  /// Starts listening for changes, and syncs straight away.
  void start({bool watchLifecycle = true}) {
    library.syncedChanges = this;
    library.addListener(_libraryChanged);
    if (watchLifecycle) {
      _watchingLifecycle = true;
      WidgetsBinding.instance.addObserver(this);
    }
    _pullTimer = Timer.periodic(pullEvery, (_) {
      if (!_playing) unawaited(syncNow());
    });
    unawaited(syncNow());
  }

  @override
  void dispose() {
    _pushTimer?.cancel();
    _pullTimer?.cancel();
    _retryTimer?.cancel();
    _afterPlaybackTimer?.cancel();
    if (_watchingLifecycle) WidgetsBinding.instance.removeObserver(this);
    library.removeListener(_libraryChanged);
    if (identical(library.syncedChanges, this)) library.syncedChanges = null;
    super.dispose();
  }

  /// Coming back is when another device's changes are most likely to be
  /// waiting; going away is the last chance to send this one's. A plain
  /// observer rather than an [AppLifecycleListener], which asserts on the
  /// order states arrive in, and some hosts skip states.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (background == _inBackground) return;
    if (background || state == AppLifecycleState.resumed) {
      _inBackground = background;
      unawaited(syncNow());
    }
  }

  /// A different login is a different user, whose changes are fetched now.
  void _libraryChanged() {
    final user = library.account?.username;
    if (user != null && user != _syncedUser) unawaited(syncNow());
  }

  @override
  void progressChanged(String url, WatchProgress? progress, DateTime at) =>
      _queueFor(url, (stream) => _progressRecord(stream, progress, at));

  @override
  void favoriteChanged(String url, double? position, DateTime at) =>
      _queueFor(url, (stream) => _favoriteRecord(stream, position, at));

  @override
  void episodesChanged(String seriesUrl, List<Channel> episodes, DateTime at) {
    final user = library.account?.username;
    if (user == null) return;
    _queueFor(
      seriesUrl,
      (stream) => _episodesRecord(stream, episodes, user, at),
    );
  }

  @override
  void recentLiveChanged(String url, DateTime at, {required bool cleared}) =>
      _queueFor(
        url,
        (stream) => _recentLiveRecord(stream, at, cleared: cleared),
      );

  @override
  void upcomingChanged(
    UpcomingItem item,
    DateTime at, {
    required bool removed,
  }) {
    final user = library.account?.username;
    if (user != null) _queue(user, _upcomingRecord(item, at, removed: removed));
  }

  @override
  void dismissedChanged(String url, DateTime at) =>
      _queueFor(url, (stream) => _dismissedRecord(stream, at));

  @override
  void subtitlesChanged(
    String mediaKey,
    SubtitlePreferences value,
    DateTime at,
  ) => _queueFor(mediaKey, (stream) => _subtitlesRecord(stream, value, at));

  @override
  void settingChanged(String name, Object value, DateTime at) {
    final user = library.account?.username;
    if (user != null) _queue(user, _settingRecord(name, value, at));
  }

  /// Queues the record [build] makes of [url], a stream of the signed-in
  /// account. Anything else has nothing to be named by on another device.
  void _queueFor(String url, SyncRecord? Function(PortableStream) build) {
    final user = library.account?.username;
    if (user == null) return;
    final stream = portableStream(url, user);
    final record = stream == null ? null : build(stream);
    if (record != null) _queue(user, record);
  }

  /// Never zero, which the service refuses. What was recorded before it was
  /// stamped, or is only being sent because a device is syncing for the
  /// first time, goes as older than anything else: a change made on purpose,
  /// on any device, wins over it.
  static int _stamp(DateTime? at) =>
      math.max(at?.millisecondsSinceEpoch ?? 1, 1);

  /// Progress saved before it was stamped goes as older than anything that
  /// was, but ranked among itself by how far through it got. Two devices
  /// that both hold unstamped progress of one item keep the further of the
  /// two, so nothing watched on either becomes unwatched by syncing.
  static int _legacyStamp(WatchProgress progress) =>
      1 + (progress.fraction * _legacySpan).round();
  static const _legacySpan = 1000000;

  static SyncRecord _progressRecord(
    PortableStream stream,
    WatchProgress? progress,
    DateTime? at,
  ) => SyncRecord(
    id: 'progress:${stream.key}',
    type: 'progress',
    updatedAt: at == null && progress != null
        ? _legacyStamp(progress)
        : _stamp(at),
    deleted: progress == null,
    data: progress == null
        ? null
        : {
            'position': progress.position.inMilliseconds,
            'duration': progress.duration.inMilliseconds,
            'file': stream.file,
          },
  );

  static SyncRecord _favoriteRecord(
    PortableStream stream,
    double? position,
    DateTime? at,
  ) => SyncRecord(
    id: 'favorite:${stream.key}',
    type: 'favorite',
    updatedAt: _stamp(at),
    deleted: position == null,
    data: position == null ? null : {'position': position, 'file': stream.file},
  );

  /// What another device needs of an episode to place its series in In
  /// Progress and to pick the episode to watch next. Descriptions, cast and
  /// artwork are left to the provider, which gives them as the series is
  /// opened, and would make a long series too big to send.
  static const _episodeFacts = [
    'episode',
    'season',
    'episodeNumber',
    'released',
    'duration',
    'fps',
    'rating',
  ];

  static SyncRecord? _episodesRecord(
    PortableStream series,
    List<Channel> episodes,
    String user,
    DateTime? at,
  ) {
    final listed = <Map<String, dynamic>>[];
    for (final episode in episodes) {
      final stream = portableStream(episode.url, user);
      // A list with an episode that cannot be named would arrive short.
      if (stream == null) return null;
      listed.add({
        'name': episode.name,
        'file': stream.file,
        'group': episode.group,
        'streamId': episode.streamId,
        'metadata': {
          for (final fact in _episodeFacts) fact: ?episode.metadata[fact],
        },
      });
    }
    return SyncRecord(
      id: 'episodes:${series.key}',
      type: 'episodes',
      updatedAt: _stamp(at),
      data: {'file': series.file, 'episodes': listed},
    );
  }

  static SyncRecord _recentLiveRecord(
    PortableStream stream,
    DateTime? at, {
    required bool cleared,
  }) => SyncRecord(
    id: 'recentLive:${stream.key}',
    type: 'recentLive',
    updatedAt: _stamp(at),
    deleted: cleared,
    data: cleared ? null : {'file': stream.file},
  );

  static SyncRecord _upcomingRecord(
    UpcomingItem item,
    DateTime? at, {
    required bool removed,
  }) => SyncRecord(
    id: 'upcoming:${item.key}',
    type: 'upcoming',
    updatedAt: _stamp(at),
    deleted: removed,
    data: removed ? null : item.toJson(),
  );

  static SyncRecord _dismissedRecord(PortableStream stream, DateTime? at) =>
      SyncRecord(
        id: 'dismissed:${stream.key}',
        type: 'dismissed',
        updatedAt: _stamp(at),
        data: {'file': stream.file},
      );

  static SyncRecord _subtitlesRecord(
    PortableStream stream,
    SubtitlePreferences value,
    DateTime? at,
  ) => SyncRecord(
    id: 'subtitles:${stream.key}',
    type: 'subtitles',
    updatedAt: _stamp(at),
    data: {...value.toJson(), 'file': stream.file},
  );

  static SyncRecord _settingRecord(String name, Object value, DateTime? at) =>
      SyncRecord(
        id: 'setting:$name',
        type: 'setting',
        updatedAt: _stamp(at),
        data: {'value': value},
      );

  /// Well inside what the service stores of one record, so that one too big
  /// to be taken never holds up the push it would be part of.
  static const _maxRecordChars = 400 * 1024;

  /// Well inside what the service takes in one request.
  static const _maxBatchChars = 2 * 1024 * 1024;

  static int _size(SyncRecord record) => jsonEncode(record.toJson()).length;

  void _queue(String user, SyncRecord record) {
    if (_size(record) > _maxRecordChars) return;
    _useOutbox(user);
    _outbox[record.id] = record;
    _saveOutbox(user);
    _pushTimer ??= Timer(pushDelay, () {
      _pushTimer = null;
      // Sent as playback stops, if it is under way.
      if (!_playing) unawaited(syncNow());
    });
  }

  void _useOutbox(String user) {
    if (_outboxUser == user) return;
    _outboxUser = user;
    _outbox.clear();
    final saved = library.preferences.getString(
      Library.userKey(user, _outboxKey),
    );
    if (saved == null) return;
    try {
      for (final value in jsonDecode(saved) as List) {
        final record = SyncRecord.fromJson(value);
        if (record != null) _outbox[record.id] = record;
      }
    } catch (_) {
      // An unreadable outbox costs changes that were also kept locally,
      // and that the next first sync of a device sends anyway.
    }
  }

  void _saveOutbox(String user) {
    unawaited(
      library.preferences
          .setString(
            Library.userKey(user, _outboxKey),
            jsonEncode([for (final record in _outbox.values) record.toJson()]),
          )
          .catchError((Object _) => false),
    );
  }

  /// Sends what has changed here, then takes what changed elsewhere. A call
  /// while one is running waits for it, and another follows straight after,
  /// so nothing asked for in the meantime is missed.
  Future<void> syncNow() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final next = _run().whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        unawaited(syncNow());
      }
    });
    _running = next;
    return next;
  }

  /// Settles once no sync is running or about to run again.
  @visibleForTesting
  Future<void> settle() async {
    for (var running = _running; running != null; running = _running) {
      await running;
    }
  }

  Future<void> _run() async {
    final account = library.account;
    if (account == null) return;
    final user = account.username;
    _syncedUser = user;
    _useOutbox(user);
    _pushTimer?.cancel();
    _pushTimer = null;
    _syncing = true;
    notifyListeners();
    try {
      await _withToken(account, (token) async {
        if (library.preferences.getBool(Library.userKey(user, _seededKey)) !=
            true) {
          await _seed(token, account);
        }
        await _push(token, user);
        await _pull(token, account);
      });
      lastSynced = clock();
      problem = null;
      _retryTimer?.cancel();
      _retryTimer = null;
    } on _UserChanged {
      // Another login took over part-way; its own sync follows.
    } on SyncException catch (error) {
      problem = error.message;
      _retryTimer ??= Timer(retryAfter, () {
        _retryTimer = null;
        unawaited(syncNow());
      });
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  void _check(String user) {
    if (library.account?.username != user) throw const _UserChanged();
  }

  /// Runs [action] with a token, signing in again once if it is turned down.
  Future<void> _withToken(
    XtreamAccount account,
    Future<void> Function(String token) action,
  ) async {
    try {
      await action(await _token(account));
    } on SyncException catch (error) {
      if (!error.unauthorised) rethrow;
      await library.preferences.remove(
        Library.userKey(account.username, _tokenKey),
      );
      await action(await _token(account));
    }
  }

  /// Tells which password a token was issued under without keeping a second
  /// copy of it.
  static String _passwordTag(XtreamAccount account) => sha256
      .convert(utf8.encode('${account.username}\n${account.password}'))
      .toString();

  Future<String> _token(XtreamAccount account) async {
    final key = Library.userKey(account.username, _tokenKey);
    final tag = _passwordTag(account);
    final saved = _readToken(key);
    // A day's grace, so a token cannot run out between here and the call.
    if (saved != null &&
        saved.$1.expiresAt.isAfter(clock().add(const Duration(days: 1)))) {
      if (saved.$2 == tag) return saved.$1.token;
      // The provider's password changed since this device signed in: the
      // token it still holds is what lets it tell the service so.
      try {
        final renewed = await api.changePassword(
          saved.$1.token,
          account.password,
        );
        await _saveToken(key, renewed, tag);
        return renewed.token;
      } on SyncException catch (error) {
        if (!error.unauthorised) rethrow;
      }
    }
    _check(account.username);
    try {
      final issued = await api.session(account.username, account.password);
      await _saveToken(key, issued, tag);
      return issued.token;
    } on SyncException catch (error) {
      if (!error.unauthorised) rethrow;
      throw const SyncException(
        'The sync service knows this login by a different password. Sign in '
        'again on a device that is still syncing to update it.',
      );
    }
  }

  (SyncToken, String)? _readToken(String key) {
    final saved = library.preferences.getString(key);
    if (saved == null) return null;
    try {
      final json = jsonDecode(saved) as Map<String, dynamic>;
      return (
        SyncToken(
          json['token'] as String,
          DateTime.fromMillisecondsSinceEpoch(json['expiresAt'] as int),
        ),
        json['tag'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveToken(String key, SyncToken token, String tag) =>
      library.preferences.setString(
        key,
        jsonEncode({
          'token': token.token,
          'expiresAt': token.expiresAt.millisecondsSinceEpoch,
          'tag': tag,
        }),
      );

  /// A device's first sync for a user sends everything it holds, so two
  /// devices used apart end up with both histories rather than one.
  Future<void> _seed(String token, XtreamAccount account) async {
    final user = account.username;
    PortableStream? named(String url) => portableStream(url, user);
    final records = <SyncRecord?>[
      for (final MapEntry(key: url, value: progress)
          in library.allProgress.entries)
        if (named(url) case final stream?)
          _progressRecord(stream, progress, progress.at),
      for (final MapEntry(key: url, value: position)
          in library.favoritePositions.entries)
        if (named(url) case final stream?)
          _favoriteRecord(stream, position, null),
      for (final MapEntry(key: seriesUrl, value: episodes)
          in library.allSeriesEpisodes.entries)
        if (named(seriesUrl) case final stream?)
          _episodesRecord(stream, episodes, user, null),
      for (final (url, at) in library.recentLiveViews)
        if (named(url) case final stream?)
          _recentLiveRecord(stream, at, cleared: false),
      for (final item in library.upcoming)
        _upcomingRecord(item, null, removed: false),
      for (final url in library.notInterested)
        if (named(url) case final stream?) _dismissedRecord(stream, null),
      for (final MapEntry(key: mediaKey, value: value)
          in library.allSubtitlePreferences.entries)
        if (named(mediaKey) case final stream?)
          _subtitlesRecord(stream, value, null),
      for (final MapEntry(key: name, value: value)
          in library.chosenSettings.entries)
        _settingRecord(name, value, null),
    ];
    await _send(token, user, [
      for (final record in records)
        if (record != null && _size(record) <= _maxRecordChars) record,
    ]);
    await library.preferences.setBool(Library.userKey(user, _seededKey), true);
  }

  Future<void> _push(String token, String user) => _send(
    token,
    user,
    // What is waiting now; anything queued while this sends waits for the
    // next push rather than keeping this one going.
    _outbox.values.toList(),
    sent: (batch) {
      for (final record in batch) {
        // A newer change to the same record, made while this was sending,
        // stays to be sent.
        if (identical(_outbox[record.id], record)) _outbox.remove(record.id);
      }
      _saveOutbox(user);
    },
  );

  /// Sends [records] in as few pushes as the service's limits allow, by
  /// count and by size: a first sync's episode lists can be large.
  Future<void> _send(
    String token,
    String user,
    List<SyncRecord> records, {
    void Function(List<SyncRecord> batch)? sent,
  }) async {
    var batch = <SyncRecord>[];
    var size = 0;
    Future<void> flush() async {
      if (batch.isEmpty) return;
      final sending = batch;
      batch = [];
      size = 0;
      await _pushAccepted(token, user, sending);
      for (final record in sending) {
        _echoes[record.id] = record.updatedAt;
      }
      sent?.call(sending);
    }

    for (final record in records) {
      final length = _size(record);
      if (batch.length >= SyncApi.maxChanges ||
          (batch.isNotEmpty && size + length > _maxBatchChars)) {
        await flush();
      }
      batch.add(record);
      size += length;
    }
    await flush();
  }

  /// Pushes [records], leaving out any the service turns down. One record it
  /// will never take must not hold every other change back for good, so a
  /// refused push is split in two and each half tried again, until what is
  /// left is that one record, which is dropped.
  Future<void> _pushAccepted(
    String token,
    String user,
    List<SyncRecord> records,
  ) async {
    try {
      await api.push(token, records);
    } on SyncException catch (error) {
      if (!error.rejected) rethrow;
      _check(user);
      if (records.length == 1) return;
      final half = records.length ~/ 2;
      await _pushAccepted(token, user, records.sublist(0, half));
      await _pushAccepted(token, user, records.sublist(half));
    }
    _check(user);
  }

  Future<void> _pull(String token, XtreamAccount account) async {
    final user = account.username;
    final cursorKey = Library.userKey(user, _cursorKey);
    final since = library.preferences.getInt(cursorKey) ?? 0;
    var cursor = since;
    String? page;
    final records = <SyncRecord>[];
    do {
      final result = await api.pull(token, since, page);
      _check(user);
      records.addAll(result.changes);
      cursor = math.max(cursor, result.cursor);
      page = result.page;
    } while (page != null);
    await _apply(records, account);
    await library.preferences.setInt(cursorKey, cursor);
    // Everything pushed before this pull has come back in it.
    _echoes.clear();
  }

  Future<void> _apply(List<SyncRecord> records, XtreamAccount account) async {
    // Whatever is already recorded here keeps its own URL. One recorded
    // under an older server address or password would otherwise come back
    // as a second copy of itself, beside the original, rather than as the
    // same item. A cleared record arrives without its data, and is found
    // here too: only something recorded here can be cleared.
    //
    // Each kind of record is matched against what is recorded of that kind,
    // since one stream can be recorded under one address for its progress
    // and another for its subtitles.
    Iterable<String> episodeUrls() => [
      for (final episodes in library.allSeriesEpisodes.values)
        for (final episode in episodes) episode.url,
    ];
    final sources = <String, Iterable<String> Function()>{
      // An episode's progress matches the episode lists, where it has none.
      'progress': () => [...episodeUrls(), ...library.allProgress.keys],
      'favorite': () => library.favorites,
      'episodes': () => library.allSeriesEpisodes.keys,
      'episode': () => [...library.allProgress.keys, ...episodeUrls()],
      'recentLive': () => [for (final (url, _) in library.recentLiveViews) url],
      'dismissed': () => library.notInterested,
      'subtitles': () => library.allSubtitlePreferences.keys,
    };
    final indexes = <String, Map<String, String>>{};
    String? localUrl(String type, String key) {
      final source = sources[type];
      if (source == null) return null;
      return indexes.putIfAbsent(type, () {
        // Later sources win, so each kind's own records come last.
        final urls = <String, String>{};
        for (final url in source()) {
          final local = portableKey(url, account.username);
          if (local != null) urls[local] = url;
        }
        return urls;
      })[key];
    }

    /// An episode's [url], built for this device's login, or the URL this
    /// device already lists or has progress for the same episode under.
    String resolve(String url) {
      final key = portableKey(url, account.username);
      return (key == null ? null : localUrl('episode', key)) ?? url;
    }

    final progress = <String, (WatchProgress?, DateTime)>{};
    final favorites = <String, double?>{};
    final episodes = <String, List<Channel>>{};
    final viewed = <String, DateTime>{};
    final cleared = <String, DateTime>{};
    final upcomingAdded = <UpcomingItem>[];
    final upcomingRemoved = <String>{};
    final dismissed = <String>[];
    final subtitles = <String, SubtitlePreferences>{};
    final settings = <String, Object?>{};
    for (final record in records) {
      if (_echoes[record.id] == record.updatedAt) continue;
      // A change made here and not yet sent is newer than one being taken.
      final waiting = _outbox[record.id];
      if (waiting != null && waiting.updatedAt >= record.updatedAt) continue;
      final key = record.key;
      final at = DateTime.fromMillisecondsSinceEpoch(record.updatedAt);
      String? url() {
        final local = localUrl(record.type, key);
        if (local != null) return local;
        final file = record.data?['file'];
        final folder = PortableStream.folderFor(key);
        return file is String && _safeFile.hasMatch(file) && folder != null
            ? PortableStream(
                key: key,
                folder: folder,
                file: file,
              ).urlFor(account)
            : null;
      }

      switch (record.type) {
        case 'upcoming':
          if (record.deleted) {
            upcomingRemoved.add(key);
          } else if (UpcomingItem.fromJson(record.data) case final item?) {
            upcomingAdded.add(item);
          }
        case 'setting':
          if (!record.deleted) settings[key] = record.data?['value'];
        case 'progress':
          if (url() case final url?) {
            if (record.deleted) {
              progress[url] = (null, at);
            } else if (_readProgress(record.data, at) case final value?) {
              // Both unstamped: the further through wins, here as on the
              // service, so a film watched here is never made unwatched.
              final local = library.progressFor(url);
              if (local != null &&
                  local.at == null &&
                  record.updatedAt <= 1 + _legacySpan &&
                  local.fraction >= value.fraction) {
                continue;
              }
              progress[url] = (value, at);
            }
          }
        case 'favorite':
          final position = record.data?['position'];
          if (url() case final url?) {
            if (record.deleted) {
              favorites[url] = null;
            } else if (position is num && position.isFinite) {
              favorites[url] = position.toDouble();
            }
          }
        case 'episodes':
          if ((url(), _readEpisodes(record.data, account, resolve)) case (
            final url?,
            final list?,
          )) {
            episodes[url] = list;
          }
        case 'recentLive':
          if (url() case final url?) {
            (record.deleted ? cleared : viewed)[url] = at;
          }
        case 'dismissed':
          if (url() case final url? when !record.deleted) dismissed.add(url);
        case 'subtitles':
          if ((url(), SubtitlePreferences.fromJson(record.data)) case (
            final url?,
            final value?,
          )) {
            subtitles[url] = value;
          }
      }
    }
    // Episodes first: In Progress needs a series' episodes to place the
    // progress that arrives for them.
    await library.applySyncedEpisodes(episodes);
    await library.applySyncedProgress(progress);
    await library.applySyncedFavorites(favorites);
    await library.applySyncedRecentLive(viewed: viewed, cleared: cleared);
    await library.applySyncedUpcoming(
      added: upcomingAdded,
      removed: upcomingRemoved,
    );
    await library.applySyncedDismissed(dismissed);
    await library.applySyncedSubtitles(subtitles);
    await library.applySyncedSettings(settings);
  }

  static WatchProgress? _readProgress(Map<String, dynamic>? data, DateTime at) {
    final position = data?['position'];
    final duration = data?['duration'];
    if (position is! int || duration is! int || duration <= 0) return null;
    return WatchProgress(
      position: Duration(milliseconds: position.clamp(0, duration)),
      duration: Duration(milliseconds: duration),
      at: at,
    );
  }

  /// A series' episodes as another device listed them, with their URLs
  /// rebuilt for this device's login. Null where any of them is unreadable,
  /// rather than a list with gaps in it.
  static List<Channel>? _readEpisodes(
    Map<String, dynamic>? data,
    XtreamAccount account,
    String Function(String url) resolve,
  ) {
    final listed = data?['episodes'];
    if (listed is! List) return null;
    final root = xtreamStreamRoot(account, 'series');
    final episodes = <Channel>[];
    for (final value in listed) {
      if (value is! Map) return null;
      final name = value['name'];
      final file = value['file'];
      if (name is! String || file is! String || !_safeFile.hasMatch(file)) {
        return null;
      }
      final group = value['group'];
      final streamId = value['streamId'];
      final metadata = value['metadata'];
      episodes.add(
        Channel(
          name: name,
          url: resolve('$root$file'),
          group: group is String ? group : 'Episodes',
          kind: MediaKind.movie,
          streamId: streamId is String ? streamId : null,
          metadata: {
            if (metadata is Map)
              for (final MapEntry(:key, :value) in metadata.entries)
                if (key is String && value is String) key: value,
          },
        ),
      );
    }
    return episodes;
  }
}

class _UserChanged implements Exception {
  const _UserChanged();
}
