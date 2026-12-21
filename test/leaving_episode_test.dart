// Leaving an episode after watching most of it, on a television-sized
// screen with recommendations configured, lands on the episode to watch next.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/tmdb_api.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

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
  const film = Channel(
    name: 'A Film',
    url: 'https://example.com/movie/1.mkv',
    kind: MediaKind.movie,
  );
  List<Channel> episodes() => [
    for (var i = 1; i <= 6; i++)
      Channel(
        name: 'Episode $i',
        url: 'https://example.com/series/1$i.mkv',
        group: 'Season 1',
        kind: MediaKind.movie,
      ),
  ];
  Finder episodeRow(int number) =>
      find.byKey(ValueKey('channel-https://example.com/series/1$number.mkv'));
  final seriesRow = find.byKey(
    const ValueKey('channel-https://example.com/series/12'),
  );
  const hour = Duration(hours: 1);

  for (final target in [3, 5]) {
    testWidgets('marking episode $target watched leaves the focus on it', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final store = Library(await SharedPreferences.getInstance());
      await store.replace(
        const [series, film],
        'example.com',
        account: account,
      );
      await store.setBrowserOnStart(false);
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          seriesLoader: (_, _) async => episodes(),
          playbackBuilder: (_) => const SizedBox.shrink(),
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const Key('browser-toggle')));
      await settle(tester);
      await tester.tap(find.text('TV'));
      await settle(tester);
      await tester.tap(seriesRow);
      await settle(tester);
      // Episodes 1 and 2 watched: 3 is the one to watch next.
      await store.markManyWatched([episodes()[0].url, episodes()[1].url]);
      await settle(tester);

      Focus.of(tester.element(episodeRow(target))).requestFocus();
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await settle(tester);
      await tester.tap(find.text('Mark as watched'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));

      final row = [
        for (var n = 1; n <= 6; n++)
          if (Focus.of(tester.element(episodeRow(n))).hasPrimaryFocus) n,
      ];
      expect(store.isWatched(episodes()[target - 1].url), isTrue);
      expect(row, [target]);
    });
  }

  for (final watched in [0.8, 0.95]) {
    testWidgets('leaving at ${(watched * 100).round()}% lands right', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final store = Library(await SharedPreferences.getInstance());
      await store.replace(
        const [series, film],
        'example.com',
        account: account,
      );
      await store.setBrowserOnStart(false);
      await store.markWatched(film.url);
      PlaybackRequest? request;
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          seriesLoader: (_, _) async => episodes(),
          recommendationLoader: (kind, sources) async {
            return const <TmdbTrendingItem>[];
          },
          playbackBuilder: (value) {
            request = value;
            return const SizedBox.shrink();
          },
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const Key('browser-toggle')));
      await settle(tester);
      await tester.tap(find.text('TV'));
      await settle(tester);
      await tester.tap(seriesRow);
      await settle(tester);
      await tester.tap(episodeRow(3));
      await settle(tester);

      // Watched for a while, reporting every few seconds as the player does.
      final end = (hour.inSeconds * watched).round();
      for (var at = 5; at <= end; at += 300) {
        request!.onProgress(Duration(seconds: at), hour);
        await tester.pump(const Duration(seconds: 5));
      }
      request!.onProgress(Duration(seconds: end), hour);
      await tester.pump(const Duration(seconds: 5));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);

      final row = [
        for (var n = 1; n <= 6; n++)
          if (episodeRow(n).evaluate().isNotEmpty &&
              Focus.of(tester.element(episodeRow(n))).hasPrimaryFocus)
            n,
      ];
      expect(row, [watched >= 0.9 ? 4 : 3]);
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
