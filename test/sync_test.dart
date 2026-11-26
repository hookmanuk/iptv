import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/sync.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The sync service's rules, held in memory: a password registered on first
/// contact, and the newest change to each record kept.
class FakeSyncServer {
  final passwords = <String, String>{};
  final records = <String, Map<String, Map<String, dynamic>>>{};
  final calls = <String>[];
  bool offline = false;
  var _clock = 1000;
  var _tokens = 0;
  final _tokenUsers = <String, String>{};

  late final client = MockClient(_handle);

  /// Stores [record] as if another device had pushed it.
  void put(String user, Map<String, dynamic> record) =>
      (records[user] ??= {})[record['id'] as String] = {
        ...record,
        '_ts': ++_clock,
      };

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/', '');
    calls.add('${request.method} $path');
    if (offline) throw http.ClientException('offline');
    final body = request.body.isEmpty ? null : jsonDecode(request.body);
    String? user() => _tokenUsers[request.headers['x-sync-token']];
    switch ((request.method, path)) {
      case ('POST', 'session'):
        final name = body['username'] as String;
        final password = passwords.putIfAbsent(name, () => body['password']);
        if (password != body['password']) return _json(401, {});
        return _issue(name);
      case ('POST', 'session/password'):
        final name = user();
        if (name == null) return _json(401, {});
        passwords[name] = body['password'] as String;
        return _issue(name);
      case ('POST', 'sync'):
        final name = user();
        if (name == null) return _json(401, {});
        final stored = records[name] ??= {};
        for (final change in body['changes'] as List) {
          final id = change['id'] as String;
          final current = stored[id];
          if (current != null &&
              (current['updatedAt'] as int) >= (change['updatedAt'] as int)) {
            continue;
          }
          stored[id] = {
            ...Map<String, dynamic>.from(change as Map),
            if (change['deleted'] == true) 'data': null,
            '_ts': ++_clock,
          };
        }
        return _json(200, {'stored': 0, 'stale': 0});
      case ('GET', 'sync'):
        final name = user();
        if (name == null) return _json(401, {});
        final since = int.parse(request.url.queryParameters['since'] ?? '0');
        final changes = <Map<String, dynamic>>[
          for (final record in of(name).values)
            if ((record['_ts'] as int) >= since) record,
        ];
        var cursor = since;
        for (final record in changes) {
          final ts = record['_ts'] as int;
          if (ts > cursor) cursor = ts;
        }
        return _json(200, {
          'changes': [
            for (final record in changes)
              {
                for (final e in record.entries)
                  if (e.key != '_ts') e.key: e.value,
              },
          ],
          'cursor': cursor,
          'page': null,
        });
    }
    return _json(404, {});
  }

  http.Response _issue(String name) {
    final token = 'token-${++_tokens}';
    _tokenUsers[token] = name;
    return _json(200, {
      'token': token,
      'expiresAt': DateTime.now()
          .add(const Duration(days: 90))
          .millisecondsSinceEpoch,
    });
  }

  /// Revokes every token, as a new token secret on the service would.
  void forgetTokens() => _tokenUsers.clear();

  static http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status);

  /// The records stored for [user], by id.
  Map<String, Map<String, dynamic>> of(String user) => records[user] ?? {};
}

void main() {
  const alice = XtreamAccount(
    server: 'https://example.com/',
    username: 'alice',
    password: 'secret',
  );
  String url(String folder, String file) =>
      '${xtreamStreamRoot(alice, folder)}$file';
  final news = Channel(name: 'News', url: url('live', '101.ts'));
  final sport = Channel(name: 'Sport', url: url('live', '102.ts'));
  final drama = Channel(name: 'Drama', url: url('live', '103.ts'));
  final film = Channel(
    name: 'Film',
    url: url('movie', '202.mkv'),
    kind: MediaKind.movie,
  );
  final catalogue = [news, sport, drama, film];
  const minute = Duration(minutes: 1);
  const hour = Duration(hours: 1);

  late FakeSyncServer server;
  late Library library;
  late LibrarySync sync;

  Future<void> setUp0({Future<void> Function(Library library)? before}) async {
    SharedPreferences.setMockInitialValues({});
    server = FakeSyncServer();
    library = Library(await SharedPreferences.getInstance());
    await library.replace(catalogue, 'example.com', account: alice);
    await before?.call(library);
    sync = LibrarySync(
      library,
      api: SyncApi(server.client, base: 'https://sync.example.com/api'),
      // Long enough never to fire on its own during a test.
      pushDelay: const Duration(hours: 1),
      pullEvery: const Duration(hours: 1),
      retryAfter: const Duration(hours: 1),
    )..start(watchLifecycle: false);
    await sync.settle();
  }

  tearDown(() => sync.dispose());

  test('a first sync sends what this device holds, named portably', () async {
    await setUp0(
      before: (library) async {
        await library.recordProgress(film.url, minute * 10, hour);
        await library.toggleFavorite(news);
        await library.toggleFavorite(sport);
      },
    );
    final stored = server.of('alice');
    expect(stored.keys, {
      'progress:movie:202',
      'favorite:live:101',
      'favorite:live:102',
    });
    expect(stored['progress:movie:202']!['data'], {
      'position': 600000,
      'duration': 3600000,
      'file': '202.mkv',
    });
    expect(
      (stored['favorite:live:101']!['data']['position'] as num) <
          (stored['favorite:live:102']!['data']['position'] as num),
      isTrue,
    );
    // Nothing sent names the server or carries the password.
    final sent = jsonEncode(stored);
    expect(sent, isNot(contains('secret')));
    expect(sent, isNot(contains('example.com')));
    expect(sync.problem, isNull);
    expect(sync.lastSynced, isNotNull);
  });

  test('another device\'s progress and favourites arrive', () async {
    await setUp0();
    final at = DateTime.now().millisecondsSinceEpoch;
    server
      ..put('alice', {
        'id': 'progress:movie:202',
        'type': 'progress',
        'updatedAt': at,
        'data': {'position': 1200000, 'duration': 3600000, 'file': '202.mkv'},
        'deleted': false,
      })
      // An episode of a series never opened here still finds its URL.
      ..put('alice', {
        'id': 'progress:episode:909',
        'type': 'progress',
        'updatedAt': at,
        'data': {'position': 60000, 'duration': 1800000, 'file': '909.mp4'},
        'deleted': false,
      })
      ..put('alice', {
        'id': 'favorite:live:103',
        'type': 'favorite',
        'updatedAt': at,
        'data': {'position': 2.0, 'file': '103.ts'},
        'deleted': false,
      })
      ..put('alice', {
        'id': 'favorite:live:102',
        'type': 'favorite',
        'updatedAt': at,
        'data': {'position': 1.0, 'file': '102.ts'},
        'deleted': false,
      });
    await sync.syncNow();
    expect(library.progressFor(film.url)!.position, minute * 20);
    expect(library.progressFor(url('series', '909.mp4'))!.position, minute);
    expect(library.favorites, [sport.url, drama.url]);
  });

  test('changes made here gather into one push of the newest', () async {
    await setUp0();
    await library.recordProgress(film.url, minute, hour);
    await library.recordProgress(film.url, minute * 2, hour);
    await library.recordProgress(film.url, minute * 3, hour);
    await library.toggleFavorite(news);
    server.calls.clear();
    await sync.syncNow();
    expect(server.calls.where((call) => call == 'POST sync'), hasLength(1));
    expect(
      server.of('alice')['progress:movie:202']!['data']['position'],
      180000,
    );
    expect(server.of('alice'), contains('favorite:live:101'));
  });

  test('what was cleared on another device is cleared here', () async {
    await setUp0(
      before: (library) async {
        await library.recordProgress(film.url, minute * 10, hour);
        await library.toggleFavorite(news);
      },
    );
    final later = DateTime.now().add(minute).millisecondsSinceEpoch;
    // Cleared elsewhere: the service keeps the record, without its data.
    server
      ..put('alice', {
        'id': 'progress:movie:202',
        'type': 'progress',
        'updatedAt': later,
        'data': null,
        'deleted': true,
      })
      ..put('alice', {
        'id': 'favorite:live:101',
        'type': 'favorite',
        'updatedAt': later,
        'data': null,
        'deleted': true,
      });
    await sync.syncNow();
    expect(library.progressFor(film.url), isNull);
    expect(library.favorites, isEmpty);
  });

  test('clearing here reaches the service as a deletion', () async {
    await setUp0(
      before: (library) async {
        await library.recordProgress(film.url, minute * 10, hour);
        await library.toggleFavorite(news);
      },
    );
    await library.markUnwatched(film.url);
    await library.toggleFavorite(news);
    await sync.syncNow();
    expect(server.of('alice')['progress:movie:202']!['deleted'], isTrue);
    expect(server.of('alice')['favorite:live:101']!['deleted'], isTrue);
    expect(library.progressFor(film.url), isNull);
    expect(library.favorites, isEmpty);
  });

  test('an older change from elsewhere does not undo a newer one', () async {
    await setUp0(
      before: (library) async {
        await library.recordProgress(film.url, minute * 40, hour);
      },
    );
    server.put('alice', {
      'id': 'progress:movie:202',
      'type': 'progress',
      'updatedAt': DateTime.now().subtract(hour).millisecondsSinceEpoch,
      'data': {'position': 60000, 'duration': 3600000, 'file': '202.mkv'},
      'deleted': false,
    });
    await sync.syncNow();
    expect(library.progressFor(film.url)!.position, minute * 40);
  });

  test('a watch from elsewhere takes its place in time', () async {
    final episode = Channel(
      name: 'Episode',
      url: url('series', '909.mp4'),
      kind: MediaKind.movie,
    );
    await setUp0(
      before: (library) async {
        await library.recordProgress(episode.url, minute * 5, hour);
      },
    );
    // Watched elsewhere a day ago: older than the watch here, so it must not
    // jump ahead of it as though it had just happened.
    server.put('alice', {
      'id': 'progress:movie:202',
      'type': 'progress',
      'updatedAt': DateTime.now()
          .subtract(const Duration(days: 1))
          .millisecondsSinceEpoch,
      'data': {'position': 600000, 'duration': 3600000, 'file': '202.mkv'},
      'deleted': false,
    });
    await sync.syncNow();
    expect(library.allProgress.keys.toList(), [film.url, episode.url]);
  });

  test('moving a favourite sends only the one that moved', () async {
    await setUp0(
      before: (library) async {
        for (final channel in [news, sport, drama]) {
          await library.toggleFavorite(channel);
        }
      },
    );
    final before = {
      for (final entry in server.of('alice').entries)
        entry.key: entry.value['updatedAt'],
    };
    await library.moveFavorite(drama.url, news.url);
    await sync.syncNow();
    final changed = [
      for (final entry in server.of('alice').entries)
        if (entry.value['updatedAt'] != before[entry.key]) entry.key,
    ];
    expect(changed, ['favorite:live:103']);
    final positions = {
      for (final entry in server.of('alice').entries)
        entry.key: entry.value['data']['position'] as num,
    };
    expect(
      positions['favorite:live:103']! < positions['favorite:live:101']!,
      isTrue,
    );
    expect(library.favorites, [drama.url, news.url, sport.url]);
  });

  test('a change made offline is kept and sent later', () async {
    await setUp0();
    server.offline = true;
    await library.recordProgress(film.url, minute * 10, hour);
    await sync.syncNow();
    expect(sync.problem, isNotNull);
    expect(server.of('alice'), isNot(contains('progress:movie:202')));

    server.offline = false;
    await sync.syncNow();
    expect(sync.problem, isNull);
    expect(server.of('alice'), contains('progress:movie:202'));
  });

  test('the outbox survives a restart', () async {
    await setUp0();
    server.offline = true;
    await library.recordProgress(film.url, minute * 10, hour);
    await sync.syncNow();
    sync.dispose();

    server.offline = false;
    sync = LibrarySync(
      library,
      api: SyncApi(server.client, base: 'https://sync.example.com/api'),
      pushDelay: const Duration(hours: 1),
      pullEvery: const Duration(hours: 1),
      retryAfter: const Duration(hours: 1),
    )..start(watchLifecycle: false);
    await sync.settle();
    expect(server.of('alice'), contains('progress:movie:202'));
  });

  test('signs in once, and again only when turned down', () async {
    await setUp0();
    await sync.syncNow();
    expect(server.calls.where((call) => call == 'POST session'), hasLength(1));

    server.forgetTokens();
    await sync.syncNow();
    expect(server.calls.where((call) => call == 'POST session'), hasLength(2));
    expect(sync.problem, isNull);
  });

  test('a new provider password is passed on with the old token', () async {
    await setUp0();
    const renewed = XtreamAccount(
      server: 'https://example.com/',
      username: 'alice',
      password: 'changed',
    );
    await library.replace(catalogue, 'example.com', account: renewed);
    await sync.settle();
    await sync.syncNow();
    expect(server.calls, contains('POST session/password'));
    expect(server.passwords['alice'], 'changed');
    expect(sync.problem, isNull);
  });

  test('a wrong password is reported, not retried for ever', () async {
    SharedPreferences.setMockInitialValues({});
    server = FakeSyncServer()..passwords['alice'] = 'something else';
    library = Library(await SharedPreferences.getInstance());
    await library.replace(catalogue, 'example.com', account: alice);
    sync = LibrarySync(
      library,
      api: SyncApi(server.client, base: 'https://sync.example.com/api'),
      pushDelay: const Duration(hours: 1),
      pullEvery: const Duration(hours: 1),
      retryAfter: const Duration(hours: 1),
    )..start(watchLifecycle: false);
    await sync.settle();
    expect(sync.problem, contains('different password'));
  });

  test('a playlist has nothing to sync', () async {
    SharedPreferences.setMockInitialValues({});
    server = FakeSyncServer();
    library = Library(await SharedPreferences.getInstance());
    await library.replace(catalogue, 'Playlist');
    sync = LibrarySync(
      library,
      api: SyncApi(server.client, base: 'https://sync.example.com/api'),
    )..start(watchLifecycle: false);
    await library.recordProgress(film.url, minute, hour);
    await sync.syncNow();
    expect(sync.available, isFalse);
    expect(server.calls, isEmpty);
  });
}
