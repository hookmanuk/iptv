import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/xtream_api.dart';

void main() {
  test(
    'catalogue sections start together and retain deterministic order',
    () async {
      final pending = <String, Completer<http.Response>>{};
      final allStarted = Completer<void>();
      final client = MockClient((request) {
        final action = request.url.queryParameters['action'];
        if (action == null) {
          return Future.value(
            http.Response('{"user_info":{"auth":1,"status":"Active"}}', 200),
          );
        }
        final response = pending[action] = Completer<http.Response>();
        if (pending.length == 6) allStarted.complete();
        return response.future;
      });
      final result = XtreamApi(client).importCatalogue(
        server: 'https://example.com',
        username: 'user',
        password: 'pass',
      );
      await allStarted.future.timeout(const Duration(seconds: 2));
      for (final entry in pending.entries.toList().reversed) {
        final body = switch (entry.key) {
          'get_live_streams' => '[{"stream_id":1,"name":"Live"}]',
          'get_vod_streams' => '[{"stream_id":2,"name":"Movie"}]',
          'get_series' => '[{"series_id":3,"name":"Series"}]',
          _ => '[]',
        };
        entry.value.complete(http.Response(body, 200));
      }
      expect((await result).channels.map((channel) => channel.kind), [
        MediaKind.live,
        MediaKind.movie,
        MediaKind.series,
      ]);
      client.close();
    },
  );

  http.Response json(Object value) => http.Response(jsonEncode(value), 200);
  final account = {
    'user_info': {
      'auth': 1,
      'status': 'Active',
      'allowed_output_formats': ['ts', 'm3u8'],
    },
  };
  final categories = [
    {'category_id': '3', 'category_name': 'News'},
  ];
  final streams = [
    {
      'stream_id': 42,
      'name': 'World News',
      'category_id': 3,
      'stream_icon': '/logo.png',
    },
    {'stream_id': '42', 'name': 'Duplicate'},
    {'stream_id': '43', 'name': '', 'category_id': 'missing'},
    {'stream_id': '../bad', 'name': 'Invalid'},
    null,
  ];
  Future<XtreamImport> load(XtreamApi api) => api.importCatalogue(
    server:
        'https://example.com:8080/panel/player_api.php?old=discard#fragment',
    username: ' user+name ',
    password: 'p/a?ss &word',
  );

  /// Answers the live endpoints from the shared fixtures and lets each test
  /// decide what the movie and series endpoints return.
  MockClient catalogue({
    Object? vod = const [],
    Object? series = const [],
    Object? seriesInfo,
  }) => MockClient((request) async {
    final action = request.url.queryParameters['action'];
    return json(
      switch (action) {
        null => account,
        'get_live_categories' => categories,
        'get_live_streams' => streams,
        'get_vod_categories' => categories,
        'get_vod_streams' => vod,
        'get_series_categories' => categories,
        'get_series' => series,
        'get_series_info' => seriesInfo,
        _ => const <dynamic>[],
      }!,
    );
  });

  test('normalizes roots, ports, subpaths and API URLs', () {
    expect(
      xtreamServerUri(' http://example.com:8080/ ').toString(),
      'http://example.com:8080/',
    );
    expect(
      xtreamServerUri(
        'https://example.com/panel/get.php?password=old',
      ).toString(),
      'https://example.com/panel/',
    );
    expect(
      () => xtreamServerUri('example.com'),
      throwsA(isA<XtreamException>()),
    );
    expect(
      () => xtreamServerUri('file:///tmp'),
      throwsA(isA<XtreamException>()),
    );
    expect(
      () => xtreamServerUri('https://user:pass@example.com'),
      throwsA(isA<XtreamException>()),
    );
  });

  test(
    'authenticates then imports categories, deduplicates and encodes credentials',
    () async {
      final actions = <String?>[];
      final client = MockClient((request) async {
        expect(request.url.path, '/panel/player_api.php');
        expect(request.url.queryParameters['username'], 'user+name');
        expect(request.url.queryParameters['password'], 'p/a?ss &word');
        expect(request.url.queryParameters.containsKey('old'), isFalse);
        final action = request.url.queryParameters['action'];
        actions.add(action);
        return json(switch (action) {
          null => account,
          'get_live_categories' => categories,
          'get_live_streams' => streams,
          _ => const <dynamic>[],
        });
      });
      final result = await load(XtreamApi(client));
      expect(actions.first, isNull);
      expect(
        actions.skip(1),
        unorderedEquals([
          'get_live_categories',
          'get_live_streams',
          'get_vod_categories',
          'get_vod_streams',
          'get_series_categories',
          'get_series',
        ]),
      );
      expect(result.sourceName, 'example.com:8080');
      expect(result.channels.length, 2);
      expect(result.channels.first.name, 'World News');
      expect(result.channels.first.group, 'News');
      expect(result.channels.first.logo, 'https://example.com:8080/logo.png');
      expect(Uri.parse(result.channels.first.url).pathSegments, [
        'panel',
        'live',
        'user+name',
        'p/a?ss &word',
        '42.ts',
      ]);
      expect(result.channels.last.name, 'Channel 43');
      expect(result.channels.last.group, 'General');
      expect(result.channels.last.logo, isNull);
    },
  );

  test('imports movies and series alongside live channels', () async {
    final api = XtreamApi(
      catalogue(
        vod: [
          {
            'stream_id': 7,
            'name': 'A Film',
            'category_id': '3',
            'container_extension': 'mkv',
            'stream_icon': '/poster.png',
          },
          {'stream_id': 8, 'name': 'No Extension'},
          {'stream_id': 9, 'name': 'Bad', 'container_extension': '../etc'},
        ],
        series: [
          {
            'series_id': 12,
            'name': 'A Series',
            'category_id': '3',
            'cover': '/c.png',
          },
        ],
      ),
    );
    final result = await load(api);
    expect(result.countOf(MediaKind.live), 2);
    expect(result.countOf(MediaKind.movie), 3);
    expect(result.countOf(MediaKind.series), 1);

    final movies = result.channels
        .where((channel) => channel.kind == MediaKind.movie)
        .toList();
    expect(movies.first.name, 'A Film');
    expect(movies.first.group, 'News');
    expect(Uri.parse(movies.first.url).pathSegments, [
      'panel',
      'movie',
      'user+name',
      'p/a?ss &word',
      '7.mkv',
    ]);
    // A missing or unsafe container extension falls back to a plain one.
    expect(movies[1].url, endsWith('/8.mp4'));
    expect(movies[2].url, endsWith('/9.mp4'));

    final series = result.channels.singleWhere(
      (channel) => channel.kind == MediaKind.series,
    );
    expect(series.name, 'A Series');
    expect(series.seriesId, '12');
    expect(series.playable, isFalse);
  });

  test('catalogue rows carry the score, wherever the panel keeps it', () async {
    final api = XtreamApi(
      catalogue(
        vod: [
          // On the row itself, out of ten.
          {'stream_id': 7, 'name': 'Plain', 'rating': '7.5'},
          // Nested, which is where some panels put a film's facts.
          {
            'stream_id': 8,
            'name': 'Nested',
            'info': {'rating': '6', 'genre': 'Drama'},
          },
          // Only a five-point score, which is doubled onto the same scale.
          {'stream_id': 9, 'name': 'Five Point', 'rating_5based': '4.4'},
          // A placeholder on the row gives way to the real value below it.
          {
            'stream_id': 10,
            'name': 'Placeholder',
            'rating': '0',
            'movie_data': {'rating_5based': '3.5'},
          },
          {'stream_id': 11, 'name': 'Unrated'},
        ],
        series: [
          // `get_series` rounds the ten-point score, so the finer five-point
          // one is what a series is judged on.
          {
            'series_id': 12,
            'name': 'A Series',
            'rating': '8',
            'rating_5based': '4.35',
          },
        ],
      ),
    );
    final result = await load(api);
    Channel movie(String name) =>
        result.channels.singleWhere((channel) => channel.name == name);

    expect(movie('Plain').rating, 7.5);
    expect(movie('Nested').rating, 6);
    expect(movie('Nested').metadata['genre'], 'Drama');
    expect(movie('Five Point').rating, 8.8);
    expect(movie('Placeholder').rating, 7);
    expect(movie('Unrated').rating, isNull);
    expect(movie('A Series').rating, 8.7);
  });

  test('a film’s details are read from both halves of the reply', () async {
    final api = XtreamApi(
      MockClient(
        (request) async => json({
          'info': {'plot': 'A plot.'},
          // This panel leaves the score on the echoed catalogue row.
          'movie_data': {'name': 'A Film', 'rating_5based': '4.4'},
        }),
      ),
    );
    const account = XtreamAccount(
      server: 'https://example.com/',
      username: 'user',
      password: 'pass',
    );
    final info = await api.mediaInfo(
      account,
      const Channel(
        name: 'A Film',
        url: 'https://example.com/movie/7.mkv',
        kind: MediaKind.movie,
        streamId: '7',
      ),
    );

    expect(info.plot, 'A plot.');
    expect(info.rating, '8.8');
  });

  test('a provider without movies or series still imports live', () async {
    final api = XtreamApi(
      MockClient((request) async {
        final action = request.url.queryParameters['action'];
        return switch (action) {
          null => json(account),
          'get_live_categories' => json(categories),
          'get_live_streams' => json(streams),
          // Panels without VOD answer these with errors or junk.
          _ => http.Response('<html>Not found</html>', 404),
        };
      }),
    );
    final result = await load(api);
    expect(result.countOf(MediaKind.live), 2);
    expect(result.countOf(MediaKind.movie), 0);
    expect(result.countOf(MediaKind.series), 0);
  });

  test('series episodes are grouped by season and ordered', () async {
    final api = XtreamApi(
      catalogue(
        seriesInfo: {
          'episodes': {
            '2': [
              {
                'id': '30',
                'title': 'Later',
                'season': 2,
                'episode_num': 1,
                'container_extension': 'mp4',
              },
            ],
            '1': [
              {
                'id': '20',
                'title': 'Second',
                'season': 1,
                'episode_num': 2,
                'container_extension': 'mkv',
              },
              {
                'id': '10',
                'title': 'First',
                'season': 1,
                'episode_num': 1,
                'container_extension': 'mkv',
                'info': {
                  'video': {'codec_name': 'h264', 'avg_frame_rate': '50/1'},
                },
              },
              {'id': 'bad', 'title': 'Rejected'},
            ],
          },
        },
      ),
    );
    const account = XtreamAccount(
      server: 'https://example.com:8080/panel/',
      username: 'user+name',
      password: 'p/a?ss &word',
    );
    final episodes = await api.seriesEpisodes(account, '12');
    expect(episodes.map((episode) => episode.name), [
      '1. First',
      '2. Second',
      '1. Later',
    ]);
    expect(episodes.map((episode) => episode.group), [
      'Season 1',
      'Season 1',
      'Season 2',
    ]);
    expect(
      episodes.every((episode) => episode.kind == MediaKind.movie),
      isTrue,
    );
    expect(Uri.parse(episodes.first.url).pathSegments, [
      'panel',
      'series',
      'user+name',
      'p/a?ss &word',
      '10.mkv',
    ]);
    // The provider has already probed each episode, so the display can be
    // matched without opening the stream a second time to read its header.
    expect(episodes.first.frameRate, 50);
    expect(episodes.last.frameRate, isNull);
  });

  test('a film reports its frame rate from the provider', () async {
    final requested = <String?>[];
    final api = XtreamApi(
      MockClient((request) async {
        requested.add(request.url.queryParameters['action']);
        return json({
          'info': {
            'video': {'avg_frame_rate': '25000/1001'},
          },
        });
      }),
    );
    const account = XtreamAccount(
      server: 'https://example.com/',
      username: 'user',
      password: 'pass',
    );
    const film = Channel(
      name: 'A Film',
      url: 'https://example.com/movie/7.mkv',
      kind: MediaKind.movie,
      streamId: '7',
    );

    expect(await api.videoFrameRate(account, film), closeTo(24.975, 0.001));
    expect(requested, ['get_vod_info']);
    // Nothing to ask about without a provider id.
    expect(
      await api.videoFrameRate(
        account,
        const Channel(name: 'M3U', url: 'https://example.com/x.ts'),
      ),
      isNull,
    );
    expect(requested, ['get_vod_info']);
  });

  test('an unusable provider frame rate is ignored', () {
    double? rate(Object? video) => providerFrameRate({'video': video});
    expect(rate({'avg_frame_rate': '0/0'}), isNull);
    expect(rate({'avg_frame_rate': '', 'r_frame_rate': '50'}), 50);
    expect(rate({'avg_frame_rate': '23.976'}), closeTo(23.976, 0.001));
    expect(rate({'avg_frame_rate': '999'}), isNull);
    expect(rate(null), isNull);
    expect(providerFrameRate(null), isNull);
  });

  test('a series with no usable episodes reports a clear error', () async {
    final api = XtreamApi(
      catalogue(seriesInfo: {'episodes': <String, dynamic>{}}),
    );
    const account = XtreamAccount(
      server: 'https://example.com/',
      username: 'user',
      password: 'pass',
    );
    await expectLater(
      api.seriesEpisodes(account, '12'),
      throwsA(isA<XtreamException>()),
    );
    // A non-numeric id never reaches the network.
    await expectLater(
      api.seriesEpisodes(account, '../etc'),
      throwsA(isA<XtreamException>()),
    );
  });

  test('accepts string auth and HLS-only accounts', () async {
    final api = XtreamApi(
      MockClient((request) async {
        final action = request.url.queryParameters['action'];
        return json(switch (action) {
          null => {
            'user_info': {
              'auth': '1',
              'status': 'active',
              'allowed_output_formats': ['m3u8'],
            },
          },
          'get_live_categories' => {},
          'get_live_streams' => streams,
          _ => const <dynamic>[],
        });
      }),
    );
    expect((await load(api)).channels.first.url, endsWith('/42.m3u8'));
  });

  for (final userInfo in [
    {'auth': 0},
    {'auth': '0'},
    {'auth': 1, 'status': 'Expired'},
    {'auth': 1, 'status': 'Disabled'},
    {'auth': 1, 'status': 'Banned'},
  ]) {
    test(
      'rejects unavailable account $userInfo before requesting channels',
      () async {
        var calls = 0;
        final api = XtreamApi(
          MockClient((_) async {
            calls++;
            return json({'user_info': userInfo});
          }),
        );
        await expectLater(load(api), throwsA(isA<XtreamException>()));
        expect(calls, 1);
      },
    );
  }

  test(
    'empty and malformed stream responses fail without a partial import',
    () async {
      for (final response in [
        [],
        {},
        {'unexpected': 'object'},
      ]) {
        final api = XtreamApi(
          MockClient((request) async {
            final action = request.url.queryParameters['action'];
            return json(switch (action) {
              null => account,
              'get_live_categories' => categories,
              _ => response,
            });
          }),
        );
        await expectLater(load(api), throwsA(isA<XtreamException>()));
      }
    },
  );

  test(
    'HTTP errors and invalid JSON never expose server response secrets',
    () async {
      for (final response in [
        http.Response('secret password', 403),
        http.Response('secret password', 502),
        http.Response('<html>secret password</html>', 200),
      ]) {
        final api = XtreamApi(MockClient((_) async => response));
        await expectLater(
          load(api),
          throwsA(
            isA<XtreamException>().having(
              (e) => e.message,
              'message',
              isNot(contains('secret password')),
            ),
          ),
        );
      }
    },
  );

  test('transport errors are sanitized', () async {
    final api = XtreamApi(
      MockClient((_) async => throw http.ClientException('password=secret')),
    );
    await expectLater(
      load(api),
      throwsA(
        isA<XtreamException>().having(
          (e) => e.message,
          'message',
          isNot(contains('secret')),
        ),
      ),
    );
  });

  test('requests time out and oversized responses are rejected', () async {
    final stalled = Completer<http.Response>();
    final slow = XtreamApi(
      MockClient((_) => stalled.future),
      timeout: const Duration(milliseconds: 5),
    );
    await expectLater(
      load(slow),
      throwsA(
        isA<XtreamException>().having(
          (e) => e.message,
          'message',
          contains('too long'),
        ),
      ),
    );
    stalled.complete(json(account));
    final large = XtreamApi(
      MockClient((_) async => json(account)),
      maxResponseBytes: 5,
    );
    await expectLater(
      load(large),
      throwsA(
        isA<XtreamException>().having(
          (e) => e.message,
          'message',
          contains('too large'),
        ),
      ),
    );
  });
}
