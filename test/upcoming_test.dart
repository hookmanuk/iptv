import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/media_card.dart';
import 'package:iptv/tmdb_api.dart';
import 'package:iptv/upcoming.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final youth = UpcomingItem(
    tmdbId: 240942,
    title: 'Youth',
    kind: MediaKind.series,
    releaseDate: DateTime(2026, 12, 1),
    overview: 'A story still to be shown.',
    posterPath: '/youth.jpg',
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('search reads films and TV shows but not people', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/3/search/multi');
      expect(request.url.queryParameters['query'], 'Youth');
      return http.Response(
        jsonEncode({
          'results': [
            {
              'id': 1,
              'media_type': 'tv',
              'name': 'Youth',
              'original_name': 'Youth',
              'first_air_date': '2026-12-01',
              'overview': 'A new series.',
              'poster_path': '/tv.jpg',
              'vote_average': 8.2,
            },
            {'id': 2, 'media_type': 'person', 'name': 'Someone'},
          ],
        }),
        200,
      );
    });

    final results = await TmdbApi(
      client,
      apiKey: 'key',
    ).searchUpcoming('Youth');

    expect(results, hasLength(1));
    expect(results.single.title, 'Youth');
    expect(results.single.kind, MediaKind.series);
    expect(results.single.releaseDate, DateTime(2026, 12, 1));
    expect(results.single.overview, 'A new series.');
  });

  test('upcoming choices persist independently of the catalogue', () async {
    final preferences = await SharedPreferences.getInstance();
    final library = Library(preferences);
    await library.addUpcoming(youth);

    final restored = Library(preferences);
    expect(restored.upcoming, hasLength(1));
    expect(restored.upcoming.single.key, youth.key);

    await restored.removeUpcoming(youth);
    expect(Library(preferences).upcoming, isEmpty);
  });

  testWidgets('an upcoming card gains colour when the catalogue matches', (
    tester,
  ) async {
    final library = Library(await SharedPreferences.getInstance());
    await library.setBrowserOnStart(false);
    await library.addUpcoming(youth);
    await library.replace(const [
      Channel(
        name: 'Another Show',
        url: 'https://example.com/series/1',
        kind: MediaKind.series,
      ),
    ], 'Test');
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      IptvApp(
        library: library,
        playbackBuilder: (_) => const SizedBox.shrink(),
        upcomingSearchLoader: (_) async => const [],
      ),
    );
    await tester.pumpAndSettle();

    MediaCard card() =>
        tester.widget<MediaCard>(find.byKey(const ValueKey('series:240942')));
    expect(find.text('UPCOMING'), findsOneWidget);
    expect(find.byKey(const Key('upcoming-search')), findsOneWidget);
    expect(card().greyedOut, isTrue);

    await tester.ensureVisible(find.byKey(const ValueKey('series:240942')));
    await tester.tap(find.byKey(const ValueKey('series:240942')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('A story still to be shown.'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await library.replace(const [
      Channel(
        name: 'Youth (2018)',
        url: 'https://example.com/series/wrong-youth',
        kind: MediaKind.series,
        metadata: {'tmdbId': '240942', 'year': '2018'},
      ),
    ], 'Test');
    await tester.pumpAndSettle();

    // Even a matching provider TMDB ID cannot override the release year.
    expect(card().greyedOut, isTrue);

    await library.replace(const [
      Channel(
        name: 'Youth (2018)',
        url: 'https://example.com/series/wrong-youth',
        kind: MediaKind.series,
        metadata: {'tmdbId': '240942', 'year': '2018'},
      ),
      Channel(
        name: 'Youth (2026)',
        url: 'https://example.com/series/240942',
        kind: MediaKind.series,
        metadata: {'tmdbId': '999999', 'year': '2026'},
      ),
    ], 'Test');
    await tester.pumpAndSettle();

    expect(card().greyedOut, isFalse);
    expect(card().channel.url, 'https://example.com/series/240942');

    await tester.ensureVisible(find.byKey(const ValueKey('series:240942')));
    await tester.tap(find.byKey(const ValueKey('series:240942')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('detail-back')), findsOneWidget);
    expect(find.text('SERIES INFO'), findsOneWidget);
    expect(find.text('Youth (2026)'), findsWidgets);
    expect(find.text('A story still to be shown.'), findsNothing);
  });

  testWidgets(
    'The Paper matches the 2025 catalogue entry, not a reused TMDB ID',
    (tester) async {
      final library = Library(await SharedPreferences.getInstance());
      await library.setBrowserOnStart(false);
      await library.addUpcoming(
        UpcomingItem(
          tmdbId: 253941,
          title: 'The Paper',
          kind: MediaKind.series,
          releaseDate: DateTime(2025, 9, 4),
        ),
      );
      await library.replace(const [
        Channel(
          name: 'The Paper (2016)',
          url: 'https://example.com/series/wrong-paper',
          kind: MediaKind.series,
          metadata: {'tmdbId': '253941', 'year': '2016'},
        ),
        Channel(
          name: 'The Paper (2025) (2025)',
          url: 'https://example.com/series/the-paper',
          kind: MediaKind.series,
          metadata: {'tmdbId': '68481', 'year': '2025'},
        ),
      ], 'Test');
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        IptvApp(
          library: library,
          playbackBuilder: (_) => const SizedBox.shrink(),
          upcomingSearchLoader: (_) async => const [],
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.widget<MediaCard>(
        find.byKey(const ValueKey('series:253941')),
      );
      expect(card.greyedOut, isFalse);
      expect(card.channel.url, 'https://example.com/series/the-paper');
    },
  );

  testWidgets('search and Upcoming cards are vertical remote neighbours', (
    tester,
  ) async {
    final library = Library(await SharedPreferences.getInstance());
    await library.setBrowserOnStart(false);
    await library.addUpcoming(youth);
    await library.replace(const [
      Channel(
        name: 'Another Show',
        url: 'https://example.com/series/another',
        kind: MediaKind.series,
      ),
    ], 'Test');
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: library,
        playbackBuilder: (_) => const SizedBox.shrink(),
        upcomingSearchLoader: (_) async => const [],
      ),
    );
    await tester.pumpAndSettle();

    final search = tester.widget<IconButton>(
      find.byKey(const Key('upcoming-search')),
    );
    search.focusNode!.requestFocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<MediaCard>()
          ?.key,
      const ValueKey('series:240942'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(search.focusNode));
  });

  testWidgets('starting an available series removes it from Upcoming', (
    tester,
  ) async {
    final library = Library(await SharedPreferences.getInstance());
    await library.setBrowserOnStart(false);
    await library.addUpcoming(youth);
    const available = Channel(
      name: 'Youth (2026)',
      url: 'https://example.com/series/youth',
      kind: MediaKind.series,
      seriesId: '240942',
      metadata: {'tmdbId': '240942', 'year': '2026'},
    );
    const episode = Channel(
      name: 'Episode 1',
      url: 'https://example.com/series/youth/1',
      kind: MediaKind.movie,
      metadata: {'episode': 'true', 'season': '1', 'episodeNumber': '1'},
    );
    await library.replace(
      const [available],
      'Test',
      account: const XtreamAccount(
        server: 'https://example.com/',
        username: 'user',
        password: 'pass',
      ),
    );
    late void Function(Duration, Duration) reportProgress;
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      IptvApp(
        library: library,
        seriesLoader: (_, _) async => const [episode],
        playbackBuilder: (request) {
          reportProgress = request.onProgress;
          return const SizedBox.shrink();
        },
        upcomingSearchLoader: (_) async => const [],
      ),
    );
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('series:240942'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    final episodeCard = find.byKey(ValueKey('channel-${episode.url}'));
    await tester.ensureVisible(episodeCard);
    await tester.tap(episodeCard);
    await tester.pumpAndSettle();

    // Below the In Progress threshold it remains Upcoming.
    reportProgress(const Duration(seconds: 50), const Duration(minutes: 100));
    await tester.pump();
    expect(library.upcoming, hasLength(1));

    // Crossing the same threshold that creates In Progress removes it.
    reportProgress(const Duration(minutes: 2), const Duration(minutes: 100));
    await tester.pump();
    expect(library.upcoming, isEmpty);
    expect(library.hasSeriesProgress(available.url), isTrue);
    expect(
      library.inProgressSeries().map((channel) => channel.url),
      contains(available.url),
    );
  });

  testWidgets('the Live home filter does not hide Upcoming', (tester) async {
    final library = Library(await SharedPreferences.getInstance());
    await library.setBrowserOnStart(false);
    await library.replace(const [
      Channel(name: 'News', url: 'https://example.com/live'),
      Channel(
        name: 'A Film',
        url: 'https://example.com/movie',
        kind: MediaKind.movie,
      ),
    ], 'Test');
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      IptvApp(
        library: library,
        playbackBuilder: (_) => const SizedBox.shrink(),
        upcomingSearchLoader: (_) async => const [],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Live'));
    await tester.pumpAndSettle();

    expect(find.text('UPCOMING', skipOffstage: false), findsOneWidget);
    expect(
      find.byKey(const Key('upcoming-search'), skipOffstage: false),
      findsOneWidget,
    );
  });
}
