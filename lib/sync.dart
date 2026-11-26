import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'library.dart';
import 'portable_key.dart';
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
  const SyncException(this.message, {this.unauthorised = false});

  /// Fit to show the viewer.
  final String message;

  /// The token or the password was turned down.
  final bool unauthorised;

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
const _seededKey = 'sync.seeded.v1';
const _outboxKey = 'sync.outbox.v1';

/// What follows the password in a synced record's path. It is pasted onto a
/// URL, so nothing that could climb out of the account's own folder passes.
final _safeFile = RegExp(r'^[A-Za-z0-9._:-]+(/[A-Za-z0-9._:-]+)*$');

/// Keeps a [Library]'s progress and favourites in step with the viewer's
/// other devices.
class LibrarySync extends ChangeNotifier implements SyncedChanges {
  LibrarySync(
    this.library, {
    required this.api,
    this.pushDelay = const Duration(seconds: 30),
    this.pullEvery = const Duration(minutes: 10),
    this.retryAfter = const Duration(minutes: 2),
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
  final DateTime Function() clock;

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
  AppLifecycleListener? _lifecycle;
  Future<void>? _running;
  bool _again = false;

  /// Starts listening for changes, and syncs straight away.
  void start({bool watchLifecycle = true}) {
    library.syncedChanges = this;
    library.addListener(_libraryChanged);
    if (watchLifecycle) {
      // Coming back is when another device's changes are most likely to be
      // waiting; going away is the last chance to send this one's.
      _lifecycle = AppLifecycleListener(
        onResume: () => unawaited(syncNow()),
        onHide: () => unawaited(syncNow()),
      );
    }
    _pullTimer = Timer.periodic(pullEvery, (_) => unawaited(syncNow()));
    unawaited(syncNow());
  }

  @override
  void dispose() {
    _pushTimer?.cancel();
    _pullTimer?.cancel();
    _retryTimer?.cancel();
    _lifecycle?.dispose();
    library.removeListener(_libraryChanged);
    if (identical(library.syncedChanges, this)) library.syncedChanges = null;
    super.dispose();
  }

  /// A different login is a different user, whose changes are fetched now.
  void _libraryChanged() {
    final user = library.account?.username;
    if (user != null && user != _syncedUser) unawaited(syncNow());
  }

  @override
  void progressChanged(String url, WatchProgress? progress, DateTime at) {
    final account = library.account;
    final stream = account == null
        ? null
        : portableStream(url, account.username);
    if (account == null || stream == null) return;
    _queue(account.username, _progressRecord(stream, progress, at));
  }

  @override
  void favoriteChanged(String url, double? position, DateTime at) {
    final account = library.account;
    final stream = account == null
        ? null
        : portableStream(url, account.username);
    if (account == null || stream == null) return;
    _queue(account.username, _favoriteRecord(stream, position, at));
  }

  static SyncRecord _progressRecord(
    PortableStream stream,
    WatchProgress? progress,
    DateTime at,
  ) => SyncRecord(
    id: 'progress:${stream.key}',
    type: 'progress',
    // Never zero, which the service refuses: progress saved before it was
    // stamped goes as older than anything that was.
    updatedAt: math.max(at.millisecondsSinceEpoch, 1),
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
    DateTime at,
  ) => SyncRecord(
    id: 'favorite:${stream.key}',
    type: 'favorite',
    updatedAt: at.millisecondsSinceEpoch,
    deleted: position == null,
    data: position == null ? null : {'position': position, 'file': stream.file},
  );

  void _queue(String user, SyncRecord record) {
    _useOutbox(user);
    _outbox[record.id] = record;
    _saveOutbox(user);
    _pushTimer ??= Timer(pushDelay, () {
      _pushTimer = null;
      unawaited(syncNow());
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
    final now = clock();
    final records = <SyncRecord>[
      for (final MapEntry(key: url, value: progress)
          in library.allProgress.entries)
        if (portableStream(url, user) case final stream?)
          _progressRecord(stream, progress, progress.at ?? DateTime(0)),
      for (final MapEntry(key: url, value: position)
          in library.favoritePositions.entries)
        if (portableStream(url, user) case final stream?)
          _favoriteRecord(stream, position, now),
    ];
    for (var start = 0; start < records.length; start += SyncApi.maxChanges) {
      await api.push(
        token,
        records.sublist(
          start,
          math.min(start + SyncApi.maxChanges, records.length),
        ),
      );
      _check(user);
    }
    await library.preferences.setBool(Library.userKey(user, _seededKey), true);
  }

  Future<void> _push(String token, String user) async {
    // What is waiting now; anything queued while this sends waits for the
    // next push rather than keeping this one going.
    final waiting = _outbox.values.toList();
    for (var start = 0; start < waiting.length; start += SyncApi.maxChanges) {
      final batch = waiting.sublist(
        start,
        math.min(start + SyncApi.maxChanges, waiting.length),
      );
      await api.push(token, batch);
      for (final record in batch) {
        // A newer change to the same record, made while this was sending,
        // stays to be sent.
        if (identical(_outbox[record.id], record)) _outbox.remove(record.id);
      }
      _saveOutbox(user);
      _check(user);
    }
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
  }

  Future<void> _apply(List<SyncRecord> records, XtreamAccount account) async {
    Map<String, String>? localUrls;
    // A cleared record arrives without its data, so its URL is found among
    // what is recorded here; only something recorded here can be cleared.
    String? localUrl(String key) {
      var urls = localUrls;
      if (urls == null) {
        urls = localUrls = {};
        for (final url in [...library.allProgress.keys, ...library.favorites]) {
          final local = portableKey(url, account.username);
          if (local != null) urls[local] = url;
        }
      }
      return urls[key];
    }

    final progress = <String, (WatchProgress?, DateTime)>{};
    final favorites = <String, double?>{};
    for (final record in records) {
      // A change made here and not yet sent is newer than one being taken.
      final waiting = _outbox[record.id];
      if (waiting != null && waiting.updatedAt >= record.updatedAt) continue;
      final key = record.key;
      final file = record.data?['file'];
      final folder = PortableStream.folderFor(key);
      final url = file is String && _safeFile.hasMatch(file) && folder != null
          ? PortableStream(key: key, folder: folder, file: file).urlFor(account)
          : localUrl(key);
      if (url == null) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(record.updatedAt);
      switch (record.type) {
        case 'progress':
          if (record.deleted) {
            progress[url] = (null, at);
          } else if (_readProgress(record.data, at) case final value?) {
            progress[url] = (value, at);
          }
        case 'favorite':
          final position = record.data?['position'];
          if (record.deleted) {
            favorites[url] = null;
          } else if (position is num && position.isFinite) {
            favorites[url] = position.toDouble();
          }
      }
    }
    await library.applySyncedProgress(progress);
    await library.applySyncedFavorites(favorites);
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
}

class _UserChanged implements Exception {
  const _UserChanged();
}
