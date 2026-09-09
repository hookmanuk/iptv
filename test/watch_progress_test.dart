import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/playback.dart';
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
    series,
  ];

  /// The row in the list, rather than any text that matches it: the pane
  /// beside the browser shows the highlighted item's name and plot as well.
  final seriesRow = find.byKey(const ValueKey('channel-${'https://example.com/series/12'}'));
  Finder episodeRow(int number) =>
      find.byKey(ValueKey('channel-https://example.com/series/1$number.mkv'));

  List<Channel> episodes(int count) => [
    for (var i = 1; i <= count; i++)
      Channel(
        name: 'Episode $i',
        url: 'https://example.com/series/1$i.mkv',
        group: 'Season 1',
        kind: MediaKind.movie,
      ),
  ];
  const hour = Duration(hours: 1);

  Future<Library> makeLibrary() async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(catalogue, 'example.com', account: account);
    // These tests start from the home screen, so the browser is left closed
    // rather than opening with the app as it does by default.
    await store.setBrowserOnStart(false);
    return store;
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

  Future<void> pumpAndOpenSeries(
    WidgetTester tester,
    Library store, {
    int count = 4,
    bool stubPlayer = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (_, _) async => episodes(count),
        // media_kit has no native player under test, so the screen around it
        // can only be exercised with the video surface stubbed out.
        playbackBuilder: stubPlayer ? (_) => const SizedBox.shrink() : null,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
  }

  group('resume selection', () {
    test('an unstarted series offers the first episode', () async {
      final store = await makeLibrary();
      expect(store.resumeIndex(episodes(4)), 0);
    });

    test('a part-watched episode is offered again', () async {
      final store = await makeLibrary();
      final list = episodes(4);
      // Half way through the second episode.
      await store.recordProgress(
        list[1].url,
        const Duration(minutes: 30),
        hour,
      );
      expect(store.resumeIndex(list), 1);
      expect(store.resumePoint(list[1].url), const Duration(minutes: 30));
    });

    test('past the threshold it moves to the next episode', () async {
      final store = await makeLibrary();
      final list = episodes(4);
      await store.recordProgress(
        list[1].url,
        const Duration(minutes: 55),
        hour,
      );
      expect(store.isWatched(list[1].url), isTrue);
      expect(store.resumeIndex(list), 2);
      // Nothing to resume in a finished episode.
      expect(store.resumePoint(list[1].url), isNull);
    });

    test('a finished last episode stays selected', () async {
      final store = await makeLibrary();
      final list = episodes(4);
      await store.recordProgress(list.last.url, hour, hour);
      expect(store.resumeIndex(list), 3);
    });

    test('progress survives a restart and live streams are ignored', () async {
      final store = await makeLibrary();
      final list = episodes(4);
      await store.recordProgress(
        list[0].url,
        const Duration(minutes: 20),
        hour,
      );
      // A live stream reports no duration, so there is nothing to record.
      await store.recordProgress(
        'https://example.com/live/1.ts',
        const Duration(minutes: 5),
        Duration.zero,
      );

      final restored = Library(store.preferences);
      expect(restored.progressFor(list[0].url)?.fraction, closeTo(0.333, 0.01));
      expect(restored.progressFor('https://example.com/live/1.ts'), isNull);
    });

    test('marking watched and unwatched moves the resume point', () async {
      final store = await makeLibrary();
      final list = episodes(4);
      await store.markWatched(list[0].url);
      expect(store.isWatched(list[0].url), isTrue);
      expect(store.resumeIndex(list), 1);

      await store.markUnwatched(list[0].url);
      expect(store.isWatched(list[0].url), isFalse);
      expect(store.resumeIndex(list), 0);
    });
  });

  testWidgets(
    'a series can be favourited from the browser without opening it',
    (tester) async {
      final store = await makeLibrary();
      await pumpAndOpenSeries(tester, store);

      // The star on a series row is a focus stop of its own, so a remote can
      // reach it rather than only being able to open the episodes.
      await tester.tap(find.byTooltip('Add series to favourites'));
      await tester.pumpAndSettle();
      expect(store.favorites, [series.url]);
      // Favouriting did not drill into the series.
      expect(find.text('Episode 1'), findsNothing);
    },
  );

  testWidgets('the menu button favourites a series from the browser', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store);

    Focus.of(
      tester.element(
        find.byKey(
          const ValueKey('channel-${'https://example.com/series/12'}'),
        ),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add series to favourites'));
    await tester.pumpAndSettle();
    expect(store.favorites, [series.url]);
  });

  testWidgets('favouriting an episode favourites the whole series', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    expect(episodeRow(1), findsOneWidget);

    await tester.tap(find.byTooltip('Add series to favourites').first);
    await tester.pumpAndSettle();
    // The series is favourited, not the episode.
    expect(store.favorites, [series.url]);
  });

  testWidgets('the episode list opens on the next unwatched episode', (
    tester,
  ) async {
    final store = await makeLibrary();
    final list = episodes(4);
    await store.markWatched(list[0].url);
    await store.recordProgress(list[1].url, const Duration(minutes: 30), hour);
    await pumpAndOpenSeries(tester, store);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    // Episode 2 is part-watched, so it is offered again rather than skipped.
    expect(find.text('Resume'), findsOneWidget);
    final resumed = find.byKey(
      const ValueKey('channel-https://example.com/series/12.mkv'),
    );
    expect(Focus.of(tester.element(resumed)).hasPrimaryFocus, isTrue);
  });

  testWidgets('an episode description is kept back until it is asked for', (
    tester,
  ) async {
    const spoiler = 'Someone dies at the end.';
    const withPlot = Channel(
      name: 'Episode 1',
      url: 'https://example.com/series/11.mkv',
      group: 'Season 1',
      kind: MediaKind.movie,
      metadata: {'episode': 'true', 'plot': spoiler},
    );
    final store = await makeLibrary();
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(library: store, seriesLoader: (_, _) async => const [withPlot]),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    Future<void> openInfo() async {
      Focus.of(tester.element(episodeRow(1))).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Episode info'));
      await tester.pumpAndSettle();
    }

    await openInfo();
    // An episode's own description gives away the episode being watched.
    expect(find.text(spoiler), findsNothing);
    expect(find.textContaining('descriptions are hidden'), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await store.setShowEpisodePlots(true);
    await tester.pumpAndSettle();
    await openInfo();
    expect(find.text(spoiler), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('an episode menu marks it watched and unwatched', (tester) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    final first = find.byKey(
      const ValueKey('channel-https://example.com/series/11.mkv'),
    );
    Focus.of(tester.element(first)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as watched'));
    await tester.pumpAndSettle();
    expect(store.isWatched('https://example.com/series/11.mkv'), isTrue);

    // The list now offers the following episode instead.
    expect(find.text('Next up'), findsOneWidget);

    Focus.of(tester.element(first)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as unwatched'));
    await tester.pumpAndSettle();
    expect(store.isWatched('https://example.com/series/11.mkv'), isFalse);
  });

  testWidgets('a resume episode below the fold is scrolled to and focused', (
    tester,
  ) async {
    final store = await makeLibrary();
    final list = episodes(30);
    // Everything up to episode 19 is finished, so episode 20 is next up and
    // sits well past the bottom of the viewport.
    for (var i = 0; i < 19; i++) {
      await store.markWatched(list[i].url);
    }
    await pumpAndOpenSeries(tester, store, count: 30);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    final target = find.byKey(ValueKey('channel-${list[19].url}'));
    expect(target, findsOneWidget, reason: 'the row must be built to focus it');
    expect(Focus.of(tester.element(target)).hasPrimaryFocus, isTrue);
    expect(find.text('Next up'), findsOneWidget);
    // The top of the list is no longer on screen.
    expect(find.byKey(ValueKey('channel-${list.first.url}')), findsNothing);
  });

  testWidgets('the player favourites the series behind the episode', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, stubPlayer: true);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    await tester.tap(episodeRow(1));
    await tester.pumpAndSettle();

    // The star in the player acts on the series, not the single episode.
    await tester.tap(find.byTooltip('Add series to favourites'));
    await tester.pump();
    expect(store.favorites, [series.url]);

    await tester.tap(find.byTooltip('Remove series from favourites'));
    await tester.pump();
    expect(store.favorites, isEmpty);
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('a film in the player favourites itself', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.setBrowserOnStart(false);
    const film = Channel(
      name: 'A Film',
      url: 'https://example.com/movie/7.mkv',
      kind: MediaKind.movie,
    );
    await store.replace(const [film], 'example.com', account: account);
    await tester.pumpWidget(
      IptvApp(library: store, playbackBuilder: (_) => const SizedBox.shrink()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    await openRow(
      tester,
      find.byKey(const ValueKey('channel-https://example.com/movie/7.mkv')),
    );

    await tester.tap(find.byTooltip('Add to favourites'));
    await tester.pump();
    expect(store.favorites, [film.url]);
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('the player controls fade out and come back on a key press', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, stubPlayer: true);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    await tester.tap(episodeRow(1));
    await tester.pumpAndSettle();

    double opacity() =>
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    expect(opacity(), 1);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    // Hidden controls must not hold focus where a remote could hit them.
    expect(
      Focus.of(tester.element(find.byTooltip('Close player'))).hasPrimaryFocus,
      isFalse,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(opacity(), 1);
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('the player resumes a part-watched episode', (tester) async {
    final store = await makeLibrary();
    final list = episodes(4);
    await store.recordProgress(list[0].url, const Duration(minutes: 20), hour);
    Duration? started;
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (_, _) async => episodes(4),
        playbackBuilder: (request) {
          started = request.startAt;
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    await tester.tap(episodeRow(1));
    await tester.pumpAndSettle();

    expect(started, const Duration(minutes: 20));
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('the menu marks every episode up to the chosen one', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, count: 6);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    final list = episodes(6);
    final fourth = find.byKey(ValueKey('channel-${list[3].url}'));
    Focus.of(tester.element(fourth)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark all up to here as watched'));
    await tester.pumpAndSettle();

    // Everything through the fourth episode, and nothing after it.
    for (var i = 0; i < 4; i++) {
      expect(store.isWatched(list[i].url), isTrue, reason: 'episode ${i + 1}');
    }
    expect(store.isWatched(list[4].url), isFalse);
    expect(store.resumeIndex(list), 4);
  });

  testWidgets('the series menu starts the whole series over', (tester) async {
    final store = await makeLibrary();
    final list = episodes(4);
    await store.recordProgress(list[0].url, hour, hour);
    await store.recordProgress(list[1].url, const Duration(minutes: 20), hour);
    // Opening the series is what tells the app which episodes it has.
    await pumpAndOpenSeries(tester, store);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('series-back')));
    await tester.pumpAndSettle();

    Focus.of(tester.element(seriesRow)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark all as unwatched'));
    await tester.pumpAndSettle();

    for (final episode in list) {
      expect(store.progressFor(episode.url), isNull, reason: episode.name);
    }
    expect(store.isWatched(list[0].url), isFalse);
    expect(store.resumeIndex(list), 0);
    expect(store.seriesWatchCount(series.url), (0, 4));

    // Nothing left to forget, so the option is not offered again.
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Mark all as unwatched'), findsNothing);
    expect(find.text('Series info'), findsOneWidget);
  });

  testWidgets('an unopened series offers nothing to start over', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store);

    Focus.of(tester.element(seriesRow)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();

    expect(find.text('Mark all as unwatched'), findsNothing);
  });

  testWidgets('the first episode offers no mark-all-previous option', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    Focus.of(
      tester.element(find.byKey(ValueKey('channel-${episodes(4).first.url}'))),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Mark all up to here as watched'), findsNothing);
  });

  testWidgets('a favourited series tile shows how many episodes are watched', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, count: 6);
    // Opening the series is what teaches the app which episodes it has.
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    final list = episodes(6);
    await store.toggleFavorite(series);
    await store.markManyWatched([list[0].url, list[1].url, list[2].url]);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('browser-close')));
    await tester.pumpAndSettle();
    // On the favourite's own card: half-watched, the series is also in the
    // In Progress row, which says the same of it there.
    expect(
      find.descendant(
        of: find.byKey(ValueKey('favorite-${series.url}')),
        matching: find.text('3/6 watched'),
      ),
      findsOneWidget,
    );

    // The count is remembered without asking the provider again.
    final restored = Library(store.preferences);
    expect(restored.seriesWatchCount(series.url), (3, 6));
    expect(restored.seriesWatchCount('https://example.com/series/99'), isNull);
  });

  testWidgets('the info menu shows provider details for a series', (
    tester,
  ) async {
    final store = await makeLibrary();
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (_, _) async => episodes(4),
        infoLoader: (_, channel) async => const MediaInfo(
          plot: 'A restaurant drama.',
          genre: 'Comedy Drama',
          released: '2022-06-23',
          cast: 'Someone, Someone Else',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV'));
    await tester.pumpAndSettle();

    Focus.of(
      tester.element(find.byKey(ValueKey('channel-${series.url}'))),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Series info'));
    await tester.pumpAndSettle();

    Finder inDialog(Finder matching) =>
        find.descendant(of: find.byType(AlertDialog), matching: matching);
    expect(inDialog(find.text('A restaurant drama.')), findsOneWidget);
    expect(inDialog(find.textContaining('Comedy Drama')), findsOneWidget);
    // The provider's own '2022-06-23' is shown as a date, not as it was sent.
    expect(inDialog(find.textContaining('23 Jun 2022')), findsOneWidget);
    // Local facts show even without the provider.
    expect(find.textContaining('Series'), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('a failed stream retries on the remote OK button', (
    tester,
  ) async {
    final store = await makeLibrary();
    var tokens = <int>[];
    late void Function(bool) reportError;
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        playbackBuilder: (request) {
          tokens.add(request.retryToken);
          reportError = request.onErrorChanged;
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('channel-https://example.com/live/1.ts')),
    );
    await tester.pumpAndSettle();
    expect(tokens.last, 0);

    // The stream fails: controls stay up rather than fading away.
    reportError(true);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1,
    );

    // OK reopens the stream, wherever focus happens to be.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(tokens.last, 1);
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('player buttons and remote keys control playback', (
    tester,
  ) async {
    final store = await makeLibrary();
    var toggles = 0;
    var subtitleToggles = 0;
    final seeks = <Duration>[];
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        playbackBuilder: (request) {
          request.controller.bind(
            togglePlayback: () async => toggles++,
            seekBy: (delta) async => seeks.add(delta),
            toggleSubtitles: () async => subtitleToggles++,
          );
          request.controller.update(subtitlesAvailable: true);
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('channel-https://example.com/live/1.ts')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Pause'));
    await tester.tap(find.byTooltip('Back 30 seconds'));
    await tester.tap(find.byTooltip('Forward 30 seconds'));
    await tester.tap(find.byTooltip('Turn subtitles on'));
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
    // While the control bar is up the directional buttons belong to it: a
    // remote has no other way to move between its buttons.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(seeks, const [Duration(seconds: -30), Duration(seconds: 30)]);

    // Once it has faded, they skip through the stream instead.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(toggles, 2);
    expect(seeks, const [
      Duration(seconds: -30),
      Duration(seconds: 30),
      Duration(seconds: -30),
      Duration(seconds: 30),
    ]);
    expect(subtitleToggles, 1);
    // Skipping leaves the picture clear, so the next press skips again.
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      0,
    );
  });

  group('In Progress', () {
    test('lists films past five per cent and short of watched', () async {
      final store = await makeLibrary();
      const started = 'https://example.com/movie/7.mkv';
      const barely = 'https://example.com/movie/8.mkv';
      const finished = 'https://example.com/movie/9.mkv';
      await store.replace(const [
        Channel(name: 'Started', url: started, kind: MediaKind.movie),
        Channel(name: 'Barely', url: barely, kind: MediaKind.movie),
        Channel(name: 'Finished', url: finished, kind: MediaKind.movie),
      ], 'Test');
      await store.recordProgress(started, const Duration(minutes: 30), hour);
      // Two minutes in is a title card and a change of mind, not progress.
      await store.recordProgress(barely, const Duration(minutes: 2), hour);
      await store.recordProgress(finished, const Duration(minutes: 55), hour);

      expect(store.inProgress(MediaKind.movie).map((channel) => channel.url), [
        started,
      ]);
    });

    test('lists episodes rather than the series they came from', () async {
      final store = await makeLibrary();
      const series = 'https://example.com/series/12';
      final parts = episodes(3);
      await store.rememberSeriesEpisodes(series, parts);
      await store.recordProgress(
        parts[1].url,
        const Duration(minutes: 20),
        hour,
      );
      await store.recordProgress(
        parts[2].url,
        const Duration(minutes: 58),
        hour,
      );

      final open = store.inProgress(MediaKind.series);
      expect(open.map((channel) => channel.url), [parts[1].url]);
      // The series itself is not what carrying on means.
      expect(open.map((channel) => channel.url), isNot(contains(series)));
      expect(store.seriesForEpisode(parts[1].url)?.url, series);
    });

    test('puts the most recently watched first', () async {
      final store = await makeLibrary();
      const first = 'https://example.com/movie/7.mkv';
      const second = 'https://example.com/movie/8.mkv';
      await store.replace(const [
        Channel(name: 'First', url: first, kind: MediaKind.movie),
        Channel(name: 'Second', url: second, kind: MediaKind.movie),
      ], 'Test');
      await store.recordProgress(first, const Duration(minutes: 20), hour);
      await store.recordProgress(second, const Duration(minutes: 20), hour);
      expect(store.inProgress(MediaKind.movie).map((c) => c.url), [
        second,
        first,
      ]);
    });

    testWidgets('the category lists a part-watched episode by its series', (
      tester,
    ) async {
      final store = await makeLibrary();
      final parts = episodes(3);
      await store.rememberSeriesEpisodes(
        'https://example.com/series/12',
        parts,
      );
      await store.recordProgress(
        parts[1].url,
        const Duration(minutes: 20),
        const Duration(hours: 1),
      );
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(IptvApp(library: store));
      await tester.pumpAndSettle();
      // Nothing is starred, so the rows open on In Progress further down the
      // home screen and the heading has scrolled off the top with them.
      await tester.scrollUntilVisible(
        find.byKey(const Key('browser-toggle'), skipOffstage: false),
        -300,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('browser-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TV'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('In Progress').last);
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('channel-${parts[1].url}')), findsOneWidget);
      // The episode alone says little, so the row names its series.
      expect(
        find.descendant(
          of: find.byKey(ValueKey('channel-${parts[1].url}')),
          matching: find.text('A Series'),
        ),
        findsOneWidget,
      );
      // The series itself is not offered here, nor are its other episodes.
      expect(find.byKey(ValueKey('channel-${parts[0].url}')), findsNothing);
      expect(
        find.byKey(const ValueKey('channel-https://example.com/series/12')),
        findsNothing,
      );
    });
  });

  testWidgets('the controls open with a button focused for the remote', (
    tester,
  ) async {
    final store = await makeLibrary();
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(library: store, playbackBuilder: (_) => const SizedBox.shrink()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('channel-https://example.com/live/1.ts')),
    );
    await tester.pumpAndSettle();

    // The bar comes up on a button rather than on the player behind it, so a
    // remote has somewhere to go from the first press.
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'close player');
    final opened = FocusManager.instance.primaryFocus;

    // Left moves along the bar rather than doing nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(opened));
    expect(FocusManager.instance.primaryFocus, isNotNull);

    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('a remote scrubs the bar with left and right', (tester) async {
    final store = await makeLibrary();
    late PlaybackController controller;
    final seeks = <Duration>[];
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        playbackBuilder: (request) {
          controller = request.controller;
          request.controller.bind(
            togglePlayback: () async {},
            seekBy: (_) async {},
            seekTo: (target) async => seeks.add(target),
            toggleSubtitles: () async {},
          );
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('channel-https://example.com/live/1.ts')),
    );
    await tester.pumpAndSettle();
    controller.reportPosition(
      const Duration(minutes: 10),
      const Duration(hours: 1, minutes: 40),
    );
    await tester.pump();

    // Up reaches the bar from every button, the close button at the far
    // right included: it sits beyond the track's own right edge, and used to
    // find nothing above it and drop the focus altogether.
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'close player');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'seek bar');

    // Down goes back to the button the bar was reached from.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'close player');

    // And up reaches the bar again from a button along the row, not only
    // from the one it was left by.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('seek bar'));
    expect(FocusManager.instance.primaryFocus, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'seek bar');

    // A hundredth of a 100-minute film is a minute a press, and the clock
    // follows the presses rather than the stream.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('12:00'), findsOneWidget);
    expect(seeks, isEmpty);

    // The seek waits for the presses to stop, so a scrub across a film is
    // one seek rather than one per press.
    await tester.pump(const Duration(milliseconds: 800));
    expect(seeks, const [Duration(minutes: 12)]);

    // Back the other way, committed by OK rather than by waiting.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(seeks.last, const Duration(minutes: 11));

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('the player shows how far through and how long is left', (
    tester,
  ) async {
    final store = await makeLibrary();
    late PlaybackController controller;
    final seeks = <Duration>[];
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        playbackBuilder: (request) {
          controller = request.controller;
          request.controller.bind(
            togglePlayback: () async {},
            seekBy: (_) async {},
            seekTo: (target) async => seeks.add(target),
            toggleSubtitles: () async {},
          );
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('channel-https://example.com/live/1.ts')),
    );
    await tester.pumpAndSettle();

    // A live stream reports no length, so there is nothing to measure.
    expect(find.byKey(const Key('playback-progress')), findsNothing);

    const duration = Duration(hours: 1, minutes: 30);
    controller.reportPosition(const Duration(minutes: 3, seconds: 5), duration);
    await tester.pump();
    final bar = find.byKey(const Key('playback-progress'));
    expect(tester.widget<Slider>(bar).value, closeTo(185 / 5400, 0.0001));
    expect(find.text('3:05'), findsOneWidget);
    expect(find.text('-1:26:55'), findsOneWidget);

    // Dragging the bar seeks, and the clocks follow the drag rather than
    // waiting for the player to report arriving.
    final track = tester.getRect(bar);
    await tester.dragFrom(
      track.centerLeft + Offset(track.width * 185 / 5400, 0),
      Offset(track.width / 2, 0),
    );
    await tester.pumpAndSettle();
    expect(seeks, hasLength(1));
    // Roughly the middle: the slider insets its track by the thumb's radius,
    // so the drag does not map exactly onto the row's own width.
    expect(seeks.single.inMinutes, closeTo(45, 5));
    expect(find.text(formatPlaybackTime(seeks.single)), findsOneWidget);

    // The bar lets go once the player reports it got there.
    controller.reportPosition(seeks.single, duration);
    await tester.pump();
    controller.reportPosition(duration - const Duration(minutes: 1), duration);
    await tester.pump();
    expect(find.text('-1:00'), findsOneWidget);

    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('Back leaves the player in one press and keeps the browser', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, stubPlayer: true);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    await tester.tap(episodeRow(2));
    await tester.pumpAndSettle();

    // The controls have faded, which used to spend the first Back on bringing
    // them back and the second on the screen behind the player.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    // Escape stands in for the remote's Back, which the test binding has no
    // physical key for; the player treats the two the same.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // Back in the episode list, on the episode that was just playing.
    expect(episodeRow(1), findsOneWidget);
    final played = find.byKey(
      const ValueKey('channel-https://example.com/series/12.mkv'),
    );
    expect(Focus.of(tester.element(played)).hasPrimaryFocus, isTrue);

    // A second press on the heels of the first belongs to leaving the player,
    // not to the list behind it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(episodeRow(1), findsOneWidget);
  });

  testWidgets(
    'a favourited series tile opens its episodes from the home grid',
    (tester) async {
      final store = await makeLibrary();
      await store.toggleFavorite(series);
      final list = episodes(4);
      await store.markWatched(list[0].url);
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(library: store, seriesLoader: (_, _) async => episodes(4)),
      );
      await tester.pumpAndSettle();

      // The home grid holds the series, not its episodes.
      await tester.tap(
        find.byKey(const ValueKey('favorite-https://example.com/series/12')),
      );
      await tester.pumpAndSettle();

      expect(episodeRow(2), findsOneWidget);
      expect(find.text('Next up'), findsOneWidget);
      final resumed = find.byKey(
        const ValueKey('channel-https://example.com/series/12.mkv'),
      );
      expect(Focus.of(tester.element(resumed)).hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('marking a series watched marks every episode', (tester) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store);

    // The series has never been opened, so its episodes are fetched first.
    await tester.longPress(
      find.descendant(of: seriesRow, matching: find.text('A Series')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as watched'));
    await tester.pumpAndSettle();

    for (final episode in episodes(4)) {
      expect(store.isWatched(episode.url), isTrue, reason: episode.url);
    }
    expect(store.isSeriesWatched(series.url), isTrue);

    // Nothing left to mark, so the menu stops offering it.
    await tester.longPress(
      find.descendant(of: seriesRow, matching: find.text('A Series')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mark as watched'), findsNothing);
    expect(find.text('Mark all as unwatched'), findsOneWidget);
  });
}
