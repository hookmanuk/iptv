import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/card_font_size.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/media_card.dart';

void main() {
  for (final size in CardFontSize.values) {
    testWidgets('${size.label} card text fits short and tall windows', (
      tester,
    ) async {
      for (final viewport in [360.0, 720.0, 1080.0]) {
        for (final live in [true, false]) {
          final card = MediaCard.sizeFor(viewport, fontScale: size.scale);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: card.width,
                    height: live
                        ? MediaCard.squareHeightFor(size.scale) * card.scale
                        : card.height,
                    child: MediaCard(
                      channel: Channel(
                        name: 'A long title that needs two lines',
                        url: 'test',
                        kind: live ? MediaKind.live : MediaKind.movie,
                        metadata: const {'rating': '9.5'},
                      ),
                      scale: card.scale,
                      fontScale: size.scale,
                      icons: !live,
                      watchLabel: '100/100 watched',
                      watched: true,
                      onToggleFavorite: () {},
                      onPlay: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          final title = tester.widget<Text>(
            find.text('A long title that needs two lines'),
          );
          expect(
            title.style!.fontSize,
            closeTo(MediaCard.titleSize * card.scale * size.scale, 0.001),
          );
        }
      }
    });
  }
}
