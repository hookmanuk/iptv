import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/tmdb_api.dart';

void main() {
  test('reads credentials from an env file', () {
    final credentials = TmdbCredentials.fromEnv('''
# Local TMDB configuration
TMDB_READ_ACCESS_TOKEN="read-token"
TMDB_API_KEY=api-key
''');

    expect(credentials.readAccessToken, 'read-token');
    expect(credentials.apiKey, 'api-key');
    expect(credentials.configured, isTrue);
  });

  test(
    'loads weekly movies with bearer authentication and title aliases',
    () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api.themoviedb.org/3/trending/movie/week'
          '?language=en-US&page=1',
        );
        expect(request.headers['Authorization'], 'Bearer read-token');
        return http.Response(
          jsonEncode({
            'results': [
              {'title': 'The Film', 'original_title': 'Le Film'},
              {'title': ''},
              null,
            ],
          }),
          200,
        );
      });

      final items = await TmdbApi(
        client,
        readAccessToken: 'read-token',
      ).trending(MediaKind.movie);

      expect(items, hasLength(1));
      expect(items.single.titles, {'the film', 'le film'});
    },
  );

  test('reads the score TMDB sends with the trending list', () async {
    final client = MockClient(
      (request) async => http.Response(
        jsonEncode({
          'results': [
            {'title': 'Scored', 'vote_average': 7.83},
            {'title': 'Unscored', 'vote_average': 0},
            {'title': 'Nonsense', 'vote_average': 42},
            {'title': 'Silent'},
          ],
        }),
        200,
      ),
    );

    final items = await TmdbApi(
      client,
      readAccessToken: 'read-token',
    ).trending(MediaKind.movie);
    double? scoreOf(String title) =>
        items.firstWhere((item) => item.titles.contains(title)).rating;

    expect(scoreOf('scored'), closeTo(7.83, 0.001));
    // A title TMDB has not scored, and one scored off the scale, carry none.
    expect(scoreOf('unscored'), isNull);
    expect(scoreOf('nonsense'), isNull);
    expect(scoreOf('silent'), isNull);
  });

  test('drops titles that have not been released yet', () async {
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    String date(DateTime value) => value.toIso8601String().substring(0, 10);
    final client = MockClient(
      (request) async => http.Response(
        jsonEncode({
          'results': [
            {'title': 'Out Tomorrow', 'release_date': date(tomorrow)},
            {'title': 'Out Today', 'release_date': date(DateTime.now())},
            {'title': 'Out Last Year', 'release_date': '2025-01-01'},
            {'title': 'No Date Given'},
          ],
        }),
        200,
      ),
    );

    final items = await TmdbApi(
      client,
      readAccessToken: 'read-token',
    ).trending(MediaKind.movie);

    expect(
      [for (final item in items) item.titles.first],
      ['out today', 'out last year', 'no date given'],
    );
  });

  test('gathers a hundred titles, newest first', () async {
    // Five full pages of twenty, dated a day apart, so page one holds the
    // newest titles and page five the oldest.
    final pages = <int>[];
    String dayBefore(int days) => DateTime(
      2026,
      1,
      1,
    ).subtract(Duration(days: days)).toIso8601String().substring(0, 10);
    final client = MockClient((request) async {
      final page = int.parse(request.url.queryParameters['page']!);
      pages.add(page);
      return http.Response(
        jsonEncode({
          'page': page,
          'total_pages': 8,
          'results': [
            for (var i = 0; i < 20; i++)
              {
                'name': 'Show ${(page - 1) * 20 + i}',
                'first_air_date': dayBefore((page - 1) * 20 + i),
              },
          ],
        }),
        200,
      );
    });

    final items = await TmdbApi(
      client,
      readAccessToken: 'read-token',
    ).trending(MediaKind.series);

    // Five pages of twenty, and no more once a hundred are in hand.
    expect(pages, [1, 2, 3, 4, 5]);
    expect(items, hasLength(100));
    expect(items.first.titles, {'show 0'});
    expect(items.last.titles, {'show 99'});
    for (var i = 1; i < items.length; i++) {
      expect(
        items[i].firstAired!.isBefore(items[i - 1].firstAired!),
        isTrue,
        reason: 'item $i is not older than the one before it',
      );
    }
  });

  test('an undated title is kept, but after every dated one', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'results': [
            {'title': 'No date'},
            {'title': 'Older', 'release_date': '2020-05-01'},
            {'title': 'Newer', 'release_date': '2026-05-01'},
          ],
        }),
        200,
      ),
    );

    final items = await TmdbApi(
      client,
      readAccessToken: 'read-token',
    ).trending(MediaKind.movie);

    expect(
      [for (final item in items) item.titles.single],
      ['newer', 'older', 'no date'],
    );
  });

  test('uses an API key when no read token is configured', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['api_key'], 'api-key');
      expect(request.headers.containsKey('Authorization'), isFalse);
      return http.Response(jsonEncode({'results': []}), 200);
    });

    await TmdbApi(client, apiKey: 'api-key').trending(MediaKind.series);
  });

  test('reports denied credentials without exposing them', () async {
    final client = MockClient((_) async => http.Response('{}', 401));

    expect(
      TmdbApi(client, readAccessToken: 'secret').trending(MediaKind.movie),
      throwsA(
        isA<TmdbException>().having(
          (error) => error.message,
          'message',
          allOf(contains('denied access'), isNot(contains('secret'))),
        ),
      ),
    );
  });

  test('normalizes catalogue release years and punctuation', () {
    expect(normalizeMediaTitle('Dune: Part Two (2024)'), 'dune part two');
    expect(normalizeMediaTitle('The Paper (2025) (2025)'), 'the paper');
    expect(
      normalizeMediaTitle('Johnson & Friends [2026]'),
      'johnson and friends',
    );
  });
}
