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
          'https://api.themoviedb.org/3/trending/movie/week?language=en-US',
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
    expect(
      normalizeMediaTitle('Johnson & Friends [2026]'),
      'johnson and friends',
    );
  });
}
