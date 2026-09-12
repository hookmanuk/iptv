import 'dart:async';
import 'dart:isolate';
import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/catalogue_refresh.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/refresh_progress.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<int> _progressWorker((int, SendPort?) input) async {
  input.$2?.send(const RefreshUpdate('one', 'One', 'Done', complete: true));
  return input.$1;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const account = XtreamAccount(
    server: 'https://example.com',
    username: 'u',
    password: 'p',
  );
  final series = [
    for (var i = 0; i < 7; i++)
      Channel(
        name: 'Series $i',
        url: 'https://example.com/series/$i',
        seriesId: '$i',
        kind: MediaKind.series,
      ),
  ];
  const episode = Channel(
    name: 'Episode',
    url: 'https://example.com/episode/1',
  );

  test(
    'a slow series does not hold up the next request and concurrency is bounded',
    () async {
      final waiting = <String, Completer<List<Channel>>>{};
      final startedNext = Completer<void>();
      final updates = <RefreshUpdate>[];
      var active = 0;
      var maximum = 0;
      final result = refreshSeriesEpisodes(
        account,
        series,
        onProgress: updates.add,
        loader: (_, id) async {
          active++;
          if (active > maximum) maximum = active;
          final request = waiting[id] = Completer<List<Channel>>();
          if (id == '4') startedNext.complete();
          try {
            return await request.future;
          } finally {
            active--;
          }
        },
      );
      expect(waiting.keys, ['0', '1', '2', '3']);
      waiting['1']!.complete([episode]);
      await startedNext.future;
      expect(waiting['0']!.isCompleted, isFalse);
      // Finish requests as their slots become available, including one failure.
      for (var id = 0; id < 7; id++) {
        while (!waiting.containsKey('$id')) {
          await Future<void>.delayed(Duration.zero);
        }
        if (!waiting['$id']!.isCompleted) {
          if (id == 2) {
            waiting['$id']!.completeError(Exception('provider'));
          } else {
            waiting['$id']!.complete([episode]);
          }
        }
      }
      final fetched = await result;
      expect(maximum, 4);
      expect(fetched.failed, 1);
      expect(
        fetched.episodes.keys,
        series.where((item) => item.seriesId != '2').map((item) => item.url),
      );
      expect(updates.last.complete, isTrue);
      expect(updates.last.detail, '7 / 7 series checked (1 unavailable)');
    },
  );

  test(
    'bulk episode persistence preserves failures and watch progress',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final library = Library(preferences);
      await library.replace(series, 'Provider');
      await library.rememberSeriesEpisodes(series.first.url, [episode]);
      await library.markWatched(episode.url);
      await library.rememberManySeriesEpisodes({
        for (final item in series.skip(1)) item.url: [episode],
      });
      final restored = Library(preferences);
      for (final item in series) {
        expect(restored.seriesWatchCount(item.url), (1, 1));
      }
    },
  );

  test(
    'worker progress is delivered before the final result completes',
    () async {
      final updates = <RefreshUpdate>[];
      expect(await runRefreshWorker(_progressWorker, 42, updates.add), 42);
      expect(updates.single.complete, isTrue);
    },
  );

  test(
    'real catalogue worker streams safe endpoint progress back to the UI',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final action = request.uri.queryParameters['action'];
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(switch (action) {
            null => {
              'user_info': {'auth': 1, 'status': 'Active'},
            },
            'get_live_streams' => [
              {'stream_id': 1, 'name': 'News'},
            ],
            _ => [],
          }),
        );
        await request.response.close();
      });
      final updates = <RefreshUpdate>[];
      final result = await refreshCatalogue(
        XtreamAccount(
          server: 'http://127.0.0.1:${server.port}/',
          username: 'private-user',
          password: 'private-password',
        ),
        onProgress: updates.add,
      );
      expect(result.channels.single.name, 'News');
      expect(result.requestMilliseconds, hasLength(7));
      expect(updates.where((event) => event.complete), hasLength(7));
      expect(
        updates.any((event) => event.detail.startsWith('Decoding')),
        isTrue,
      );
      expect(
        updates.map((event) => '${event.label} ${event.detail}').join(),
        isNot(contains('private-')),
      );
    },
  );
}
