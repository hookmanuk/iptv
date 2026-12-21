import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/media_card.dart';
import 'package:iptv/playback.dart';
import 'package:iptv/subtitle_preferences.dart';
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
  final seriesRow = find.byKey(
    const ValueKey('channel-${'https://example.com/series/12'}'),
  );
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

  testWidgets('a film part-way through can be marked unwatched from In '
      'Progress', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    const film = Channel(
      name: 'Half Seen',
      url: 'https://example.com/movie/half.mkv',
      kind: MediaKind.movie,
    );
    await store.replace(const [film], 'Playlist');
    await store.setBrowserOnStart(false);
    await store.recordProgress(film.url, const Duration(minutes: 5), hour);
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();
    expect(find.text('IN PROGRESS', skipOffstage: false), findsOneWidget);

    final card = find.byWidgetPredicate(
      (widget) => widget is MediaCard && widget.channel.url == film.url,
    );
    await tester.longPress(card.first);
    await tester.pumpAndSettle();
    // Not finished, so it can be finished or forgotten.
    expect(find.text('Mark as watched'), findsOneWidget);
    await tester.tap(find.text('Mark as unwatched'));
    await tester.pumpAndSettle();

    expect(store.progressFor(film.url), isNull);
    expect(find.text('IN PROGRESS', skipOffstage: false), findsNothing);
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

  testWidgets('every episode receives its series subtitle preferences', (
    tester,
  ) async {
    final store = await makeLibrary();
    const saved = SubtitlePreferences(
      enabled: true,
      language: 'eng',
      name: 'English',
      textScale: 1.4,
      verticalPosition: 0.5,
    );
    await store.setSubtitlePreferences(series.url, saved);
    SubtitlePreferences? received;
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (_, _) async => episodes(2),
        playbackBuilder: (request) {
          received = request.subtitlePreferences;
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
    await tester.tap(episodeRow(2));
    await tester.pumpAndSettle();

    expect(received?.enabled, isTrue);
    expect(received?.language, 'eng');
    expect(received?.textScale, 1.4);
    expect(received?.verticalPosition, 0.5);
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

  testWidgets('a part-watched series says how many episodes are watched', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, count: 6);
    // Opening the series is what teaches the app which episodes it has.
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();

    final list = episodes(6);
    await store.markManyWatched([list[0].url, list[1].url, list[2].url]);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('browser-close')));
    await tester.pumpAndSettle();

    // Half-watched, the series is in the In Progress row, and its card says
    // how much of it is left.
    expect(
      find.descendant(
        of: find.byKey(ValueKey('card-${series.url}'), skipOffstage: false),
        matching: find.text('3/6 watched', skipOffstage: false),
        skipOffstage: false,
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
    final subtitleSelections = <String?>[];
    final subtitleAppearances = <(double, double)>[];
    var subtitleTracksSeeded = false;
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
            toggleSubtitles: () async {},
            selectSubtitle: (id) async => subtitleSelections.add(id),
            setSubtitleAppearance: (size, position) async =>
                subtitleAppearances.add((size, position)),
          );
          if (!subtitleTracksSeeded) {
            subtitleTracksSeeded = true;
            request.controller.updateSubtitleTracks(const [
              PlaybackSubtitleTrack(
                id: 'english',
                language: 'eng',
                name: 'English',
                selected: false,
              ),
              PlaybackSubtitleTrack(
                id: 'spanish',
                language: 'spa',
                name: 'Spanish',
                selected: false,
              ),
            ]);
          }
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
    await tester.tap(find.byTooltip('Subtitle settings'));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Spanish'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    expect(focusedContext, isNotNull);
    expect(
      find.ancestor(
        of: find.byElementPredicate(
          (element) => identical(element, focusedContext),
        ),
        matching: find.byType(Dialog),
      ),
      findsOneWidget,
      reason: 'the toolbar timeout must not steal focus from the dialog',
    );
    final fontFocus = tester
        .widget<Slider>(find.byKey(const Key('subtitle-font-size')))
        .focusNode!;
    final positionFocus = tester
        .widget<Slider>(find.byKey(const Key('subtitle-vertical-position')))
        .focusNode!;
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(
      fontFocus.hasPrimaryFocus,
      isTrue,
      reason: 'Down from the track list must focus the font-size slider',
    );
    final appearancesBeforeDown = subtitleAppearances.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(positionFocus.hasPrimaryFocus, isTrue);
    expect(
      subtitleAppearances.length,
      appearancesBeforeDown,
      reason: 'Down traverses instead of changing the font-size slider',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(fontFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(subtitleAppearances.length, appearancesBeforeDown + 1);
    await tester.tap(find.byKey(const ValueKey('subtitle-track-english')));
    await tester.drag(
      find.byKey(const Key('subtitle-font-size')),
      const Offset(80, 0),
    );
    await tester.drag(
      find.byKey(const Key('subtitle-vertical-position')),
      const Offset(80, 0),
    );
    final appearanceBeforeClose = subtitleAppearances.last;
    final appearancesBeforeClose = subtitleAppearances.length;
    await tester.tap(find.byTooltip('Close subtitle settings'));
    await tester.pumpAndSettle();
    expect(subtitleAppearances.length, appearancesBeforeClose + 1);
    expect(subtitleAppearances.last, appearanceBeforeClose);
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
    expect(subtitleSelections, ['english']);
    expect(subtitleAppearances, isNotEmpty);
    // Skipping leaves the picture clear, so the next press skips again.
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      0,
    );
  });

  group('In Progress', () {
    test('a film counts once more than a minute of it is watched', () async {
      SharedPreferences.setMockInitialValues({});
      final store = Library(await SharedPreferences.getInstance());
      const long = Channel(
        name: 'Long Film',
        url: 'https://example.com/movie/long.mkv',
        kind: MediaKind.movie,
      );
      const short = Channel(
        name: 'Short Film',
        url: 'https://example.com/movie/short.mkv',
        kind: MediaKind.movie,
      );
      await store.replace(const [long, short], 'Playlist');
      // Five minutes is a twentieth of nothing much in a two-and-a-half hour
      // film, and is still well past a change of mind.
      await store.recordProgress(
        long.url,
        const Duration(minutes: 5),
        const Duration(minutes: 150),
      );
      await store.recordProgress(
        short.url,
        const Duration(seconds: 50),
        const Duration(minutes: 10),
      );
      expect(store.inProgress(MediaKind.movie).map((item) => item.url), [
        long.url,
      ]);
      expect(store.inProgressAny().map((item) => item.url), [long.url]);
    });

    test('lists films past a minute and short of watched', () async {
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
      // Under a minute in is a title card and a change of mind, not progress.
      await store.recordProgress(barely, const Duration(seconds: 50), hour);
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

    test('puts the series with the newest episode release first', () async {
      final store = await makeLibrary();
      const firstSeries = Channel(
        name: 'First Series',
        url: 'https://example.com/series/21',
        kind: MediaKind.series,
        seriesId: '21',
      );
      const secondSeries = Channel(
        name: 'Second Series',
        url: 'https://example.com/series/22',
        kind: MediaKind.series,
        seriesId: '22',
      );
      await store.replace(const [firstSeries, secondSeries], 'Test');

      Channel episode(String seriesId, int number, String released) => Channel(
        name: 'Episode $number',
        url: 'https://example.com/series/$seriesId/$number.mkv',
        kind: MediaKind.movie,
        metadata: {'episode': 'true', 'released': released},
      );

      final firstEpisodes = [
        episode('21', 1, '2026-01-01'),
        episode('21', 2, '2026-01-08'),
      ];
      final secondEpisodes = [
        episode('22', 1, '2026-02-01'),
        episode('22', 2, '2026-02-08'),
      ];
      await store.rememberSeriesEpisodes(firstSeries.url, firstEpisodes);
      await store.rememberSeriesEpisodes(secondSeries.url, secondEpisodes);
      store.clock = () => DateTime(2026, 1, 10);
      await store.markWatched(secondEpisodes.first.url);
      store.clock = () => DateTime(2026, 1, 20);
      await store.markWatched(firstEpisodes.first.url);
      // First Series was watched more recently, but Second Series' next
      // episode aired later still, so it leads the TV queue.
      expect(store.inProgressSeries().map((item) => item.url), [
        secondSeries.url,
        firstSeries.url,
      ]);

      // Watching First Series after that episode aired brings it back ahead.
      store.clock = () => DateTime(2026, 2, 20);
      await store.recordProgress(
        firstEpisodes.last.url,
        const Duration(minutes: 20),
        hour,
      );
      expect(store.inProgressSeries().map((item) => item.url), [
        firstSeries.url,
        secondSeries.url,
      ]);
    });

    test('dates a series by its next episode, not its newest', () async {
      final store = await makeLibrary();
      const firstSeries = Channel(
        name: 'First Series',
        url: 'https://example.com/series/23',
        kind: MediaKind.series,
        seriesId: '23',
      );
      const secondSeries = Channel(
        name: 'Second Series',
        url: 'https://example.com/series/24',
        kind: MediaKind.series,
        seriesId: '24',
      );
      await store.replace(const [firstSeries, secondSeries], 'Test');

      Channel episode(String seriesId, int number, String released) => Channel(
        name: 'Episode $number',
        url: 'https://example.com/series/$seriesId/$number.mkv',
        kind: MediaKind.movie,
        metadata: {'episode': 'true', 'released': released},
      );

      final firstEpisodes = [
        episode('23', 1, '2026-01-01'),
        episode('23', 2, '2026-01-08'),
      ];
      final secondEpisodes = [
        episode('24', 1, '2026-01-01'),
        episode('24', 2, '2026-01-08'),
        episode('24', 3, '2026-03-01'),
      ];
      await store.rememberSeriesEpisodes(firstSeries.url, firstEpisodes);
      await store.rememberSeriesEpisodes(secondSeries.url, secondEpisodes);
      store.clock = () => DateTime(2026, 1, 10);
      await store.markWatched(secondEpisodes.first.url);
      store.clock = () => DateTime(2026, 1, 20);
      await store.markWatched(firstEpisodes.first.url);
      // Second Series has a newer episode, but the one to watch next in it
      // aired before First Series was last watched.
      expect(store.inProgressSeries().map((item) => item.url), [
        firstSeries.url,
        secondSeries.url,
      ]);

      // Catching up to the newest episode makes it the one that counts.
      store.clock = () => DateTime(2026, 1, 15);
      await store.markWatched(secondEpisodes[1].url);
      expect(store.inProgressSeries().map((item) => item.url), [
        secondSeries.url,
        firstSeries.url,
      ]);
    });

    test('keeps when progress was recorded across a restart', () async {
      final store = await makeLibrary();
      final parts = episodes(2);
      store.clock = () => DateTime(2026, 5, 6, 7, 8);
      await store.markWatched(parts.first.url);
      final restored = Library(await SharedPreferences.getInstance());
      expect(
        restored.progressFor(parts.first.url)?.at,
        DateTime(2026, 5, 6, 7, 8),
      );
    });

    test('gives the mixed queue the same series order as the TV one', () async {
      final store = await makeLibrary();
      const film = 'https://example.com/movie/9.mkv';
      const firstSeries = Channel(
        name: 'First Series',
        url: 'https://example.com/series/31',
        kind: MediaKind.series,
        seriesId: '31',
      );
      const secondSeries = Channel(
        name: 'Second Series',
        url: 'https://example.com/series/32',
        kind: MediaKind.series,
        seriesId: '32',
      );
      await store.replace(const [
        Channel(name: 'Film', url: film, kind: MediaKind.movie),
        firstSeries,
        secondSeries,
      ], 'Test');

      Channel episode(String seriesId, int number, String released) => Channel(
        name: 'Episode $number',
        url: 'https://example.com/series/$seriesId/$number.mkv',
        kind: MediaKind.movie,
        metadata: {'episode': 'true', 'released': released},
      );

      final firstEpisodes = [
        episode('31', 1, '2026-01-01'),
        episode('31', 2, '2026-01-08'),
      ];
      final secondEpisodes = [
        episode('32', 1, '2026-02-01'),
        episode('32', 2, '2026-02-08'),
      ];
      await store.rememberSeriesEpisodes(firstSeries.url, firstEpisodes);
      await store.rememberSeriesEpisodes(secondSeries.url, secondEpisodes);
      store.clock = () => DateTime(2026, 1, 15);
      await store.markWatched(secondEpisodes.first.url);
      await store.markWatched(firstEpisodes.first.url);
      // The film sits between the two series by recency, and stays there.
      await store.recordProgress(film, const Duration(minutes: 20), hour);
      await store.markWatched(firstEpisodes.first.url);

      expect(store.inProgressAny().map((item) => item.url), [
        secondSeries.url,
        film,
        firstSeries.url,
      ]);
      expect(
        store
            .inProgressAny()
            .where((item) => item.kind == MediaKind.series)
            .map((item) => item.url),
        store.inProgressSeries().map((item) => item.url),
      );
    });

    test('reports the newest dated episode of a series', () async {
      final store = await makeLibrary();
      const series = Channel(
        name: 'Series',
        url: 'https://example.com/series/41',
        kind: MediaKind.series,
        seriesId: '41',
      );
      await store.replace(const [series], 'Test');
      expect(store.latestEpisodeRelease(series.url), isNull);
      await store.rememberSeriesEpisodes(series.url, const [
        Channel(
          name: 'Episode 1',
          url: 'https://example.com/series/41/1.mkv',
          kind: MediaKind.movie,
          metadata: {'episode': 'true', 'released': '2026-09-09'},
        ),
        Channel(
          name: 'Episode 2',
          url: 'https://example.com/series/41/2.mkv',
          kind: MediaKind.movie,
          metadata: {'episode': 'true'},
        ),
      ]);
      expect(store.latestEpisodeRelease(series.url), DateTime(2026, 9, 9));
    });

    testWidgets('the category lists a part-watched series, not its episodes', (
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

      // The category mirrors the home screen's own In Progress row: the
      // series stands for itself, since what is left of one is a list of
      // episodes to pick from rather than a stream to resume.
      const row = ValueKey('channel-https://example.com/series/12');
      expect(find.byKey(row), findsOneWidget);
      // And it says how far through it the viewer is, as its card does.
      expect(
        find.descendant(
          of: find.byKey(row),
          matching: find.text('0/3 watched'),
        ),
        findsOneWidget,
      );
      // Its episodes are not listed beside it.
      expect(find.byKey(ValueKey('channel-${parts[0].url}')), findsNothing);
      expect(find.byKey(ValueKey('channel-${parts[1].url}')), findsNothing);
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

    // The bar comes up on play/pause rather than on the player behind it, so
    // a remote has somewhere to go from the first press, and OK pauses
    // rather than closing the player.
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'play pause');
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

    // The bar opens on play/pause.
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'play pause');

    // Up reaches the bar from every button, the close button at the far
    // right included: it sits beyond the track's own right edge, and used to
    // find nothing above it and drop the focus altogether.
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byTooltip('Close player'),
          matching: find.byType(Icon),
        ),
      ),
    ).requestFocus();
    await tester.pump();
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

    // Back in the episode list, on the first episode not watched — nothing
    // of the one just playing was recorded, so that is still the first.
    expect(episodeRow(1), findsOneWidget);
    expect(Focus.of(tester.element(episodeRow(1))).hasPrimaryFocus, isTrue);

    // A second press on the heels of the first belongs to leaving the player,
    // not to the list behind it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(episodeRow(1), findsOneWidget);
  });

  testWidgets('Back with the controls up puts them away, and the next leaves', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, stubPlayer: true);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    await tester.tap(episodeRow(2));
    await tester.pumpAndSettle();

    double controlsOpacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byIcon(Icons.play_circle_outline),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(controlsOpacity(), 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controlsOpacity(), 0);
    expect(episodeRow(1), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(episodeRow(1), findsOneWidget);
  });

  testWidgets('the release of a Back that left the player is claimed', (
    tester,
  ) async {
    final store = await makeLibrary();
    await pumpAndOpenSeries(tester, store, stubPlayer: true);
    await tester.tap(seriesRow);
    await tester.pumpAndSettle();
    await tester.tap(episodeRow(2));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // The press closes the player; its release only arrives afterwards.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(episodeRow(1), findsOneWidget);
    // Unclaimed, Android would make it a second Back, out of the series.
    expect(await tester.sendKeyUpEvent(LogicalKeyboardKey.escape), isTrue);
    await tester.pumpAndSettle();
    expect(episodeRow(1), findsOneWidget);

    // A Back the player did not take keeps its release for Android.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    expect(await tester.sendKeyUpEvent(LogicalKeyboardKey.escape), isFalse);
  });

  testWidgets('leaving keeps the player, stopped, for the next video', (
    tester,
  ) async {
    final store = await makeLibrary();
    var players = 0;
    PlaybackRequest? request;
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (_, _) async => episodes(4),
        playbackBuilder: (value) {
          request = value;
          return _CountedPlayer(onCreated: () => players++);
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

    await tester.tap(episodeRow(2));
    await tester.pumpAndSettle();
    expect(request!.active, isTrue);
    await tester.pump(const Duration(seconds: 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // Back in the list, the player stopped and out of sight, not taken down.
    expect(episodeRow(1), findsOneWidget);
    expect(request!.active, isFalse);
    expect(find.byType(_CountedPlayer), findsNothing);
    expect(find.byType(_CountedPlayer, skipOffstage: false), findsOneWidget);

    await tester.tap(episodeRow(3));
    await tester.pumpAndSettle();
    expect(request!.active, isTrue);
    expect(request!.channel.url, episodes(4)[2].url);
    expect(players, 1);
  });

  group('leaving an episode', () {
    /// Opens the series in the browser with a player stub that hands back
    /// the request, so a test can report progress and the end of the stream.
    Future<PlaybackRequest Function()> openWithPlayer(
      WidgetTester tester,
      Library store,
    ) async {
      PlaybackRequest? request;
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          seriesLoader: (_, _) async => episodes(4),
          playbackBuilder: (value) {
            request = value;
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
      return () => request!;
    }

    bool focused(WidgetTester tester, Finder row) =>
        Focus.of(tester.element(row)).hasPrimaryFocus;

    testWidgets('a finished episode returns to the list on the next one', (
      tester,
    ) async {
      final store = await makeLibrary();
      final request = await openWithPlayer(tester, store);
      await tester.tap(episodeRow(1));
      await tester.pumpAndSettle();

      request().onProgress(hour, hour);
      request().onCompleted();
      await tester.pumpAndSettle();

      expect(store.isWatched(episodes(4).first.url), isTrue);
      expect(episodeRow(2), findsOneWidget);
      expect(focused(tester, episodeRow(2)), isTrue);

      // A Back meant for the player, landing just after it closed itself,
      // does not take the viewer out of the series as well.
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(focused(tester, episodeRow(2)), isTrue);
    });

    testWidgets('an episode played from the home details ends in the list', (
      tester,
    ) async {
      final store = await makeLibrary();
      await store.rememberSeriesEpisodes(series.url, episodes(4));
      await store.markWatched(episodes(4).first.url);
      PlaybackRequest? request;
      await tester.binding.setSurfaceSize(const Size(1400, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          seriesLoader: (_, _) async => episodes(4),
          playbackBuilder: (value) {
            request = value;
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byWidgetPredicate(
        (widget) => widget is MediaCard && widget.channel.url == series.url,
        skipOffstage: false,
      );
      await tester.ensureVisible(card.first);
      await tester.pumpAndSettle();
      await tester.tap(card.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-back')), findsOneWidget);
      await tester.tap(episodeRow(2));
      await tester.pumpAndSettle();

      request!.onProgress(const Duration(minutes: 55), hour);
      await tester.pump(const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // The details stood down for the catalogue's own series list.
      expect(find.byKey(const Key('detail-back')), findsNothing);
      expect(focused(tester, episodeRow(3)), isTrue);
    });

    testWidgets('an episode far down a series, played from the home '
        'details, ends on the next one in the list', (tester) async {
      final store = await makeLibrary();
      await store.rememberSeriesEpisodes(series.url, episodes(30));
      await store.markManyWatched([
        for (final episode in episodes(30).take(19)) episode.url,
      ]);
      PlaybackRequest? request;
      await tester.binding.setSurfaceSize(const Size(1400, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          seriesLoader: (_, _) async => episodes(30),
          playbackBuilder: (value) {
            request = value;
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byWidgetPredicate(
        (widget) => widget is MediaCard && widget.channel.url == series.url,
        skipOffstage: false,
      );
      await tester.ensureVisible(card.first);
      await tester.pumpAndSettle();
      await tester.tap(card.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-back')), findsOneWidget);
      // The details open on the episode to watch next, far down the list.
      await tester.tap(episodeRow(20));
      await tester.pumpAndSettle();

      request!.onProgress(const Duration(minutes: 57), hour);
      await tester.pump(const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // In the catalogue's list, scrolled down to the episode after it —
      // not left at the head of the list with its back arrow focused.
      expect(find.byKey(const Key('detail-back')), findsNothing);
      expect(focused(tester, episodeRow(21)), isTrue);
    });

    testWidgets('leaving far enough in moves on to the next episode', (
      tester,
    ) async {
      final store = await makeLibrary();
      final request = await openWithPlayer(tester, store);
      await tester.tap(episodeRow(2));
      await tester.pumpAndSettle();

      request().onProgress(const Duration(minutes: 55), hour);
      await tester.pump(const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(focused(tester, episodeRow(3)), isTrue);
    });

    testWidgets('leaving part way through stays on that episode', (
      tester,
    ) async {
      final store = await makeLibrary();
      final request = await openWithPlayer(tester, store);
      await tester.tap(episodeRow(2));
      await tester.pumpAndSettle();

      request().onProgress(const Duration(minutes: 20), hour);
      await tester.pump(const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(focused(tester, episodeRow(2)), isTrue);
    });
  });

  test('a series nobody has set subtitles for starts small and low', () async {
    final store = await makeLibrary();
    expect(
      store.subtitlePreferencesFor(series.url),
      isA<SubtitlePreferences>()
          .having((value) => value.textScale, 'textScale', 0.8)
          .having((value) => value.verticalPosition, 'position', 0.8),
    );
    // A film keeps the source's own placement.
    expect(
      store.subtitlePreferencesFor('https://example.com/live/1.ts').textScale,
      1.0,
    );
    // What was chosen for a series stands.
    await store.setSubtitlePreferences(
      series.url,
      const SubtitlePreferences(textScale: 1.2),
    );
    expect(store.subtitlePreferencesFor(series.url).textScale, 1.2);
  });
}

/// A stand-in player that says when it is created, so a test can tell a
/// player kept from one built afresh.
class _CountedPlayer extends StatefulWidget {
  const _CountedPlayer({required this.onCreated});
  final VoidCallback onCreated;

  @override
  State<_CountedPlayer> createState() => _CountedPlayerState();
}

class _CountedPlayerState extends State<_CountedPlayer> {
  @override
  void initState() {
    super.initState();
    widget.onCreated();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
