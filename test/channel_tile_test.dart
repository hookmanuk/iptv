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

  testWidgets('a row shows its score to one decimal place', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Column(
            children: [
              for (final rating in const ['8', '8.75', '0'])
                ChannelTile(
                  channel: Channel(
                    name: 'Rated $rating',
                    url: 'https://example.com/$rating',
                    kind: MediaKind.movie,
                    metadata: {'rating': rating},
                  ),
                  selected: false,
                  favorite: false,
                  onPlay: () {},
                  onToggleFavorite: () {},
                ),
            ],
          ),
        ),
      ),
    );

    // A whole score keeps its decimal place, so a column of them lines up.
    expect(find.text('8.0'), findsOneWidget);
    expect(find.text('8.8'), findsOneWidget);
    // A provider that scores nothing shows nothing rather than a zero.
    expect(find.text('0.0'), findsNothing);
  });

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

  testWidgets('a handled Down press stays on the final row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChannelTile(
          channel: second,
          selected: false,
          autofocus: true,
          onArrowDown: () {},
          onPlay: () {},
        ),
      ),
    );
    await tester.pump();
    final tile = find.byKey(
      const ValueKey('channel-https://example.com/sport'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    expect(Focus.of(tester.element(tile)).hasPrimaryFocus, isTrue);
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
