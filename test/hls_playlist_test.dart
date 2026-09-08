import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/hls_playlist.dart';

void main() {
  const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=960x540,FRAME-RATE=25.000,CODECS="avc1.4d401f,mp4a.40.2"
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,FRAME-RATE=50.000
high.m3u8
''';

  test('reads the highest rate a master playlist declares', () {
    // A player on a fast connection settles on the top variant.
    expect(hlsFrameRate(master), 50);
  });

  test('a playlist that declares no rate says nothing', () {
    expect(
      hlsFrameRate('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
high.m3u8
'''),
      isNull,
    );
    // A media playlist carries segments, not variants.
    expect(hlsFrameRate('#EXTM3U\n#EXTINF:6.0,\nsegment1.ts\n'), isNull);
    expect(hlsFrameRate(''), isNull);
  });

  test('an unbelievable rate is ignored', () {
    expect(
      hlsFrameRate('#EXT-X-STREAM-INF:FRAME-RATE=0.5\na.m3u8\n'),
      isNull,
    );
    expect(
      hlsFrameRate('#EXT-X-STREAM-INF:FRAME-RATE=1000\na.m3u8\n'),
      isNull,
    );
  });

  test('only playlists are fetched', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response(master, 200);
    });

    expect(
      await fetchHlsFrameRate(client, 'https://example.com/live/1.m3u8', {
        'User-Agent': 'Tuner',
      }),
      50,
    );
    expect(requests, 1);

    // A transport stream is video, not a playlist: asking for it would open a
    // second connection to the stream for nothing.
    expect(
      await fetchHlsFrameRate(client, 'https://example.com/live/1.ts', const {}),
      isNull,
    );
    expect(requests, 1);
    expect(isHlsUrl('https://example.com/live/1.m3u8?token=x'), isTrue);
    expect(isHlsUrl('https://example.com/live/1.ts'), isFalse);
  });

  test('a playlist that cannot be fetched is not an error', () async {
    expect(
      await fetchHlsFrameRate(
        MockClient((_) async => http.Response('nope', 404)),
        'https://example.com/live/1.m3u8',
        const {},
      ),
      isNull,
    );
    expect(
      await fetchHlsFrameRate(
        MockClient((_) async => throw const SocketExceptionStub()),
        'https://example.com/live/1.m3u8',
        const {},
      ),
      isNull,
    );
  });
}

class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}
