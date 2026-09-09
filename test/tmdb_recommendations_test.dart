import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/channel_tile.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/media_info_dialog.dart';
import 'package:iptv/tmdb_api.dart';
import 'package:iptv/tmdb_recommendations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  /// A widget test's clock does not drive a real isolate, so matching runs
  /// here for the duration of one. The unit tests leave it where it belongs.
  void matchOnThisIsolate() {
    final onIsolate = TmdbRecommendations.runner;
    TmdbRecommendations.runner = <T>(T Function() work) async => work();
    addTearDown(() => TmdbRecommendations.runner = onIsolate);
  }

  // The lists the app asks for: films, documentaries, and TV.
  const movies = (kind: MediaKind.movie, documentaries: false);
  const documentaries = (kind: MediaKind.movie, documentaries: true);
  const series = (kind: MediaKind.series, documentaries: false);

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

  test(
    'a large catalogue is matched by title without a rescan',
    () async {
      final library = Library(await SharedPreferences.getInstance());
      // The size a provider's film catalogue actually runs to. Matching used to
      // normalize every one of these names afresh for each recommendation, which
      // is the work that took a television box down.
      final catalogue = [
        const Channel(
          name: 'Seed Film (2020)',
          url: 'https://example.com/movie/seed.mkv',
          kind: MediaKind.movie,
          metadata: {'tmdbId': '10', 'year': '2020'},
        ),
        for (var index = 0; index < 20000; index++)
          Channel(
            name: 'Filler Film $index (201${index % 10})',
            url: 'https://example.com/movie/filler-$index.mkv',
            kind: MediaKind.movie,
            metadata: {'year': '201${index % 10}'},
          ),
        // Carries no TMDB id, so it can only be found by its title.
        const Channel(
          name: 'Wanted Film (2025)',
          url: 'https://example.com/movie/wanted.mkv',
          kind: MediaKind.movie,
          metadata: {'year': '2025'},
        ),
      ];
      await library.replace(catalogue, 'Test');
      await library.markWatched('https://example.com/movie/seed.mkv');
      final recommendations = TmdbRecommendations(
        library: library,
        credentials: const TmdbCredentials(),
        loader: (kind, sources) async => [
          for (var rank = 0; rank < 200; rank++)
            TmdbTrendingItem(
              {'unmatched title $rank'},
              tmdbId: 500 + rank,
              firstAired: DateTime(2024),
              recommendationRank: rank + 1,
            ),
          TmdbTrendingItem(
            {'wanted film'},
            firstAired: DateTime(2025),
            recommendationRank: 4,
          ),
        ],
      );
      addTearDown(recommendations.dispose);

      await recommendations.load(movies);

      expect(recommendations.error(movies), isNull);
      expect(recommendations.forScope(movies).map((channel) => channel.name), [
        'Wanted Film (2025)',
      ]);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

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

      await recommendations.load(movies);

      expect(recommendations.forScope(movies), [newer, older]);
      expect(
        recommendations.forScope(
          movies,
          sort: RecommendationSort.mostRecommended,
        ),
        [older, newer],
      );
      expect(recommendations.subtitleFor(movies, newer), '2 matches · best #2');
      expect(recommendations.subtitleFor(movies, older), '2 matches · best #1');
    },
  );

  testWidgets('Recommended needs no login and uses local history', (
    tester,
  ) async {
    matchOnThisIsolate();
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
    // Wide enough for the info panel to sit beside the browser.
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
    await tester.tap(find.text('Recommended Movies').last);
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('channel-${result.url}')), findsOneWidget);
    expect(find.byKey(const Key('recommendation-priority')), findsOneWidget);
    expect(find.text('#6'), findsNothing);
    expect(find.textContaining('Connect'), findsNothing);

    // Not interested takes the row out of the list for good. The row itself,
    // rather than its name: the home's recommended row shows the same title
    // beside the browser.
    await tester.longPress(find.byKey(ValueKey('channel-${result.url}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not interested'));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('channel-${result.url}')), findsNothing);
    expect(library.isNotInterested(result.url), isTrue);
  });

  testWidgets('a recommended row wears the TMDB score out of ten', (
    tester,
  ) async {
    matchOnThisIsolate();
    final library = Library(await SharedPreferences.getInstance());
    const seed = Channel(
      name: 'Seed Film (2020)',
      url: 'https://example.com/movie/seed.mkv',
      kind: MediaKind.movie,
      metadata: {},
    );
    // The provider scored neither, which is the usual case: the stars can
    // only come from TMDB.
    const scored = Channel(
      name: 'A Film (2025)',
      url: 'https://example.com/movie/1.mkv',
      kind: MediaKind.movie,
      metadata: {'tmdbId': '20'},
    );
    const unscored = Channel(
      name: 'Another Film (2025)',
      url: 'https://example.com/movie/2.mkv',
      kind: MediaKind.movie,
      metadata: {'tmdbId': '21'},
    );
    await library.replace(const [seed, scored, unscored], 'Test');
    await library.markWatched(seed.url);
    await tester.pumpWidget(
      IptvApp(
        library: library,
        recommendationLoader: (_, _) async => [
          TmdbTrendingItem(
            {'a film'},
            tmdbId: 20,
            firstAired: DateTime(2025),
            recommendationRank: 1,
            rating: 7.5,
          ),
          TmdbTrendingItem(
            {'another film'},
            tmdbId: 21,
            firstAired: DateTime(2025),
            recommendationRank: 2,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recommended Movies').last);
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(ValueKey('channel-${scored.url}')),
        matching: find.text('7.5'),
      ),
      findsOneWidget,
    );
    // A title TMDB scored not at all shows no stars rather than a nought.
    expect(
      find.descendant(
        of: find.byKey(ValueKey('channel-${unscored.url}')),
        matching: find.byIcon(Icons.star_rounded),
      ),
      findsNothing,
    );
  });

  testWidgets('documentaries and films recommend from their own history', (
    tester,
  ) async {
    matchOnThisIsolate();
    final library = Library(await SharedPreferences.getInstance());
    const filmSeed = Channel(
      name: 'Seed Film (2020)',
      url: 'https://example.com/movie/seed-film.mkv',
      group: 'Action',
      kind: MediaKind.movie,
      metadata: {},
    );
    const documentarySeed = Channel(
      name: 'Seed Doc (2021)',
      url: 'https://example.com/movie/seed-doc.mkv',
      group: 'VOD - Documentaries',
      kind: MediaKind.movie,
      metadata: {},
    );
    const film = Channel(
      name: 'A Film (2025)',
      url: 'https://example.com/movie/1.mkv',
      group: 'Action',
      kind: MediaKind.movie,
      metadata: {'tmdbId': '20'},
    );
    // Named a documentary by genre alone, with no category to say so.
    const documentary = Channel(
      name: 'A Deep Dive (2024)',
      url: 'https://example.com/movie/2.mkv',
      group: 'New Releases',
      kind: MediaKind.movie,
      metadata: {'tmdbId': '21', 'genre': 'Documentary'},
    );
    await library.replace(const [
      filmSeed,
      documentarySeed,
      film,
      documentary,
    ], 'Test');
    await library.markWatched(filmSeed.url);
    await library.markWatched(documentarySeed.url);

    final seeded = <List<String>>[];
    await tester.pumpWidget(
      IptvApp(
        library: library,
        recommendationLoader: (_, sources) async {
          final titles = [for (final source in sources) source.title];
          seeded.add(titles);
          // TMDB answers about whatever it was asked about.
          return [
            if (titles.contains('Seed Doc'))
              TmdbTrendingItem(
                {'a deep dive'},
                tmdbId: 21,
                firstAired: DateTime(2024),
                recommendationRank: 1,
              ),
            if (titles.contains('Seed Film'))
              TmdbTrendingItem(
                {'a film'},
                tmdbId: 20,
                firstAired: DateTime(2025),
                recommendationRank: 1,
              ),
          ];
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recommended Movies').last);
    await tester.pumpAndSettle();

    // Films are recommended by the films watched, and nothing else. The home
    // rows ask for both lists, so this is one of the requests rather than
    // necessarily the last.
    expect(seeded, contains(equals(['Seed Film'])));
    expect(find.byKey(ValueKey('channel-${film.url}')), findsOneWidget);
    expect(find.byKey(ValueKey('channel-${documentary.url}')), findsNothing);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recommended Documentaries').last);
    await tester.pumpAndSettle();

    expect(seeded, contains(equals(['Seed Doc'])));
    expect(find.byKey(ValueKey('channel-${documentary.url}')), findsOneWidget);
    expect(find.byKey(ValueKey('channel-${film.url}')), findsNothing);
  });

  test('a documentary list with nothing watched asks TMDB nothing', () async {
    final library = Library(await SharedPreferences.getInstance());
    const film = Channel(
      name: 'Seed Film (2020)',
      url: 'https://example.com/movie/seed-film.mkv',
      group: 'Action',
      kind: MediaKind.movie,
      metadata: {},
    );
    await library.replace(const [film], 'Test');
    await library.markWatched(film.url);
    var asked = false;
    final recommendations = TmdbRecommendations(
      library: library,
      credentials: const TmdbCredentials(),
      loader: (_, _) async {
        asked = true;
        return const [];
      },
    );
    addTearDown(recommendations.dispose);

    expect(recommendations.hasSources(movies), isTrue);
    expect(recommendations.hasSources(documentaries), isFalse);

    await recommendations.load(documentaries);

    expect(asked, isFalse);
    expect(recommendations.forScope(documentaries), isEmpty);
  });

  test('a longer, brighter bar means a stronger recommendation', () {
    const best = RecommendationPriority(rank: 1, matches: 3, label: '');
    const weak = RecommendationPriority(rank: 20, matches: 1, label: '');

    expect(best.fill, 1.0);
    expect(weak.fill, lessThan(best.fill));
    expect(best.outline, greaterThan(weak.outline));
    expect(best.brightness, greaterThan(weak.brightness));
    expect(best.brightness, 1.0);
  });

  test('a watched title is asked about once a day, not once a load', () async {
    var searches = 0;
    var lookups = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/3/search/movie') {
        searches++;
        return http.Response(
          jsonEncode({
            'results': [
              {'id': 10, 'title': 'Seed Film', 'release_date': '2020-01-01'},
            ],
          }),
          200,
        );
      }
      lookups++;
      return http.Response(
        jsonEncode({
          'results': [
            {'id': 20, 'title': 'A Film', 'release_date': '2025-01-01'},
          ],
        }),
        200,
      );
    });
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

    final api = TmdbApi(client, apiKey: 'key');
    final gathered = <TmdbTrendingItem>[];
    for (var pass = 0; pass < 2; pass++) {
      final recommendations = TmdbRecommendations(
        library: library,
        credentials: const TmdbCredentials(),
        loader: (kind, sources) async {
          final ids = <int>[];
          for (final source in sources) {
            final key =
                '${kind.name}|${normalizeMediaTitle(source.title)}|'
                '${source.year ?? ''}';
            final cached = library.cachedRecommendation(key);
            if (cached != null) {
              for (final item in (cached['items'] as List?) ?? const []) {
                final parsed = TmdbTrendingItem.fromJson(item);
                if (parsed != null) gathered.add(parsed);
              }
              continue;
            }
            final id = await api.searchId(kind, source);
            if (id == null) continue;
            ids.add(id);
            final items = await api.recommendationsForId(kind, id);
            gathered.addAll(items);
            await library.cacheRecommendation(key, {
              'id': id,
              'items': [for (final item in items) item.toJson()],
            });
          }
          return gathered;
        },
      );
      addTearDown(recommendations.dispose);
      await recommendations.load(movies);
      expect(recommendations.forScope(movies), [result]);
    }

    expect(searches, 1);
    expect(lookups, 1);
  });

  testWidgets('the info panel spells out why a title is recommended', (
    tester,
  ) async {
    final library = Library(await SharedPreferences.getInstance());
    const channel = Channel(
      name: 'A Film (2025)',
      url: 'https://example.com/movie/1.mkv',
      kind: MediaKind.movie,
      metadata: {},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaInfoPanel(
          channel: channel,
          library: library,
          recommendation: '2 matches · best #1',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('recommendation-note')), findsOneWidget);
    expect(find.text('2 matches · best #1'), findsOneWidget);
  });

  testWidgets('the info panel claims nothing outside Recommended', (
    tester,
  ) async {
    final library = Library(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      MaterialApp(
        home: MediaInfoPanel(
          channel: const Channel(
            name: 'A Film (2025)',
            url: 'https://example.com/movie/1.mkv',
            kind: MediaKind.movie,
            metadata: {},
          ),
          library: library,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('recommendation-note')), findsNothing);
  });

  test('the most recently watched episode leads the series seeds', () async {
    final library = Library(await SharedPreferences.getInstance());
    const first = Channel(
      name: 'First Series',
      url: 'https://example.com/series/first',
      kind: MediaKind.series,
      metadata: {},
    );
    const second = Channel(
      name: 'Second Series',
      url: 'https://example.com/series/second',
      kind: MediaKind.series,
      metadata: {},
    );
    await library.replace(const [first, second], 'Test');
    await library.rememberSeriesEpisodes(first.url, const [
      Channel(
        name: 'A',
        url: 'https://example.com/episode/a.mkv',
        kind: MediaKind.movie,
        metadata: {},
      ),
    ]);
    await library.rememberSeriesEpisodes(second.url, const [
      Channel(
        name: 'B',
        url: 'https://example.com/episode/b.mkv',
        kind: MediaKind.movie,
        metadata: {},
      ),
    ]);
    await library.recordProgress(
      'https://example.com/episode/b.mkv',
      const Duration(minutes: 5),
      const Duration(minutes: 50),
    );
    await library.recordProgress(
      'https://example.com/episode/a.mkv',
      const Duration(minutes: 5),
      const Duration(minutes: 50),
    );

    expect(library.seriesUrlsWithProgress, [first.url, second.url]);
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

    await recommendations.load(series);

    expect(recommendations.forScope(series), [recommended]);
  });
}
