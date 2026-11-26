import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/preferences_backup.dart';
import 'package:iptv/subtitle_preferences.dart';
import 'package:iptv/sync.dart';
import 'package:iptv/upcoming.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_test.dart' show FakeSyncServer;

/// What 1.1.27 leaves behind, and that the first run of a syncing version
/// must keep, every item of it, on one device and on two.
void main() {
  const account = XtreamAccount(
    server: 'https://example.com/',
    username: 'alice',
    password: 'secret',
  );
  String url(String folder, String file) =>
      '${xtreamStreamRoot(account, folder)}$file';
  final news = Channel(name: 'News', url: url('live', '101.ts'));
  final sport = Channel(name: 'Sport', url: url('live', '102.ts'));
  final drama = Channel(name: 'Drama', url: url('live', '103.ts'));
  final film = Channel(
    name: 'Film',
    url: url('movie', '202.mkv'),
    kind: MediaKind.movie,
  );
  final other = Channel(
    name: 'Other film',
    url: url('movie', '203.mkv'),
    kind: MediaKind.movie,
  );
  final show = Channel(
    name: 'A Show',
    url: url('series', '303'),
    kind: MediaKind.series,
    seriesId: '303',
  );
  Channel episode(int number) => Channel(
    name: 'Episode $number',
    url: url('series', '${900 + number}.mp4'),
    group: 'Season 1',
    kind: MediaKind.movie,
    streamId: '${900 + number}',
    metadata: {
      'episode': 'true',
      'episodeNumber': '$number',
      'plot': 'What happens in episode $number.',
    },
  );
  const dune = UpcomingItem(tmdbId: 1, title: 'Dune', kind: MediaKind.movie);
  const hour = 3600000;

  Map<String, dynamic> progress(int position, {int duration = hour, int? at}) =>
      {'position': position, 'duration': duration, 'at': ?at};

  /// Exactly the keys and shapes 1.1.27 writes.
  Map<String, Object> releasedStore({
    Map<String, Map<String, dynamic>>? watched,
  }) => {
    'xtream.account': jsonEncode(account.toJson()),
    'library.v1': jsonEncode({
      'channels': [
        for (final channel in [news, sport, drama, film, other, show])
          channel.toJson(),
      ],
      'favorites': [news.url, sport.url],
      'sourceName': 'example.com',
      'lastRefresh': DateTime(2026, 11, 1).millisecondsSinceEpoch,
    }),
    'favorites.v1': jsonEncode([sport.url, news.url]),
    'progress.v1': jsonEncode(
      watched ??
          {
            // From before progress was stamped.
            film.url: progress(hour),
            episode(1).url: progress(1700000, duration: 1800000),
            other.url: progress(
              600000,
              at: DateTime(2026, 6, 1).millisecondsSinceEpoch,
            ),
          },
    ),
    'series.v1': jsonEncode({
      show.url: [episode(1).url, episode(2).url, episode(3).url],
    }),
    'series.channels.v1': jsonEncode({
      show.url: [
        for (final n in [1, 2, 3]) episode(n).toJson(),
      ],
    }),
    'recent.live.v1': jsonEncode([drama.url, news.url]),
    'upcoming.v1': jsonEncode([dune.toJson()]),
    'recommendations.dismissed.v1': jsonEncode([other.url]),
    'subtitles.v1': jsonEncode({
      film.url: const SubtitlePreferences(
        enabled: true,
        language: 'en',
        textScale: 1.3,
      ).toJson(),
    }),
    'settings.hideWatchedSeries': true,
    'settings.showEpisodePlots': true,
    'settings.cardFontSize': 'large',
  };

  /// Everything a viewer would notice going missing.
  Map<String, Object?> visible(Library library) => {
    'progress': {
      for (final MapEntry(:key, :value) in library.allProgress.entries)
        key: (value.position, value.duration),
    },
    'favorites': library.favorites,
    'episodes': library
        .knownEpisodesForSeries(show.url)
        ?.map((episode) => (episode.url, episode.metadata['plot']))
        .toList(),
    'watchCount': library.seriesWatchCount(show.url),
    'recent': library.recentlyViewedLive.map((channel) => channel.url).toList(),
    'upcoming': library.upcoming.map((item) => item.key).toList(),
    'dismissed': library.isNotInterested(other.url),
    'subtitles': library.subtitlePreferencesFor(film.url).toJson(),
    'hideWatchedSeries': library.hideWatchedSeries,
    'showEpisodePlots': library.showEpisodePlots,
    'cardFontSize': library.cardFontSize.name,
  };

  late FakeSyncServer server;

  /// Starts a device from [store], syncs it, and gives back its library and
  /// what it holds afterwards.
  Future<(Library, Map<String, Object>)> run(Map<String, Object> store) async {
    SharedPreferences.setMockInitialValues(store);
    final preferences = await SharedPreferences.getInstance();
    final library = Library(preferences);
    final sync = LibrarySync(
      library,
      api: SyncApi(server.client, base: 'https://sync.example.com/api'),
      pushDelay: const Duration(hours: 1),
      pullEvery: const Duration(hours: 1),
      retryAfter: const Duration(hours: 1),
    )..start(watchLifecycle: false);
    await sync.settle();
    await library.legacyAdoption;
    expect(sync.problem, isNull);
    sync.dispose();
    return (
      library,
      {for (final key in preferences.getKeys()) key: preferences.get(key)!},
    );
  }

  setUp(() => server = FakeSyncServer());

  test('upgrading keeps every item, and so does restarting after', () async {
    SharedPreferences.setMockInitialValues(releasedStore());
    final before = visible(Library(await SharedPreferences.getInstance()));

    final (upgraded, store) = await run(releasedStore());
    expect(visible(upgraded), before);

    final (restarted, _) = await run(store);
    expect(visible(restarted), before);
  });

  test('two upgraded devices end with both, and nothing less', () async {
    // The phone had the film half watched; the television finished it, and
    // watched a different episode — all before progress was stamped.
    final phone = releasedStore(
      watched: {
        film.url: progress(hour ~/ 2),
        episode(1).url: progress(1700000, duration: 1800000),
      },
    );
    final television = releasedStore(
      watched: {
        film.url: progress(hour),
        episode(2).url: progress(1750000, duration: 1800000),
      },
    );

    var (phoneLibrary, phoneStore) = await run(phone);
    final (televisionLibrary, _) = await run(television);
    (phoneLibrary, phoneStore) = await run(phoneStore);

    for (final library in [phoneLibrary, televisionLibrary]) {
      // Finished on one is finished on both.
      expect(library.isWatched(film.url), isTrue);
      expect(library.isWatched(episode(1).url), isTrue);
      expect(library.isWatched(episode(2).url), isTrue);
      expect(library.seriesWatchCount(show.url), (2, 3));
      // And every episode keeps its description.
      expect(
        library
            .knownEpisodesForSeries(show.url)!
            .map((episode) => episode.metadata['plot']),
        everyElement(isNotNull),
      );
    }
  });

  test('the device that synced first does not lose to the one after', () async {
    final phone = releasedStore(watched: {film.url: progress(hour)});
    final television = releasedStore(watched: {film.url: progress(hour ~/ 4)});
    final (phoneLibrary, phoneStore) = await run(phone);
    final (televisionLibrary, _) = await run(television);
    final (phoneAgain, _) = await run(phoneStore);
    expect(phoneLibrary.isWatched(film.url), isTrue);
    expect(televisionLibrary.isWatched(film.url), isTrue);
    expect(phoneAgain.isWatched(film.url), isTrue);
  });

  test('progress under an old server address is not doubled', () async {
    final moved = url('movie', '202.mkv')
        .replaceFirst('https://example.com/', 'http://old.example.com:8080/')
        .replaceFirst('/secret/', '/oldpass/');
    final (library, store) = await run(
      releasedStore(watched: {moved: progress(hour)}),
    );
    expect(
      library.allProgress.keys.toList(),
      [moved],
      reason: library.allProgress.keys.join(' | '),
    );
    final (again, _) = await run(store);
    expect(again.allProgress.keys.toList(), [moved]);
  });

  test(
    'an older episode list from another device does not shorten one',
    () async {
      final (library, _) = await run(releasedStore());
      server.put('alice', {
        'id': 'episodes:series:303',
        'type': 'episodes',
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'data': {
          'file': '303',
          'episodes': [
            {'name': 'Episode 1', 'file': '901.mp4'},
          ],
        },
        'deleted': false,
      });
      final (again, _) = await run({
        for (final key in library.preferences.getKeys())
          key: library.preferences.get(key)!,
      });
      expect(again.knownEpisodesForSeries(show.url), hasLength(3));
    },
  );

  test(
    'a history as large as the app keeps comes through whole',
    () async {
      // The most progress the app keeps, mostly from before it was stamped,
      // and the most series it remembers, each with full episode details.
      final watched = <String, Map<String, dynamic>>{
        for (var id = 1; id <= Library.maxProgressEntries; id++)
          url(id.isEven ? 'movie' : 'series', '${100000 + id}.mkv'): progress(
            (hour * (id % 10) / 10).round(),
            at: id % 3 == 0
                ? DateTime(
                    2026,
                    1,
                    1,
                  ).add(Duration(minutes: id)).millisecondsSinceEpoch
                : null,
          ),
      };
      final shows = [
        for (var id = 1; id <= Library.maxSeriesRemembered; id++)
          Channel(
            name: 'Show $id',
            url: url('series', '${5000 + id}'),
            kind: MediaKind.series,
            seriesId: '${5000 + id}',
          ),
      ];
      final favourites = [
        for (var id = 1; id <= 60; id++) url('live', '${700 + id}.ts'),
      ];
      final store = releasedStore(watched: watched)
        ..['favorites.v1'] = jsonEncode(favourites)
        ..['series.v1'] = jsonEncode({
          for (final show in shows)
            show.url: [
              for (var n = 1; n <= 40; n++)
                url(
                  'series',
                  '${show.seriesId}${n.toString().padLeft(3, '0')}.mkv',
                ),
            ],
        })
        ..['series.channels.v1'] = jsonEncode({
          for (final show in shows)
            show.url: [
              for (var n = 1; n <= 40; n++)
                Channel(
                  name: '$n. An episode of ${show.name}',
                  url: url(
                    'series',
                    '${show.seriesId}${n.toString().padLeft(3, '0')}.mkv',
                  ),
                  group: 'Season ${(n - 1) ~/ 10 + 1}',
                  kind: MediaKind.movie,
                  metadata: {
                    'episode': 'true',
                    'episodeNumber': '$n',
                    'released': '2025-01-01',
                    'plot': 'A long description of what happens. ' * 12,
                    'cast': 'Somebody, Somebody Else, Another One',
                  },
                ).toJson(),
            ],
        });
      SharedPreferences.setMockInitialValues(store);
      final raw = Library(await SharedPreferences.getInstance());
      final before = {
        'progress': {
          for (final MapEntry(:key, :value) in raw.allProgress.entries)
            key: (value.position, value.duration),
        },
        'order': raw.allProgress.keys.toList(),
        'favorites': raw.favorites,
        'series': {
          for (final MapEntry(:key, :value) in raw.allSeriesEpisodes.entries)
            key: [for (final e in value) (e.url, e.metadata['plot'])],
        },
      };
      expect((before['progress'] as Map).length, Library.maxProgressEntries);

      final (upgraded, upgradedStore) = await run(store);
      final (restarted, _) = await run(upgradedStore);
      for (final library in [upgraded, restarted]) {
        expect({
          'progress': {
            for (final MapEntry(:key, :value) in library.allProgress.entries)
              key: (value.position, value.duration),
          },
          'order': library.allProgress.keys.toList(),
          'favorites': library.favorites,
          'series': {
            for (final MapEntry(:key, :value)
                in library.allSeriesEpisodes.entries)
              key: [for (final e in value) (e.url, e.metadata['plot'])],
          },
        }, before);
      }
      // Everything reached the service, inside its limit on a request.
      final stored = server.of('alice');
      expect(
        stored.keys.where((id) => id.startsWith('progress:')),
        hasLength(Library.maxProgressEntries),
      );
      expect(
        stored.keys.where((id) => id.startsWith('episodes:')),
        hasLength(Library.maxSeriesRemembered),
      );
      expect(server.largestBody, lessThan(4 * 1024 * 1024));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  group('the backup', () {
    late Directory directory;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('iptv-backup-test');
    });
    tearDown(() => directory.delete(recursive: true));

    test('holds everything from before, and is never replaced', () async {
      SharedPreferences.setMockInitialValues(releasedStore());
      final preferences = await SharedPreferences.getInstance();
      final file = (await backUpPreferencesOnce(preferences, directory))!;
      final saved = jsonDecode(await file.readAsString())['values'] as Map;
      expect(saved, releasedStore());

      await preferences.setString('progress.v1', '{}');
      await backUpPreferencesOnce(preferences, directory);
      final again = jsonDecode(await file.readAsString())['values'] as Map;
      expect(again['progress.v1'], releasedStore()['progress.v1']);
    });

    test('puts everything back', () async {
      SharedPreferences.setMockInitialValues(releasedStore());
      final preferences = await SharedPreferences.getInstance();
      final file = (await backUpPreferencesOnce(preferences, directory))!;
      await preferences.clear();
      await restorePreferences(preferences, file);
      expect({
        for (final key in preferences.getKeys()) key: preferences.get(key),
      }, releasedStore());
    });

    test('a fresh install has nothing to keep', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      expect(await backUpPreferencesOnce(preferences, directory), isNull);
    });
  });
}
