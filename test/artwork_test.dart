import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/artwork.dart';

void main() {
  group('sizedArtworkUrl', () {
    const poster =
        'https://image.tmdb.org/t/p/original/AnJ8IQJI23hNpYXVNaythu061Ru.jpg';

    test('chooses the smallest TMDB rendition that fills the card', () {
      expect(
        sizedArtworkUrl(poster, 288),
        'https://image.tmdb.org/t/p/w342/AnJ8IQJI23hNpYXVNaythu061Ru.jpg',
      );
      expect(
        sizedArtworkUrl(poster, 576),
        'https://image.tmdb.org/t/p/w780/AnJ8IQJI23hNpYXVNaythu061Ru.jpg',
      );
    });

    test('caps high-density cards at w780 instead of original', () {
      expect(
        sizedArtworkUrl(poster, 1200),
        'https://image.tmdb.org/t/p/w780/AnJ8IQJI23hNpYXVNaythu061Ru.jpg',
      );
    });

    test('can replace an existing TMDB rendition', () {
      expect(
        sizedArtworkUrl(
          'https://image.tmdb.org/t/p/w500/poster.jpg?language=en',
          100,
        ),
        'https://image.tmdb.org/t/p/w154/poster.jpg?language=en',
      );
    });

    test('leaves non-TMDB artwork untouched', () {
      const provider = 'https://provider.example/images/channel.png';
      expect(sizedArtworkUrl(provider, 288), provider);
    });
  });

  testWidgets('Artwork fetches and decodes the card-sized rendition', (
    tester,
  ) async {
    const poster =
        'https://image.tmdb.org/t/p/original/AnJ8IQJI23hNpYXVNaythu061Ru.jpg';
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(devicePixelRatio: 2),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 288,
              height: 432,
              child: Artwork(
                poster,
                fit: BoxFit.cover,
                errorBuilder: _emptyArtwork,
              ),
            ),
          ),
        ),
      ),
    );

    final image = tester.widget<Image>(find.byType(Image));
    final resized = image.image as ResizeImage;
    expect(resized.width, 576);
    expect(resized.height, 864);
    expect(resized.policy, ResizeImagePolicy.fit);
    expect(
      (resized.imageProvider as CachedArtwork).url,
      'https://image.tmdb.org/t/p/w780/AnJ8IQJI23hNpYXVNaythu061Ru.jpg',
    );
  });
}

Widget _emptyArtwork(BuildContext context, Object error, StackTrace? stack) =>
    const SizedBox.shrink();
