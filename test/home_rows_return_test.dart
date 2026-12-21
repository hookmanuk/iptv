// The home rows after something opened from them has been played, at a Fire
// TV's logical size. The card opened takes the node that brings the viewer
// back to it; the node it held before kept a context that was still mounted,
// and Up from the row below asked that stranded node for the focus and got
// nowhere. On the way back from the player, the focus has to land in the
// details the film was played from, not in the rows hidden beneath them.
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
  const hour = Duration(hours: 1);

  String? focusedCard() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<MediaCard>()
      ?.channel
      .name;

  testWidgets('after a film from In Progress, Up reaches every row again', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(
      [...channels, ...films],
      'example.com',
      account: account,
    );
    for (final channel in channels.take(4)) {
      await store.toggleFavorite(channel);
      await store.recordLiveView(channel);
    }
    await store.recordProgress(films[0].url, const Duration(minutes: 20), hour);
    await store.setBrowserOnStart(false);
    PlaybackRequest? request;
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      IptvApp(
        library: store,
        infoLoader: (_, channel) async =>
            MediaInfo(plot: 'All about ${channel.name}.'),
        playbackBuilder: (value) {
          request = value;
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();

    final card = find.byWidgetPredicate(
      (widget) => widget is MediaCard && widget.channel.url == films[0].url,
    );
    await tester.ensureVisible(card.first);
    await tester.pumpAndSettle();
    await tester.tap(card.first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    request!.onProgress(const Duration(minutes: 40), hour);
    await tester.pump(const Duration(seconds: 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // Back in the details it was played from, with something there focused.
    expect(find.byKey(const Key('detail-back')), findsOneWidget);
    final inDetails = FocusManager.instance.primaryFocus;
    expect(inDetails, isNotNull);
    expect(inDetails!.context, isNotNull);

    await tester.tap(find.byKey(const Key('detail-back')));
    await tester.pumpAndSettle();
    expect(focusedCard(), 'Film 1');

    final visited = <String?>[];
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      visited.add(focusedCard());
    }
    // Down to Recently Viewed, and back up through In Progress to the
    // favourites — not stuck on Recently Viewed.
    expect(visited, ['Channel 4', 'Film 1', 'Channel 1', null]);
  });
}
