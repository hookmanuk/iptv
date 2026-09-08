import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/channel_tile.dart';

void main() {
  const first = Channel(name: 'News', url: 'https://example.com/news');
  const second = Channel(name: 'Sport', url: 'https://example.com/sport');

  Widget app({required VoidCallback onPlay, required VoidCallback onFavorite}) {
    return MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Column(
            children: [
              ChannelTile(
                channel: first,
                selected: false,
                favorite: false,
                autofocus: true,
                onPlay: () {},
                onToggleFavorite: () {},
              ),
              ChannelTile(
                channel: second,
                selected: false,
                favorite: false,
                onPlay: onPlay,
                onToggleFavorite: onFavorite,
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('D-pad moves one row at a time and select opens the channel', (
    tester,
  ) async {
    var playCount = 0;
    await tester.pumpWidget(app(onPlay: () => playCount++, onFavorite: () {}));
    await tester.pump();
    final firstTile = find.byKey(
      const ValueKey('channel-https://example.com/news'),
    );
    final secondTile = find.byKey(
      const ValueKey('channel-https://example.com/sport'),
    );
    expect(Focus.of(tester.element(firstTile)).hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(secondTile)).hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(playCount, 1);
  });

  testWidgets('touch can play and toggle favourite', (tester) async {
    var playCount = 0;
    var favoriteCount = 0;
    await tester.pumpWidget(
      app(onPlay: () => playCount++, onFavorite: () => favoriteCount++),
    );
    await tester.tap(find.text('Sport'));
    await tester.pump();
    expect(playCount, 1);

    final secondFavorite = find.descendant(
      of: find.text('Sport'),
      matching: find.byTooltip('Add favourite'),
    );
    // The tooltip is not a descendant of the text; select the second star.
    expect(secondFavorite, findsNothing);
    await tester.tap(find.byTooltip('Add favourite').last);
    expect(favoriteCount, 1);
  });
}
