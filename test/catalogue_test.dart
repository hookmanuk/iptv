import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/system_channel.dart';
import 'package:iptv/tmdb_api.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const account = XtreamAccount(
    server: 'https://example.com/',
    username: 'user',
    password: 'pass',
  );
  const series = Channel(
    name: 'A Series',
    url: 'https://example.com/series/12',
    group: 'Comedy',
    kind: MediaKind.series,
    seriesId: '12',
  );
  const catalogue = [
    Channel(name: 'World News', url: 'https://example.com/live/1.ts'),
    Channel(
      name: 'A Film',
      url: 'https://example.com/movie/7.mkv',
      group: 'Drama',
      kind: MediaKind.movie,
    ),
    series,
  ];
  const episodes = [
    Channel(
      name: '1. Pilot',
      url: 'https://example.com/series/10.mkv',
      group: 'Season 1',
      kind: MediaKind.movie,
    ),
    Channel(
      name: '2. Follow up',
      url: 'https://example.com/series/11.mkv',
      group: 'Season 1',
      kind: MediaKind.movie,
    ),
  ];

  Future<Library> libraryWith({XtreamAccount? withAccount = account}) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(catalogue, 'example.com', account: withAccount);
    // These tests start from the home screen, so the browser is left closed
    // rather than opening with the app as it does by default.
    await store.setBrowserOnStart(false);
    return store;
  }

  /// The series' own row, rather than any text that matches its name: the
  /// pane beside the browser shows the highlighted item's name as well.
  final seriesRow = find.byKey(
    const ValueKey('channel-${'https://example.com/series/12'}'),
  );

  Future<void> openBrowser(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
  }

  /// Opening a row from the list. A phone-width layout shows the row's details
  /// on the first tap and opens it on the second; a wide one opens it outright,
  /// and the row is gone by then.
  Future<void> openRow(WidgetTester tester, Finder row) async {
    await tester.tap(row);
    await tester.pumpAndSettle();
    if (row.evaluate().isNotEmpty) {
      await tester.tap(row);
      await tester.pumpAndSettle();
    }
  }

  testWidgets('the browser switches between live, movies and series', (
    tester,
  ) async {
    final store = await libraryWith();
    await tester.pumpWidget(IptvApp(library: store));
    await openBrowser(tester);

    // The old All/Favourites chips are gone.
    expect(find.widgetWithText(ChoiceChip, 'Favourites'), findsNothing);
    expect(find.byKey(const Key('kind-switch')), findsOneWidget);

    expect(find.text('World News'), findsOneWidget);
    expect(find.text('A Film'), findsNothing);

    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    expect(find.text('A Film'), findsOneWidget);
    expect(find.text('World News'), findsNothing);

    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    expect(find.text('A Series'), findsOneWidget);
    expect(find.text('A Film'), findsNothing);
  });

  testWidgets('Down at the foot of the sidebar stays in the sidebar', (
    tester,
  ) async {
    final store = await libraryWith();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(IptvApp(library: store));
    await openBrowser(tester);

    final last = find.byKey(
      const ValueKey('channel-https://example.com/live/1.ts'),
    );
    Focus.of(tester.element(last)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    expect(Focus.of(tester.element(last)).hasPrimaryFocus, isTrue);
  });

  testWidgets('opening a series lists its episodes and plays one', (
    tester,
  ) async {
    final store = await libraryWith();
    var requested = <String>[];
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (account, seriesId) async {
          requested.add(seriesId);
          return episodes;
        },
      ),
    );
    await openBrowser(tester);
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();

    await openRow(tester, seriesRow);
    expect(requested, ['12']);
    expect(find.text('1. Pilot'), findsOneWidget);
    expect(find.text('2 episodes'), findsOneWidget);

    // Back returns to the series list rather than leaving the browser.
    await tester.tap(find.byKey(const Key('series-back')));
    await tester.pumpAndSettle();
    expect(find.text('1. Pilot'), findsNothing);
    // The details pane a phone-width tap opened names the series too, so this
    // looks for the row itself.
    expect(
      find.descendant(of: seriesRow, matching: find.text('A Series')),
      findsOneWidget,
    );

    await openRow(tester, seriesRow);
    await tester.tap(find.text('1. Pilot'));
    await tester.pump();
    // media_kit has no native player under test, so the video surface throws;
    // the screen around it still builds. That the episode list gave way to
    // fullscreen playback is the point here.
    tester.takeException();
    expect(
      find.byKey(const ValueKey('channel-https://example.com/series/10.mkv')),
      findsNothing,
    );
    expect(find.byKey(const Key('kind-switch')), findsNothing);
    expect(find.byTooltip('Close player'), findsOneWidget);
  });

  testWidgets('Back and Up stay within the series browser', (tester) async {
    final store = await libraryWith();
    await tester.pumpWidget(
      IptvApp(library: store, seriesLoader: (_, _) async => episodes),
    );
    await openBrowser(tester);
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    await openRow(tester, seriesRow);

    final first = find.byKey(
      const ValueKey('channel-https://example.com/series/10.mkv'),
    );
    Focus.of(tester.element(first)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(const Key('series-back')),
            matching: find.byType(Icon),
          ),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );

    Focus.of(tester.element(first)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Episode info'), findsOneWidget);
    await tester.tap(find.text('Episode info'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Episode'), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: seriesRow, matching: find.text('A Series')),
      findsOneWidget,
    );
    expect(find.text('1. Pilot'), findsNothing);
    // Back on the catalogue rather than in the series, so the switch is up.
    expect(find.byKey(const Key('kind-switch')), findsOneWidget);
  });

  for (final (label, size) in [
    ('portrait', Size(600, 1000)),
    ('landscape', Size(1000, 600)),
  ]) {
    testWidgets('a $label phone tap shows a film before it plays it', (
      tester,
    ) async {
      final store = await libraryWith();
      SystemChannel.isHandheld = () async => true;
      addTearDown(() => SystemChannel.isHandheld = () async => false);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          infoLoader: (_, channel) async =>
              MediaInfo(plot: 'All about ${channel.name}.'),
          playbackBuilder: (_) => const SizedBox.shrink(),
        ),
      );
      await openBrowser(tester);
      await tester.tap(find.text('Movies'));
      await tester.pumpAndSettle();

      final filmRow = find.byKey(
        const ValueKey('channel-https://example.com/movie/7.mkv'),
      );
      // The first tap brings the details up beside — or under — the list,
      // leaving the row where it is.
      await tester.tap(filmRow);
      await tester.pumpAndSettle();
      expect(find.text('MOVIE INFO'), findsOneWidget);
      expect(find.text('All about A Film.'), findsOneWidget);
      expect(find.byTooltip('Close player'), findsNothing);
      expect(filmRow, findsOneWidget);
      // The tapped row is highlighted, the same as one a remote moved onto.
      expect(Focus.of(tester.element(filmRow)).hasFocus, isTrue);

      // The second tap on the same row plays it.
      await tester.tap(filmRow);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close player'), findsOneWidget);
    });
  }

  testWidgets('a phone tap opens a series on the second press', (tester) async {
    final store = await libraryWith();
    SystemChannel.isHandheld = () async => true;
    addTearDown(() => SystemChannel.isHandheld = () async => false);
    await tester.binding.setSurfaceSize(const Size(1000, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(library: store, seriesLoader: (_, _) async => episodes),
    );
    await openBrowser(tester);
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();

    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    expect(find.text('1. Pilot'), findsNothing);
    expect(find.text('SERIES INFO'), findsOneWidget);

    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('channel-https://example.com/series/10.mkv')),
      findsOneWidget,
    );
  });

  testWidgets('the pane beside the browser follows the highlighted item', (
    tester,
  ) async {
    final store = await libraryWith();
    await store.toggleFavorite(catalogue[0]);
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        infoLoader: (_, channel) async =>
            MediaInfo(plot: 'All about ${channel.name}.'),
      ),
    );
    await tester.pumpAndSettle();

    final favorites = [
      find.byKey(const ValueKey('favorite-https://example.com/live/1.ts')),
    ];
    Focus.of(tester.element(favorites.first)).requestFocus();
    await tester.pumpAndSettle();
    await openBrowser(tester);

    // The browser opens on Live, which has no details worth a pane.
    expect(find.text('FAVOURITE CHANNELS'), findsOneWidget);

    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    // Browse All opens the catalogue on its category rather than on a row, so
    // the pane has nothing to follow until the viewer reaches the list.
    expect(find.text('MOVIE INFO'), findsNothing);
    Focus.of(
      tester.element(
        find.byKey(const ValueKey('channel-https://example.com/movie/7.mkv')),
      ),
    ).requestFocus();
    // The pane waits for the viewer to stay on a row rather than following
    // every press as they move through the list.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('MOVIE INFO'), findsOneWidget);
    expect(find.text('All about A Film.'), findsOneWidget);
    expect(find.text('FAVOURITE CHANNELS'), findsNothing);

    // Right leaves the list for the favourites, which brings the grid back.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('FAVOURITE CHANNELS'), findsOneWidget);
    expect(find.text('MOVIE INFO'), findsNothing);
    expect(Focus.of(tester.element(favorites.first)).hasPrimaryFocus, isTrue);
  });

  testWidgets('the home filter narrows the rows to one kind', (tester) async {
    final store = await libraryWith();
    for (final channel in catalogue) {
      await store.toggleFavorite(channel);
    }
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    // Only the live channel took the star; a film and a series cannot carry
    // one, so the favourites row holds that alone.
    expect(find.byKey(const Key('home-filter')), findsOneWidget);
    expect(find.text('World News'), findsOneWidget);
    expect(find.text('A Series'), findsNothing);

    await tester.tap(find.text('Live'));
    await tester.pumpAndSettle();
    expect(find.text('World News'), findsOneWidget);

    // Films and series have their own rows, and no favourite belongs in one.
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    expect(find.text('World News'), findsNothing);
    expect(find.text('FAVOURITE CHANNELS', skipOffstage: false), findsNothing);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('World News'), findsOneWidget);
  });

  testWidgets('a fully watched series is hidden once that is turned on', (
    tester,
  ) async {
    final store = await libraryWith();
    await store.rememberSeriesEpisodes(catalogue[2].url, episodes);
    await store.markManyWatched([for (final e in episodes) e.url]);
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();
    await openBrowser(tester);
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    expect(find.text('A Series'), findsOneWidget);

    await store.setHideWatchedSeries(true);
    await tester.pumpAndSettle();
    expect(find.text('A Series'), findsNothing);
  });

  testWidgets('a live channel leaves the favourites in place', (tester) async {
    final store = await libraryWith();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();
    await openBrowser(tester);

    Focus.of(
      tester.element(
        find.byKey(const ValueKey('channel-https://example.com/live/1.ts')),
      ),
    ).requestFocus();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // A live channel has no details worth a pane of their own.
    expect(find.text('FAVOURITE CHANNELS'), findsOneWidget);
  });

  testWidgets('TMDB trending filters and ranks playable catalogue items', (
    tester,
  ) async {
    final store = await libraryWith();
    await store.add(
      const Channel(
        name: 'Second Film (2026)',
        url: 'https://example.com/movie/8.mkv',
        group: 'Drama',
        kind: MediaKind.movie,
      ),
    );
    final requested = <MediaKind>[];
    await tester.pumpWidget(
      IptvApp(
        library: store,
        trendingLoader: (kind) async {
          requested.add(kind);
          return const [
            TmdbTrendingItem({'second film'}),
            TmdbTrendingItem({'a film'}),
            TmdbTrendingItem({'not in the provider'}),
          ];
        },
      ),
    );
    await openBrowser(tester);
    // Movies open on Trending, so nothing has to be picked from the list.
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();

    // The home rows ask for both trending lists as the app comes up, and
    // picking Movies in the browser reuses that answer rather than asking
    // again.
    expect(requested.where((kind) => kind == MediaKind.movie), hasLength(1));
    expect(find.text('Second Film (2026)'), findsOneWidget);
    expect(find.text('A Film'), findsOneWidget);
    final second = tester.getTopLeft(find.text('Second Film (2026)')).dy;
    final first = tester.getTopLeft(find.text('A Film')).dy;
    expect(second, lessThan(first));
    expect(find.text('World News'), findsNothing);
  });

  testWidgets('trending keeps only the newest copy of a repeated title', (
    tester,
  ) async {
    final store = await libraryWith();
    // The same film three times over, as a provider that has carried it since
    // its first release lists it.
    for (final year in ['2019', '2026', '']) {
      await store.add(
        Channel(
          name: year.isEmpty ? 'A Film' : 'A Film ($year)',
          url: 'https://example.com/movie/$year-8.mkv',
          group: 'Drama',
          kind: MediaKind.movie,
        ),
      );
    }
    await tester.pumpWidget(
      IptvApp(
        library: store,
        trendingLoader: (_) async => const [
          TmdbTrendingItem({'a film'}),
        ],
      ),
    );
    await openBrowser(tester);
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();

    expect(find.text('A Film (2026)'), findsOneWidget);
    expect(find.text('A Film (2019)'), findsNothing);
    expect(find.text('A Film'), findsNothing);
  });

  testWidgets('trending passes over a cinema cam for a proper copy', (
    tester,
  ) async {
    final store = await libraryWith();
    // The cam is the newer listing, which would otherwise win.
    for (final (name, group) in [
      ('A Film (2025)', 'Drama'),
      ('A Film (2026)', 'EN - Cinema Cams'),
      ('Cam Only (2026)', 'EN - Cinema Cams'),
    ]) {
      await store.add(
        Channel(
          name: name,
          url: 'https://example.com/movie/${name.hashCode}.mkv',
          group: group,
          kind: MediaKind.movie,
        ),
      );
    }
    await tester.pumpWidget(
      IptvApp(
        library: store,
        trendingLoader: (_) async => const [
          TmdbTrendingItem({'a film'}),
          TmdbTrendingItem({'cam only'}),
        ],
      ),
    );
    await openBrowser(tester);
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();

    expect(find.text('A Film (2025)'), findsOneWidget);
    expect(find.text('A Film (2026)'), findsNothing);
    expect(find.text('Cam Only (2026)'), findsNothing);
  });

  testWidgets('TMDB scores a film its provider left unrated', (tester) async {
    final store = await libraryWith();
    await store.add(
      const Channel(
        name: 'Scored Film',
        url: 'https://example.com/movie/8.mkv',
        group: 'Drama',
        kind: MediaKind.movie,
        // What this provider sends for every film it carries.
        metadata: {'rating': '0'},
      ),
    );
    await tester.pumpWidget(
      IptvApp(
        library: store,
        trendingLoader: (_) async => const [
          TmdbTrendingItem({'scored film'}, rating: 7.83),
          TmdbTrendingItem({'a film'}),
        ],
      ),
    );
    await openBrowser(tester);
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();

    expect(find.text('7.8'), findsOneWidget);
    // A title TMDB does not score is still listed, just without one.
    expect(find.text('A Film'), findsOneWidget);
  });

  testWidgets('the refresh button re-reads the catalogue and keeps stars', (
    tester,
  ) async {
    final store = await libraryWith();
    await store.toggleFavorite(catalogue[0]);
    const refreshed = [
      Channel(name: 'World News', url: 'https://example.com/live/1.ts'),
      Channel(
        name: 'A Film',
        url: 'https://example.com/movie/7.mkv',
        group: 'Drama',
        kind: MediaKind.movie,
        metadata: {'rating': '7.5'},
      ),
      Channel(
        name: 'Brand New Film',
        url: 'https://example.com/movie/9.mkv',
        group: 'Drama',
        kind: MediaKind.movie,
      ),
    ];
    var calls = 0;
    await tester.pumpWidget(
      IptvApp(
        library: store,
        catalogueRefresher: (account) async {
          calls++;
          return const XtreamImport(
            channels: refreshed,
            sourceName: 'example.com',
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('refresh-catalogue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('close-refresh-progress')));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(store.countOfKind(MediaKind.movie), 2);
    // The star survives, and so does the login the refresh was made with.
    expect(store.isFavorite('https://example.com/live/1.ts'), isTrue);
    expect(store.account?.username, 'user');
    // The score the catalogue now carries reaches the row.
    await openBrowser(tester);
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    expect(find.text('7.5'), findsOneWidget);
  });

  testWidgets('a day-old catalogue is re-read when the app opens', (
    tester,
  ) async {
    final store = await libraryWith();
    store.lastRefresh = DateTime.now().subtract(const Duration(hours: 25));
    expect(store.refreshDue, isTrue);
    var calls = 0;
    await tester.pumpWidget(
      IptvApp(
        library: store,
        catalogueRefresher: (account) async {
          calls++;
          return const XtreamImport(channels: catalogue, sourceName: 'x');
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(store.refreshDue, isFalse);
  });

  testWidgets('a fresh catalogue is left alone when the app opens', (
    tester,
  ) async {
    final store = await libraryWith();
    var calls = 0;
    await tester.pumpWidget(
      IptvApp(
        library: store,
        catalogueRefresher: (account) async {
          calls++;
          return const XtreamImport(channels: catalogue, sourceName: 'x');
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(calls, 0);
  });

  testWidgets('refresh also discovers new episodes of watched series', (
    tester,
  ) async {
    final store = await libraryWith();
    const oldEpisode = Channel(
      name: '1. Pilot',
      url: 'https://example.com/series/10.mkv',
      kind: MediaKind.movie,
      metadata: {'episode': 'true', 'released': '2026-08-01'},
    );
    const newEpisode = Channel(
      name: '2. New episode',
      url: 'https://example.com/series/11.mkv',
      kind: MediaKind.movie,
      metadata: {'episode': 'true', 'released': '2026-09-01'},
    );
    await store.rememberSeriesEpisodes(series.url, const [oldEpisode]);
    await store.markWatched(oldEpisode.url);
    expect(store.inProgressSeries(), isEmpty);
    var episodeRefreshes = 0;

    await tester.pumpWidget(
      IptvApp(
        library: store,
        catalogueRefresher: (_) async =>
            const XtreamImport(channels: catalogue, sourceName: 'example.com'),
        seriesLoader: (_, seriesId) async {
          expect(seriesId, '12');
          episodeRefreshes++;
          return const [oldEpisode, newEpisode];
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('refresh-catalogue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('close-refresh-progress')));
    await tester.pumpAndSettle();

    expect(episodeRefreshes, 1);
    expect(store.inProgressSeries().map((item) => item.url), [series.url]);
    expect(store.seriesWatchCount(series.url), (1, 2));
  });

  testWidgets('a series without a stored login asks the user to sign in', (
    tester,
  ) async {
    final store = await libraryWith(withAccount: null);
    await tester.pumpWidget(IptvApp(library: store));
    await openBrowser(tester);
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    await openRow(tester, seriesRow);

    expect(find.textContaining('Sign in with Xtream Codes'), findsOneWidget);
  });

  testWidgets('a failed episode load can be retried', (tester) async {
    final store = await libraryWith();
    var attempts = 0;
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (account, seriesId) async {
          attempts++;
          if (attempts == 1) {
            throw const XtreamException('The provider is unavailable.');
          }
          return episodes;
        },
      ),
    );
    await openBrowser(tester);
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    await openRow(tester, seriesRow);

    expect(find.text('The provider is unavailable.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('1. Pilot'), findsOneWidget);
  });

  test('kinds and the stored login survive a restart', () async {
    final store = await libraryWith();
    final restored = Library(store.preferences);
    expect(restored.countOfKind(MediaKind.live), 1);
    expect(restored.countOfKind(MediaKind.movie), 1);
    expect(restored.countOfKind(MediaKind.series), 1);
    expect(restored.account?.username, 'user');
    expect(restored.channelsOfKind(MediaKind.series).single.seriesId, '12');

    // An M3U import clears the provider login it no longer belongs to.
    await restored.replace(const [
      Channel(name: 'Plain', url: 'https://example.com/plain.ts'),
    ], 'playlist.m3u');
    expect(Library(store.preferences).account, isNull);
  });

  test(
    'a library saved before movies existed loads as live channels',
    () async {
      SharedPreferences.setMockInitialValues({
        'library.v1':
            '{"channels":[{"name":"Old","url":"https://example.com/old.ts",'
            '"group":"General","logo":null,"headers":{}}],'
            '"favorites":[],"sourceName":"Old playlist"}',
      });
      final store = Library(await SharedPreferences.getInstance());
      expect(store.loadError, isNull);
      expect(store.channelsOfKind(MediaKind.live).single.name, 'Old');
    },
  );
}
