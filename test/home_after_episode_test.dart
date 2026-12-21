// Coming back from an episode leaves the catalogue open on its series. The
// rows beside it, and a series card opened from them, still behave: one list
// of the series' episodes at a time, and the remote moves up and down the
// rows as it should afterwards.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/media_card.dart';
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
  final channels = [
    for (var i = 1; i <= 6; i++)
      Channel(name: 'Channel $i', url: 'https://example.com/live/$i.ts'),
  ];
  final films = [
    for (var i = 1; i <= 6; i++)
      Channel(
        name: 'Film $i',
        url: 'https://example.com/movie/$i.mkv',
        kind: MediaKind.movie,
      ),
  ];
  List<Channel> episodes() => [
    for (var i = 1; i <= 8; i++)
      Channel(
        name: 'Episode $i',
        url: 'https://example.com/series/1$i.mkv',
        group: 'Season 1',
        kind: MediaKind.movie,
      ),
  ];
  Finder episodeRow(int number, {bool skipOffstage = true}) => find.byKey(
    ValueKey('channel-https://example.com/series/1$number.mkv'),
    skipOffstage: skipOffstage,
  );
  const hour = Duration(hours: 1);

  String? focusedCard() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<MediaCard>()
      ?.channel
      .name;

  testWidgets('the rows still work after coming back from an episode', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(
      [...channels, ...films, series],
      'example.com',
      account: account,
    );
    for (final channel in channels.take(4)) {
      await store.toggleFavorite(channel);
    }
    await store.rememberSeriesEpisodes(series.url, episodes());
    await store.markManyWatched([episodes()[0].url, episodes()[1].url]);
    await store.recordProgress(films[0].url, const Duration(minutes: 20), hour);
    await store.setBrowserOnStart(false);
    PlaybackRequest? request;
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        seriesLoader: (_, _) async => episodes(),
        infoLoader: (_, channel) async =>
            MediaInfo(plot: 'All about ${channel.name}.'),
        playbackBuilder: (value) {
          request = value;
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();

    // An episode from the series' details, watched nearly through.
    final card = find.byWidgetPredicate(
      (widget) => widget is MediaCard && widget.channel.url == series.url,
      skipOffstage: false,
    );
    await tester.ensureVisible(card.first);
    await tester.pumpAndSettle();
    await tester.tap(card.first);
    await tester.pumpAndSettle();
    await tester.tap(episodeRow(3));
    await tester.pumpAndSettle();
    request!.onProgress(const Duration(minutes: 57), hour);
    await tester.pump(const Duration(seconds: 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // Back in the catalogue, open on the series.
    expect(episodeRow(4), findsOneWidget);

    // Across to the rows, and the series opened again from its card.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.ensureVisible(card.first);
    await tester.pumpAndSettle();
    await tester.tap(card.first);
    await tester.pumpAndSettle();

    // One list of the series' episodes, the details' own: none beneath.
    expect(episodeRow(4, skipOffstage: false), findsOneWidget);

    // Back to the catalogue the card was opened beside, across to the rows,
    // and the remote can still move up and down them.
    await tester.tap(find.byKey(const Key('detail-back')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final visited = <String?>[focusedCard()];
    for (final key in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      visited.add(focusedCard());
    }
    // Up from the favourites to the heading, and down again through them to
    // In Progress.
    expect(visited.first, 'Channel 1');
    expect(visited.sublist(1, 3), [null, null]);
    expect(visited.sublist(3), ['Channel 1', 'A Series']);
  });
}
