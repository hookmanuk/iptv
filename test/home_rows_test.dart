import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/media_card.dart';
import 'package:iptv/system_channel.dart';
import 'package:iptv/tmdb_api.dart';
import 'package:iptv/tmdb_recommendations.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The home screen: one horizontally scrolling row per list, filtered as a
/// whole by the kind switch above them.
void main() {
  final desktop = SystemChannel.isDesktop;
  final handheld = SystemChannel.isHandheld;

  /// A widget test's clock does not drive a real isolate, so the
  /// recommendation matching runs here for the duration of one.
  void matchOnThisIsolate() {
    final onIsolate = TmdbRecommendations.runner;
    TmdbRecommendations.runner = <T>(T Function() work) async => work();
    addTearDown(() => TmdbRecommendations.runner = onIsolate);
  }

  const live = Channel(
    name: 'World News',
    url: 'https://example.com/live/1.ts',
  );
  const seedFilm = Channel(
    name: 'Seed Film (2020)',
    url: 'https://example.com/movie/seed.mkv',
    group: 'Drama',
    kind: MediaKind.movie,
    metadata: {'tmdbId': '10'},
  );
  const seedDocumentary = Channel(
    name: 'Seed Doc (2019)',
    url: 'https://example.com/movie/seed-doc.mkv',
    group: 'Documentaries',
    kind: MediaKind.movie,
    metadata: {'tmdbId': '11'},
  );
  const film = Channel(
    name: 'A Film (2025)',
    url: 'https://example.com/movie/1.mkv',
    group: 'Drama',
    kind: MediaKind.movie,
    metadata: {'tmdbId': '20'},
  );
  const documentary = Channel(
    name: 'A Deep Dive (2024)',
    url: 'https://example.com/movie/2.mkv',
    group: 'Documentaries',
    kind: MediaKind.movie,
    metadata: {'tmdbId': '21'},
  );
  const seriesChannel = Channel(
    name: 'A Series',
    url: 'https://example.com/series/12',
    group: 'Comedy',
    kind: MediaKind.series,
    seriesId: '12',
  );
  const episode = Channel(
    name: '1. Pilot',
    url: 'https://example.com/series/10.mkv',
    group: 'Season 1',
    kind: MediaKind.movie,
    metadata: {'episode': 'true'},
  );
  const secondEpisode = Channel(
    name: '2. Follow up',
    url: 'https://example.com/series/11.mkv',
    group: 'Season 1',
    kind: MediaKind.movie,
    metadata: {'episode': 'true'},
  );
  const account = XtreamAccount(
    server: 'https://example.com/',
    username: 'user',
    password: 'pass',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // Each test answers for itself: a remembered answer belongs to the clock
    // of the test that first asked, and never arrives in the next one.
    SystemChannel.isHandheld = () async => false;
  });
  tearDown(() {
    SystemChannel.isDesktop = desktop;
    SystemChannel.isHandheld = handheld;
  });

  /// Lays the rows out for a television's remote, whatever runs the test: a
  /// desktop keeps a mouse's compact cards until the arrows are used.
  void asTelevision() => SystemChannel.isDesktop = () => false;

  Future<Library> libraryWith() async {
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(
      const [live, seedFilm, seedDocumentary, film, documentary, seriesChannel],
      'example.com',
      account: account,
    );
    // The rows are the home screen, so these tests start on it rather than on
    // the catalogue the app otherwise opens with.
    await store.setBrowserOnStart(false);
    return store;
  }

  /// The app with both TMDB lists answered from fixtures: trending carries the
  /// film and the documentary, and recommendations come from what was watched.
  Widget appWith(Library store) => IptvApp(
    library: store,
    seriesLoader: (_, _) async => const [episode, secondEpisode],
    infoLoader: (_, channel) async =>
        MediaInfo(plot: 'All about ${channel.name}.'),
    // media_kit has no native player under a test binding, so the video
    // surface is stubbed out.
    playbackBuilder: (_) => const SizedBox.shrink(),
    trendingLoader: (kind) async => kind == MediaKind.movie
        ? const [
            TmdbTrendingItem({'a film'}),
            TmdbTrendingItem({'a deep dive'}),
          ]
        : const [
            TmdbTrendingItem({'a series'}),
          ],
    recommendationLoader: (kind, sources) async => kind == MediaKind.movie
        ? [
            const TmdbTrendingItem({'a film'}, tmdbId: 20),
            const TmdbTrendingItem({'a deep dive'}, tmdbId: 21),
          ]
        : const [],
  );

  /// A row's heading. The rows below the fold are built but not painted, so
  /// the offstage ones count: what is on the home screen is the question, not
  /// what is on the screen without scrolling.
  Finder rowTitled(String title) => find.text(title, skipOffstage: false);

  testWidgets('the home screen carries a row for each list', (tester) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.toggleFavorite(live);
    // Watched, so it seeds the recommendations; part-way through a series
    // episode, so In Progress has something of each kind.
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    await store.rememberSeriesEpisodes(seriesChannel.url, const [episode]);
    await store.recordProgress(
      episode.url,
      const Duration(minutes: 20),
      const Duration(hours: 1),
    );
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    expect(rowTitled('FAVOURITE CHANNELS'), findsOneWidget);
    expect(rowTitled('IN PROGRESS'), findsOneWidget);
    expect(rowTitled('TRENDING TV'), findsOneWidget);
    expect(rowTitled('TRENDING MOVIES'), findsOneWidget);
    expect(rowTitled('TRENDING DOCUMENTARIES'), findsOneWidget);
    expect(rowTitled('RECOMMENDED MOVIES'), findsOneWidget);
    expect(rowTitled('RECOMMENDED DOCUMENTARIES'), findsOneWidget);
    // Nothing has been watched of the series catalogue, so there is nothing
    // to recommend TV from and the row is left out rather than shown empty.
    expect(rowTitled('RECOMMENDED TV'), findsNothing);

    // Each row holds the cards that belong in it, and only those: a film that
    // is trending is not in the documentaries row.
    expect(
      find.byKey(const ValueKey('card-${'https://example.com/movie/1.mkv'}')),
      findsWidgets,
    );
    // A series carries on as itself rather than as the episode that is
    // part-way through, since what is left of one is an episode to pick.
    expect(
      find.byKey(const ValueKey('card-${'https://example.com/series/12'}')),
      findsWidgets,
    );
    final inProgress = find.ancestor(
      of: rowTitled('IN PROGRESS'),
      matching: find.byType(MediaRow),
    );
    final seriesCard = find.descendant(
      of: inProgress,
      matching: find.byKey(
        const ValueKey('card-${'https://example.com/series/12'}'),
      ),
    );
    expect(
      find.descendant(of: seriesCard, matching: find.text('Comedy')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: seriesCard, matching: find.text('0/1 watched')),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey('card-${'https://example.com/series/10.mkv'}'),
        skipOffstage: false,
      ),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('favorite-${'https://example.com/live/1.ts'}')),
      findsOneWidget,
    );
  });

  testWidgets('the kind filter narrows every row, not only the favourites', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.toggleFavorite(live);
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();

    expect(rowTitled('TRENDING MOVIES'), findsOneWidget);
    expect(rowTitled('TRENDING DOCUMENTARIES'), findsOneWidget);
    expect(rowTitled('TRENDING TV'), findsNothing);
    // Only live channels can be starred, so the favourites row belongs to
    // Live and to All, and stands down under the other two.
    expect(rowTitled('FAVOURITE CHANNELS'), findsNothing);

    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();

    expect(rowTitled('TRENDING TV'), findsOneWidget);
    expect(rowTitled('TRENDING MOVIES'), findsNothing);
    expect(rowTitled('TRENDING DOCUMENTARIES'), findsNothing);
    expect(rowTitled('RECOMMENDED MOVIES'), findsNothing);
    expect(rowTitled('FAVOURITE CHANNELS'), findsNothing);
    expect(find.text('A Series'), findsWidgets);

    await tester.tap(find.text('Live'));
    await tester.pumpAndSettle();

    // Live has no TMDB equivalent, so the favourites are all it leaves.
    expect(rowTitled('TRENDING TV'), findsNothing);
    expect(rowTitled('IN PROGRESS'), findsNothing);
    expect(rowTitled('FAVOURITE CHANNELS'), findsOneWidget);
    expect(find.text('World News'), findsOneWidget);
  });

  testWidgets('marking an episode watched leaves every row in place', (
    tester,
  ) async {
    matchOnThisIsolate();
    asTelevision();
    final store = await libraryWith();
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    await store.rememberSeriesEpisodes(seriesChannel.url, const [
      episode,
      secondEpisode,
    ]);
    await store.recordProgress(
      episode.url,
      const Duration(minutes: 20),
      const Duration(hours: 1),
    );
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    // The series is what carries on, so the episode is marked from the list
    // its card opens.
    final card = find
        .byKey(const ValueKey('card-${'https://example.com/series/12'}'))
        .first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    await tester.longPress(
      find.byKey(
        const ValueKey('channel-${'https://example.com/series/10.mkv'}'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as watched'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('detail-back')));
    await tester.pumpAndSettle();

    expect(store.isWatched(episode.url), isTrue);
    // Watching something drops the stored recommendations, which used to take
    // every row drawn from them off the screen for good.
    expect(rowTitled('TRENDING DOCUMENTARIES'), findsOneWidget);
    expect(rowTitled('TRENDING TV'), findsOneWidget);
    expect(rowTitled('RECOMMENDED MOVIES'), findsOneWidget);
    expect(rowTitled('RECOMMENDED DOCUMENTARIES'), findsOneWidget);
    // One episode of two watched leaves the series part-way through, so it
    // stays in the queue — as the series, not as the episode just finished.
    expect(rowTitled('IN PROGRESS'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('card-${'https://example.com/series/12'}')),
      findsWidgets,
    );
    final inProgress = find.ancestor(
      of: rowTitled('IN PROGRESS'),
      matching: find.byType(MediaRow),
    );
    final seriesCard = find.descendant(
      of: inProgress,
      matching: find.byKey(
        const ValueKey('card-${'https://example.com/series/12'}'),
      ),
    );
    // Returned to, the card is the expanded lead. Its small self waits
    // beneath only until the backdrop arrives, and says nothing of this.
    expect(
      find.descendant(
        of: find.descendant(
          of: seriesCard,
          matching: find.byKey(const ValueKey('expanded')),
        ),
        matching: find.text('Comedy'),
      ),
      findsNothing,
    );
  });

  testWidgets('an in-progress series card says when it last aired', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    // Dated in this year, so the card writes the day and month alone.
    final aired = '${DateTime.now().year}-09-09';
    await store.rememberSeriesEpisodes(seriesChannel.url, [
      episode,
      Channel(
        name: secondEpisode.name,
        url: secondEpisode.url,
        group: secondEpisode.group,
        kind: secondEpisode.kind,
        metadata: {...secondEpisode.metadata, 'released': aired},
      ),
    ]);
    await store.markWatched(episode.url);
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    final seriesCard = find.descendant(
      of: find.ancestor(
        of: rowTitled('IN PROGRESS'),
        matching: find.byType(MediaRow),
      ),
      matching: find.byKey(ValueKey('card-${seriesChannel.url}')),
    );
    // The queue asks what there is new to carry on with, so the card answers
    // with its newest episode rather than with its category.
    expect(
      find.descendant(
        of: seriesCard,
        matching: find.textContaining('New on 9th Sept'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: seriesCard, matching: find.text('Comedy')),
      findsNothing,
    );
  });

  testWidgets('Browse All opens the sidebar and the close button hides it', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    expect(find.text('Browse All'), findsOneWidget);
    expect(find.byKey(const Key('kind-switch')), findsNothing);

    await tester.tap(find.text('Browse All'));
    await tester.pumpAndSettle();

    // The catalogue is showing, so the button that opens it stands down and
    // the ✕ beside its Live/Movies/TV switch is the way back.
    expect(find.byKey(const Key('kind-switch')), findsOneWidget);
    expect(find.text('Browse All'), findsNothing);

    await tester.tap(find.byKey(const Key('browser-close')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('kind-switch')), findsNothing);
    expect(find.text('Browse All'), findsOneWidget);
  });

  testWidgets('the heading scrolls away with the rows', (tester) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.toggleFavorite(live);
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    final favourites = find.text('FAVOURITE CHANNELS');
    final before = tester.getTopLeft(favourites).dy;
    await tester.drag(favourites, const Offset(0, -220));
    await tester.pumpAndSettle();

    // The heading is part of the scrolling content rather than a bar over it,
    // so running down the rows takes it off the top altogether.
    expect(find.byKey(const Key('settings-button')), findsNothing);
    expect(find.text('Browse All'), findsNothing);
    expect(tester.getTopLeft(favourites).dy, lessThan(before));
  });

  testWidgets("focusing a card reveals its row's heading", (tester) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    final heading = find.text('TRENDING MOVIES', skipOffstage: false);
    await Scrollable.ensureVisible(
      tester.element(heading),
      alignment: 0,
      duration: Duration.zero,
    );
    final scroll = tester.widget<CustomScrollView>(
      find.ancestor(of: heading, matching: find.byType(CustomScrollView)),
    );
    scroll.controller!.jumpTo(scroll.controller!.offset + 20);
    await tester.pump();
    expect(tester.getTopLeft(heading).dy, lessThan(0));

    final row = find.ancestor(of: heading, matching: find.byType(MediaRow));
    final card = find.descendant(
      of: row,
      matching: find.byKey(
        const ValueKey('card-https://example.com/movie/1.mkv'),
      ),
    );
    Focus.of(tester.element(card)).requestFocus();
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(heading).dy, greaterThanOrEqualTo(0));
  });

  testWidgets('Down reaches the empty Upcoming row and stops there', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    await tester.binding.setSurfaceSize(const Size(1200, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    String? focusedRow() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<MediaRow>()
        ?.title;
    for (
      var i = 0;
      i < 20 && focusedRow() != 'RECOMMENDED DOCUMENTARIES';
      i++
    ) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(focusedRow(), 'RECOMMENDED DOCUMENTARIES');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    final focused = FocusManager.instance.primaryFocus;
    expect(
      focused?.context?.findAncestorWidgetOfExactType<MediaRow>()?.title,
      'UPCOMING',
    );
    expect(
      focused?.context?.findAncestorWidgetOfExactType<IconButton>()?.key,
      const Key('upcoming-search'),
    );
    final upcoming = find.text('UPCOMING', skipOffstage: false);
    final search = find.byKey(const Key('upcoming-search'));
    final titleBounds = tester.getRect(upcoming);
    final searchBounds = tester.getRect(search);
    expect(searchBounds.left - titleBounds.right, inInclusiveRange(0, 12));
    expect(tester.getTopLeft(upcoming).dy, greaterThanOrEqualTo(0));
    expect(tester.getBottomLeft(upcoming).dy, lessThanOrEqualTo(700));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus, same(focused));
  });

  testWidgets('stepping between home rows lands on the first card', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    // Two films left part-way through, so In Progress is a row that can be
    // run along rather than one card wide.
    for (final started in [film, documentary]) {
      await store.recordProgress(
        started.url,
        const Duration(minutes: 20),
        const Duration(hours: 1),
      );
    }
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    String? focusedRow() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<MediaRow>()
        ?.title;
    Key? focusedCard() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<MediaCard>()
        ?.key;
    // The rows below the fold are built but not painted, so the offstage
    // cards count here as they do everywhere else on this screen.
    Key? firstCardIn(String title) => tester
        .widgetList<MediaCard>(
          find.descendant(
            of: find.ancestor(
              of: rowTitled(title),
              matching: find.byType(MediaRow),
            ),
            matching: find.byType(MediaCard, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .first
        .key;

    // Follow the same route a remote would, down to a row with more than one
    // card in it, then along that row so the highlight is off its head.
    for (var i = 0; focusedRow() != 'IN PROGRESS'; i++) {
      expect(i, lessThan(12), reason: 'never reached IN PROGRESS');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(focusedCard(), isNot(firstCardIn('IN PROGRESS')));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final below = focusedRow();
    expect(below, isNot('IN PROGRESS'));
    expect(focusedCard(), firstCardIn(below!));

    // And back up, where the row was left part-way along.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(focusedRow(), 'IN PROGRESS');
    expect(focusedCard(), firstCardIn('IN PROGRESS'));
  });

  testWidgets('home cards omit the redundant media-kind icon', (tester) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    for (final card in find.byType(MediaCard).evaluate()) {
      final inside = find.descendant(
        of: find.byWidget(card.widget),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Icon &&
              (widget.icon == Icons.movie_rounded ||
                  widget.icon == Icons.video_library_rounded),
        ),
      );
      expect(inside, findsNothing);
    }
  });

  testWidgets('a film card shows its details, with Play focused', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.markWatched(seedFilm.url);
    await store.markWatched(seedDocumentary.url);
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    final card = find
        .byKey(const ValueKey('card-${'https://example.com/movie/1.mkv'}'))
        .first;
    // Rows are built a screenful either side of what is on show, so the card
    // is scrolled into view before it is pressed.
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();

    // The details take the screen: what the film is, and the one thing to do
    // with it, ready for the remote's OK button. The rows are kept, hidden,
    // beneath them for a quick way back.
    expect(find.text('TRENDING MOVIES'), findsNothing);
    expect(find.text('MOVIE INFO'), findsOneWidget);
    expect(find.text(film.name), findsWidgets);
    expect(find.text('All about ${film.name}.'), findsOneWidget);
    expect(
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(const Key('detail-play')),
            matching: find.text('Play'),
          ),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('detail-play')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close player'), findsOneWidget);
    expect(find.text(film.name), findsWidgets);
  });

  testWidgets('a series card shows its details beside its episodes', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await tester.binding.setSurfaceSize(const Size(1400, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    final card = find
        .byKey(const ValueKey('card-${'https://example.com/series/12'}'))
        .first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(find.text('SERIES INFO'), findsOneWidget);
    // The same episode list the catalogue drills into, beside the details.
    expect(
      find.byKey(
        const ValueKey('channel-${'https://example.com/series/10.mkv'}'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey('channel-${'https://example.com/series/11.mkv'}'),
      ),
      findsOneWidget,
    );
    // A series is a folder, so there is nothing to play from the details.
    expect(find.byKey(const Key('detail-play')), findsNothing);

    // An episode plays from there, and Back returns to the rows.
    await tester.tap(
      find.byKey(
        const ValueKey('channel-${'https://example.com/series/10.mkv'}'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close player'), findsOneWidget);
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
    // Back on the series' episodes, at the one just played.
    final episode = find.byKey(
      const ValueKey('channel-${'https://example.com/series/10.mkv'}'),
    );
    expect(episode, findsOneWidget);
    expect(find.text('EPISODE INFO'), findsOneWidget);

    // Past the guard that keeps the press which closed the player from
    // leaving the list as well.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 800)),
    );
    // Back leaves the episodes for the catalogue, open on the series, and
    // then the catalogue for the rows.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(episode, findsNothing);
    expect(find.text('SERIES INFO'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('SERIES INFO'), findsNothing);
    expect(find.byKey(const Key('browser-close')), findsNothing);
    expect(rowTitled('FAVOURITE CHANNELS'), findsOneWidget);
  });

  testWidgets('a live card plays straight away', (tester) async {
    matchOnThisIsolate();
    final store = await libraryWith();
    await store.toggleFavorite(live);
    await tester.binding.setSurfaceSize(const Size(1200, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('favorite-${'https://example.com/live/1.ts'}')),
    );
    await tester.pumpAndSettle();

    // A live channel has nothing worth describing, so it opens in the player.
    expect(find.byTooltip('Close player'), findsOneWidget);
    expect(find.text('MOVIE INFO'), findsNothing);

    // Leaving it lands back on the card it was started from, not on whatever
    // the rebuilt rows happen to put first.
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
    final card = find.byKey(
      const ValueKey('favorite-${'https://example.com/live/1.ts'}'),
    );
    expect(card, findsOneWidget);
    expect(Focus.of(tester.element(card)).hasPrimaryFocus, isTrue);
  });

  /// A library of films, every one of them part-way through, so that the
  /// In Progress row is longer than a screenful and can be scrolled along.
  Future<Library> longRowLibrary() async {
    final store = Library(await SharedPreferences.getInstance());
    final films = [
      for (var i = 1; i <= 8; i++)
        Channel(
          name: 'Film $i',
          url: 'https://example.com/movie/long-$i.mkv',
          group: 'Drama',
          kind: MediaKind.movie,
        ),
    ];
    await store.replace(films, 'example.com', account: account);
    await store.setBrowserOnStart(false);
    for (final film in films) {
      await store.recordProgress(
        film.url,
        const Duration(minutes: 20),
        const Duration(hours: 1),
      );
    }
    return store;
  }

  /// Where a row is scrolled to, read from the list inside it.
  double rowOffset(WidgetTester tester, String title) => tester
      .widget<ListView>(
        find.descendant(
          of: find.ancestor(
            of: find.text(title, skipOffstage: false),
            matching: find.byType(MediaRow, skipOffstage: false),
          ),
          matching: find.byType(ListView, skipOffstage: false),
        ),
      )
      .controller!
      .offset;

  Future<void> moveToFilm(WidgetTester tester, int film) async {
    final first = find.byKey(
      const ValueKey('card-https://example.com/movie/long-8.mkv'),
    );
    Focus.of(tester.element(first)).requestFocus();
    await tester.pumpAndSettle();
    for (var next = 7; next >= film; next--) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final card = find.byKey(
        ValueKey('card-https://example.com/movie/long-$next.mkv'),
      );
      expect(Focus.of(tester.element(card)).hasPrimaryFocus, isTrue);
    }
  }

  testWidgets('right promotes the next title into the expanded lead card', (
    tester,
  ) async {
    matchOnThisIsolate();
    asTelevision();
    final store = await longRowLibrary();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    final first = find.byKey(
      const ValueKey('card-https://example.com/movie/long-8.mkv'),
    );
    final next = find.byKey(
      const ValueKey('card-https://example.com/movie/long-7.mkv'),
    );
    final leadingLeft = tester.getTopLeft(first).dx;
    expect(
      tester.getSize(first).width,
      greaterThan(tester.getSize(next).width),
    );
    expect(
      find.descendant(
        of: find.descendant(
          of: first,
          matching: find.byKey(const ValueKey('expanded')),
        ),
        matching: find.text('Film 8'),
      ),
      findsOneWidget,
    );
    final synopsis = tester.widget<Text>(
      find.descendant(of: first, matching: find.text('All about Film 8.')),
    );
    expect(synopsis.maxLines, inInclusiveRange(2, 3));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    expect(Focus.of(tester.element(next)).hasPrimaryFocus, isTrue);
    expect(tester.getTopLeft(next).dx, closeTo(leadingLeft, 0.5));
    expect(
      tester.getSize(next).width,
      greaterThan(tester.getSize(first).width),
    );
    expect(
      find.descendant(
        of: find.descendant(
          of: next,
          matching: find.byKey(const ValueKey('expanded')),
        ),
        matching: find.text('Film 7'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('live rows keep compact cards', (tester) async {
    matchOnThisIsolate();
    asTelevision();
    final store = await libraryWith();
    await store.toggleFavorite(live);
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    MediaRow row(String title) => tester
        .widgetList<MediaRow>(find.byType(MediaRow, skipOffstage: false))
        .singleWhere((row) => row.title == title);
    expect(row('FAVOURITE CHANNELS').leadingActive, isFalse);
    expect(row('TRENDING MOVIES').leadingActive, isTrue);
    final trending = find.byWidget(row('TRENDING MOVIES'), skipOffstage: false);
    expect(
      tester
          .widgetList<MediaCard>(
            find.descendant(
              of: trending,
              matching: find.byType(MediaCard, skipOffstage: false),
              skipOffstage: false,
            ),
          )
          .every((card) => !card.expanded),
      isTrue,
      reason: 'an unfocused on-demand row must keep ordinary cards',
    );
  });

  testWidgets('right at the end of a row bounces rather than dropping a row', (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await longRowLibrary();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    // The row runs most recently watched first, so film 1 is its far end.
    final last = find.byKey(
      const ValueKey('card-https://example.com/movie/long-1.mkv'),
      skipOffstage: false,
    );
    await moveToFilm(tester, 1);
    final row = find.byType(MediaRow).first;
    final before = tester.getTopLeft(row);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    // Part way through the bounce the row has given ground.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(rowOffset(tester, 'IN PROGRESS'), greaterThan(0));
    // The highlight has stayed put rather than dropping onto the row below.
    expect(Focus.of(tester.element(last)).hasPrimaryFocus, isTrue);

    await tester.pumpAndSettle();
    // And the row has come back to where it was.
    expect(tester.getTopLeft(row), before);
    expect(Focus.of(tester.element(last)).hasPrimaryFocus, isTrue);
  });

  testWidgets("leaving a card's details lands back on it, row and all", (
    tester,
  ) async {
    matchOnThisIsolate();
    final store = await longRowLibrary();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(appWith(store));
    await tester.pumpAndSettle();

    // Remote navigation builds and scrolls to cards beyond the initial buffer.
    final card = find.byKey(
      const ValueKey('card-https://example.com/movie/long-2.mkv'),
      skipOffstage: false,
    );
    await moveToFilm(tester, 2);
    final offset = rowOffset(tester, 'IN PROGRESS');
    expect(offset, greaterThan(0));

    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('MOVIE INFO'), findsOneWidget);

    await tester.tap(find.byKey(const Key('detail-back')));
    await tester.pumpAndSettle();

    // The row is where it was left, and the card that was opened has the
    // highlight back rather than the head of the row taking it.
    expect(rowOffset(tester, 'IN PROGRESS'), offset);
    expect(Focus.of(tester.element(card)).hasPrimaryFocus, isTrue);
  });
}
