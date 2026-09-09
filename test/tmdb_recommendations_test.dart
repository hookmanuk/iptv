import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/tmdb_api.dart';
import 'package:iptv/tmdb_recommendations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('requests direct TMDB recommendations for each watched seed', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      return http.Response(
        jsonEncode({
          'page': 1,
          'total_pages': 1,
          'results': [
            {
              'id': request.url.path.contains('/10/') ? 21 : 22,
              'title': 'A Film',
              'release_date': '2025-03-02',
              'vote_average': 7.5,
            },
          ],
        }),
        200,
      );
    });

    final result = await TmdbApi(
      client,
      apiKey: 'key',
    ).recommendations(MediaKind.movie, const [10, 11]);

    expect(requested.map((uri) => uri.path), [
      '/3/movie/10/recommendations',
      '/3/movie/11/recommendations',
    ]);
    expect(result.map((item) => item.tmdbId), [21, 22]);
    expect(result.map((item) => item.recommendationRank), [1, 1]);
  });

  test('resolves a movie seed by exact title and year', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      if (request.url.path == '/3/search/movie') {
        return http.Response(
          jsonEncode({
            'results': [
              {
                'id': 10,
                'title': 'Disclosure Day',
                'release_date': '2026-06-10',
              },
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'results': []}), 200);
    });

    await TmdbApi(client, apiKey: 'key').recommendationsForTitles(
      MediaKind.movie,
      const [TmdbRecommendationSeed(title: 'Disclosure Day', year: 2026)],
    );

    expect(requested.first.path, '/3/search/movie');
    expect(requested.first.queryParameters['query'], 'Disclosure Day');
    expect(requested.first.queryParameters['year'], '2026');
    expect(requested.last.path, '/3/movie/10/recommendations');
  });

  test(
    'keeps released unwatched IPTV matches and orders newest first',
    () async {
      final library = Library(await SharedPreferences.getInstance());
      const seed = Channel(
        name: 'Seed Film (2020)',
        url: 'https://example.com/movie/seed.mkv',
        kind: MediaKind.movie,
        metadata: {'tmdbId': '10', 'year': '2020'},
      );
      const older = Channel(
        name: 'Older Film (2022)',
        url: 'https://example.com/movie/1.mkv',
        kind: MediaKind.movie,
        metadata: {'tmdbId': '1', 'year': '2022'},
      );
      const newer = Channel(
        name: 'Newer Film (2025)',
        url: 'https://example.com/movie/2.mkv',
        kind: MediaKind.movie,
        metadata: {'tmdbId': '2', 'year': '2025'},
      );
      const watched = Channel(
        name: 'Watched Film (2024)',
        url: 'https://example.com/movie/3.mkv',
        kind: MediaKind.movie,
        metadata: {'tmdbId': '3', 'year': '2024'},
      );
      await library.replace(const [seed, older, newer, watched], 'Test');
      await library.markWatched(seed.url);
      await library.markWatched(watched.url);
      final recommendations = TmdbRecommendations(
        library: library,
        credentials: const TmdbCredentials(),
        loader: (kind, sources) async {
          expect(sources.map((source) => source.title), [
            'Watched Film',
            'Seed Film',
          ]);
          expect(sources.map((source) => source.year), [2024, 2020]);
          return [
            TmdbTrendingItem(
              {'older film'},
              tmdbId: 1,
              firstAired: DateTime(2022),
              recommendationRank: 1,
            ),
            TmdbTrendingItem(
              {'older film'},
              tmdbId: 1,
              firstAired: DateTime(2022),
              recommendationRank: 8,
            ),
            TmdbTrendingItem(
              {'missing'},
              tmdbId: 99,
              firstAired: DateTime(2026),
            ),
            TmdbTrendingItem(
              {'watched film'},
              tmdbId: 3,
              firstAired: DateTime(2024),
            ),
            TmdbTrendingItem(
              {'newer film'},
              tmdbId: 2,
              firstAired: DateTime(2025),
              recommendationRank: 4,
            ),
            TmdbTrendingItem(
              {'newer film'},
              tmdbId: 2,
              firstAired: DateTime(2025),
              recommendationRank: 2,
            ),
            TmdbTrendingItem({'future'}, tmdbId: 4, firstAired: DateTime(2099)),
          ];
        },
      );
      addTearDown(recommendations.dispose);

      await recommendations.load(MediaKind.movie);

      expect(recommendations.forKind(MediaKind.movie), [newer, older]);
      expect(
        recommendations.forKind(
          MediaKind.movie,
          sort: RecommendationSort.mostRecommended,
        ),
        [older, newer],
      );
      expect(
        recommendations.subtitleFor(MediaKind.movie, newer),
        '2 matches · best #2',
      );
      expect(
        recommendations.subtitleFor(MediaKind.movie, older),
        '2 matches · best #1',
      );
    },
  );

  testWidgets('Recommended needs no login and uses local history', (
    tester,
  ) async {
    final library = Library(await SharedPreferences.getInstance());
    const seed = Channel(
      name: 'Seed Film (2020)',
      url: 'https://example.com/movie/seed.mkv',
      kind: MediaKind.movie,
      metadata: {},
    );
    const result = Channel(
      name: 'A Film (2025)',
      url: 'https://example.com/movie/1.mkv',
      kind: MediaKind.movie,
      metadata: {'tmdbId': '20'},
    );
    await library.replace(const [seed, result], 'Test');
    await library.markWatched(seed.url);
    await tester.pumpWidget(
      IptvApp(
        library: library,
        recommendationLoader: (_, _) async => [
          TmdbTrendingItem(
            {'a film'},
            tmdbId: 20,
            firstAired: DateTime(2025),
            recommendationRank: 6,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recommended').last);
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('channel-${result.url}')), findsOneWidget);
    expect(find.text('#6'), findsOneWidget);
    expect(find.textContaining('Connect'), findsNothing);
  });

  test('recommendation sort is remembered across library instances', () async {
    final preferences = await SharedPreferences.getInstance();
    final library = Library(preferences);

    await library.setRecommendationSort('mostRecommended');

    expect(Library(preferences).recommendationSort, 'mostRecommended');
  });

  test('episode progress makes its series a TV recommendation seed', () async {
    final library = Library(await SharedPreferences.getInstance());
    const seed = Channel(
      name: 'Seed Series (2020)',
      url: 'https://example.com/series/seed',
      kind: MediaKind.series,
      metadata: {'tmdbId': '30'},
    );
    const recommended = Channel(
      name: 'Recommended Series (2025)',
      url: 'https://example.com/series/result',
      kind: MediaKind.series,
      metadata: {'tmdbId': '40'},
    );
    const episode = Channel(
      name: 'Episode 1',
      url: 'https://example.com/episode/1.mkv',
      kind: MediaKind.movie,
      metadata: {'episode': 'true', 'season': '1', 'episodeNumber': '1'},
    );
    await library.replace(const [seed, recommended], 'Test');
    await library.rememberSeriesEpisodes(seed.url, const [episode]);
    await library.recordProgress(
      episode.url,
      const Duration(minutes: 10),
      const Duration(minutes: 50),
    );
    final recommendations = TmdbRecommendations(
      library: library,
      credentials: const TmdbCredentials(),
      loader: (kind, sources) async {
        expect(kind, MediaKind.series);
        expect(sources.single.title, 'Seed Series');
        expect(sources.single.year, 2020);
        return [
          TmdbTrendingItem(
            {'recommended series'},
            tmdbId: 40,
            firstAired: DateTime(2025),
          ),
        ];
      },
    );
    addTearDown(recommendations.dispose);

    await recommendations.load(MediaKind.series);

    expect(recommendations.forKind(MediaKind.series), [recommended]);
  });
}
