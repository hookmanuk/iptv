import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Run explicitly with --dart-define=IPTV_BENCHMARK=true. Timings are reported,
// not asserted: host CPU speed is not a correctness requirement.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'compare repeated catalogue lookups on 50000 channels',
    () async {
      SharedPreferences.setMockInitialValues({});
      final library = Library(await SharedPreferences.getInstance());
      library.channels = [
        for (var i = 0; i < 50000; i++)
          Channel(
            name: 'Title $i',
            url: 'https://example.com/$i',
            kind: MediaKind.values[i % 3],
            group: 'Category ${i % 100}',
          ),
      ];

      int uncached() {
        final movies = library.channels
            .where((channel) => channel.kind == MediaKind.movie)
            .toList();
        final groups = movies.map((channel) => channel.group).toSet().toList()
          ..sort();
        final byUrl = {
          for (final channel in library.channels) channel.url: channel,
        };
        return movies.length +
            groups.length +
            (byUrl['https://example.com/1'] == null ? 0 : 1);
      }

      int cached() =>
          library.channelsOfKind(MediaKind.movie).length +
          library.groupsOfKind(MediaKind.movie).length +
          (library.channelForUrl('https://example.com/1') == null ? 0 : 1);

      expect(cached(), uncached());
      for (var i = 0; i < 10; i++) {
        uncached();
        cached();
      }
      final before = Stopwatch()..start();
      var oldTotal = 0;
      for (var i = 0; i < 200; i++) {
        oldTotal += uncached();
      }
      before.stop();
      final after = Stopwatch()..start();
      var newTotal = 0;
      for (var i = 0; i < 200; i++) {
        newTotal += cached();
      }
      after.stop();
      expect(newTotal, oldTotal);
      // ignore: avoid_print
      print(
        '50000 channels, 200 repeated lookups: '
        'uncached=${before.elapsedMicroseconds}us, cached=${after.elapsedMicroseconds}us',
      );
    },
    skip: !const bool.fromEnvironment('IPTV_BENCHMARK'),
  );
}
