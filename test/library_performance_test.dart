import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'background restore preserves legacy data and filters invalid URLs',
    () async {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        'library.v1',
        jsonEncode({
          'channels': [
            const Channel(name: 'News', url: 'https://example.com/1').toJson(),
            const Channel(name: 'Invalid', url: 'file:///private').toJson(),
          ],
          'favorites': ['https://example.com/1'],
          'sourceName': 'Saved provider',
          'lastRefresh': 123456789,
        }),
      );
      final library = await Library.load(preferences);
      expect(library.loadError, isNull);
      expect(library.channels.single.name, 'News');
      expect(library.favoriteChannels.single.name, 'News');
      expect(library.sourceName, 'Saved provider');
      expect(library.lastRefresh!.millisecondsSinceEpoch, 123456789);
    },
  );

  test('background restore recovers from corrupt catalogues', () async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('library.v1', '{broken');
    final library = await Library.load(preferences);
    expect(library.channels, isEmpty);
    expect(library.loadError, isNotNull);
  });

  test(
    'catalogue indexes are reused and replaced even at the same size',
    () async {
      final library = Library(await SharedPreferences.getInstance());
      await library.replace([
        const Channel(name: 'Old', url: 'https://example.com/1', group: 'News'),
      ], 'First');
      final items = library.channelsOfKind(MediaKind.live);
      final groups = library.groupsOfKind(MediaKind.live);
      expect(identical(items, library.channelsOfKind(MediaKind.live)), isTrue);
      expect(identical(groups, library.groupsOfKind(MediaKind.live)), isTrue);
      expect(library.channelForUrl(items.single.url)!.name, 'Old');
      await library.replace([
        const Channel(
          name: 'New',
          url: 'https://example.com/1',
          group: 'Sport',
        ),
      ], 'Second');
      expect(library.channelsOfKind(MediaKind.live).single.name, 'New');
      expect(library.groupsOfKind(MediaKind.live), ['Sport']);
      expect(library.channelForUrl(items.single.url)!.name, 'New');
    },
  );

  test(
    'watch progress and new episodes invalidate hidden-series cache',
    () async {
      final library = Library(await SharedPreferences.getInstance());
      const series = Channel(
        name: 'Series',
        url: 'https://example.com/series',
        kind: MediaKind.series,
      );
      const first = Channel(name: 'One', url: 'https://example.com/episode/1');
      const second = Channel(name: 'Two', url: 'https://example.com/episode/2');
      await library.replace([series], 'Provider');
      await library.setHideWatchedSeries(true);
      await library.rememberSeriesEpisodes(series.url, [first]);
      expect(library.channelsOfKind(MediaKind.series), [series]);
      final revision = library.revision;
      await library.recordProgress(
        first.url,
        const Duration(seconds: 95),
        const Duration(seconds: 100),
      );
      expect(library.revision, greaterThan(revision));
      expect(library.channelsOfKind(MediaKind.series), isEmpty);
      await library.rememberSeriesEpisodes(series.url, [first, second]);
      expect(library.channelsOfKind(MediaKind.series), [series]);
    },
  );

  test(
    'large asynchronous saves retain call order and snapshot ownership',
    () async {
      final preferences = await SharedPreferences.getInstance();
      final library = Library(preferences);
      final channels = [
        for (var i = 0; i < 1000; i++)
          Channel(name: 'Channel $i', url: 'https://example.com/$i'),
      ];
      final first = library.replace(channels, 'First');
      channels.clear();
      expect(library.channels, hasLength(1000));
      final second = library.replace([
        const Channel(name: 'Latest', url: 'https://example.com/latest'),
      ], 'Second');
      await Future.wait([first, second]);
      final restored = await Library.load(preferences);
      expect(restored.channels.single.name, 'Latest');
      expect(restored.sourceName, 'Second');
    },
  );

  test('favourites changed during a background save survive restart', () async {
    final preferences = await SharedPreferences.getInstance();
    final library = Library(preferences);
    final channels = [
      for (var i = 0; i < 1000; i++)
        Channel(name: 'Channel $i', url: 'https://example.com/$i'),
    ];
    final saving = library.replace(channels, 'Provider');
    await library.toggleFavorite(channels.first);
    await saving;
    final restored = await Library.load(preferences);
    expect(restored.favorites, [channels.first.url]);
  });
}
