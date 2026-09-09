import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';

void main() {
  test('formats a release date, leaving anything else alone', () {
    // What a panel sends alongside a film, and the plain date form.
    expect(formatReleaseDate('2026-06-10T00:00:00Z'), '10 Jun 2026');
    expect(formatReleaseDate('2026-06-10'), '10 Jun 2026');
    expect(formatReleaseDate(' 2026-01-05 '), '05 Jan 2026');
    // Midnight UTC keeps its own day rather than slipping back a local one.
    expect(formatReleaseDate('2026-12-31T00:00:00Z'), '31 Dec 2026');
    // A year, a wording, or nothing at all is shown as it was written.
    expect(formatReleaseDate('2026'), '2026');
    expect(formatReleaseDate('June 10, 2026'), 'June 10, 2026');
    expect(formatReleaseDate(''), '');
  });

  test('parses quoted commas, groups, logos, relative streams and headers', () {
    final channels = parseM3u('''
#EXTM3U
#EXTINF:-1 tvg-name="Fallback" tvg-logo="https://example.com/logo.png" group-title="News, local",News, today
#EXTVLCOPT:http-user-agent=Tuner
#EXTVLCOPT:http-referrer=https://example.com/
live/index.m3u8
''', base: Uri.parse('https://example.com/list.m3u'));
    expect(channels.single.name, 'News, today');
    expect(channels.single.group, 'News, local');
    expect(channels.single.logo, 'https://example.com/logo.png');
    expect(channels.single.url, 'https://example.com/live/index.m3u8');
    expect(channels.single.headers['User-Agent'], 'Tuner');
    expect(channels.single.headers['Referer'], 'https://example.com/');
  });

  test('deduplicates URLs and clears metadata between channels', () {
    final channels = parseM3u(
      '\uFEFF#EXTM3U\r\n#EXTINF:-1 group-title="News",First\r\nhttps://example.com/1\r\nhttps://example.com/1\r\nhttps://example.com/2',
    );
    expect(channels.length, 2);
    expect(channels.last.group, 'General');
    expect(channels.last.name, 'Channel 2');
    expect(channels.last.logo, isNull);
  });

  test('rejects HLS manifests, invalid input and non-network sources', () {
    expect(
      () => parseM3u('#EXTM3U\n#EXT-X-TARGETDURATION:6\nsegment.ts'),
      throwsFormatException,
    );
    expect(
      () => parseM3u('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=10\nlow.m3u8'),
      throwsFormatException,
    );
    expect(() => parseM3u('file:///private/video.mp4'), throwsFormatException);
    expect(() => parseM3u('<html>Access denied</html>'), throwsFormatException);
    expect(
      () => parseM3u(
        '<html>Access denied</html>',
        base: Uri.parse('https://example.com/list'),
      ),
      throwsFormatException,
    );
    expect(
      parseM3u(
        '#EXTM3U\n#EXTINF:-1,News\nlive.m3u8',
        base: Uri.parse('https://example.com/list'),
      ).single.logo,
      isNull,
    );
    expect(networkUri('javascript:alert(1)'), isNull);
  });
}
