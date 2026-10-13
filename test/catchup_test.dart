import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const account = XtreamAccount(
    server: 'https://example.com/',
    username: 'user',
    password: 'pass',
  );
  http.Response json(Object value) => http.Response(jsonEncode(value), 200);
  String b64(String text) => base64.encode(utf8.encode(text));

  test('live channels with an archive carry its id and depth', () async {
    final client = MockClient((request) async {
      return switch (request.url.queryParameters['action']) {
        null => json({
          'user_info': {'auth': 1, 'status': 'Active'},
        }),
        'get_live_categories' => json([
          {'category_id': '3', 'category_name': 'News'},
        ]),
        'get_live_streams' => json([
          {
            'stream_id': 42,
            'name': 'World News',
            'category_id': '3',
            'tv_archive': 1,
            'tv_archive_duration': '7',
          },
          {'stream_id': 43, 'name': 'No Archive', 'tv_archive': 0},
          // Flagged, but with no depth: nothing to replay.
          {'stream_id': 44, 'name': 'Zero', 'tv_archive': '1'},
        ]),
        _ => json([]),
      };
    });
    final result = await XtreamApi(client).importCatalogue(
      server: 'https://example.com',
      username: 'user',
      password: 'pass',
    );
    final byName = {for (final c in result.channels) c.name: c};
    expect(byName['World News']!.catchupDays, 7);
    expect(byName['World News']!.liveStreamId, '42');
    // A live channel never names a film to the film lookups.
    expect(byName['World News']!.streamId, isNull);
    expect(byName['No Archive']!.catchupDays, isNull);
    expect(byName['Zero']!.catchupDays, isNull);
  });

  test('an archive lists finished, archived programmes newest first', () async {
    final now = DateTime.utc(2026, 10, 9, 12);
    int stamp(DateTime value) => value.millisecondsSinceEpoch ~/ 1000;
    Uri? asked;
    final client = MockClient((request) async {
      asked = request.url;
      return json({
        'epg_listings': [
          {
            'title': b64('Morning News'),
            'description': b64('The headlines.'),
            'start': '2026-10-09 08:00:00',
            'start_timestamp': '${stamp(DateTime.utc(2026, 10, 9, 7))}',
            'stop_timestamp': '${stamp(DateTime.utc(2026, 10, 9, 8, 30))}',
            'has_archive': 1,
          },
          {
            'title': b64('Late Film'),
            'start': '2026-10-08 23:00:00',
            'start_timestamp': '${stamp(DateTime.utc(2026, 10, 8, 22))}',
            'stop_timestamp': '${stamp(DateTime.utc(2026, 10, 8, 23, 45))}',
            'has_archive': '1',
          },
          // Still on air.
          {
            'title': b64('Lunchtime'),
            'start': '2026-10-09 12:30:00',
            'start_timestamp': '${stamp(DateTime.utc(2026, 10, 9, 11, 30))}',
            'stop_timestamp': '${stamp(DateTime.utc(2026, 10, 9, 12, 30))}',
            'has_archive': 1,
          },
          // Not kept by the provider.
          {
            'title': b64('Gone'),
            'start_timestamp': '${stamp(DateTime.utc(2026, 10, 1, 7))}',
            'stop_timestamp': '${stamp(DateTime.utc(2026, 10, 1, 8))}',
            'has_archive': 0,
          },
        ],
      });
    });
    const channel = Channel(
      name: 'World News',
      url: 'https://example.com/live/user/pass/42.ts',
      metadata: {'liveStreamId': '42', 'catchupDays': '7'},
    );
    final programmes = await XtreamApi(
      client,
    ).catchupProgrammes(account, channel, now: now);

    expect(asked!.queryParameters['action'], 'get_simple_data_table');
    expect(asked!.queryParameters['stream_id'], '42');
    expect(programmes.map((p) => p.name), ['Morning News', 'Late Film']);
    final first = programmes.first;
    expect(first.kind, MediaKind.catchup);
    expect(first.metadata['plot'], 'The headlines.');
    expect(first.metadata['channel'], 'World News');
    // The provider's own wording of the start, in its own zone, and the
    // running time in whole minutes.
    expect(
      first.url,
      'https://example.com/timeshift/user/pass/90/2026-10-09:08-00/42.ts',
    );
    expect(programmes[1].url, contains('/105/2026-10-08:23-00/42.ts'));
  });

  test('a channel without an archive id is refused', () {
    expect(
      XtreamApi(MockClient((_) async => json({}))).catchupProgrammes(
        account,
        const Channel(name: 'Plain', url: 'https://example.com/live/1.ts'),
      ),
      throwsA(isA<XtreamException>()),
    );
  });

  test('timeshift start times are reshaped, and nothing else is', () {
    expect(timeshiftStart('2026-10-07 20:05:00'), '2026-10-07:20-05');
    expect(timeshiftStart('2026-10-07T20:05:00Z'), '2026-10-07:20-05');
    expect(timeshiftStart('../etc'), isNull);
    expect(timeshiftStart(null), isNull);
  });

  group('Catch Up catalogue', () {
    const archived = Channel(
      name: 'World News',
      url: 'https://example.com/live/user/pass/42.ts',
      group: 'News',
      metadata: {'liveStreamId': '42', 'catchupDays': '7'},
    );
    const plain = Channel(
      name: 'Shopping',
      url: 'https://example.com/live/user/pass/43.ts',
      group: 'Retail',
    );
    final programme = Channel(
      name: 'Morning News',
      url: 'https://example.com/timeshift/user/pass/90/2026-10-09:08-00/42.ts',
      group: 'Fri 9 Oct',
      kind: MediaKind.catchup,
      metadata: {
        'start': DateTime.utc(2026, 10, 9, 7).toIso8601String(),
        'end': DateTime.utc(2026, 10, 9, 8, 30).toIso8601String(),
      },
    );

    Future<Library> library() async {
      SharedPreferences.setMockInitialValues({});
      final store = Library(await SharedPreferences.getInstance());
      await store.replace([archived, plain], 'example.com', account: account);
      await store.setBrowserOnStart(false);
      return store;
    }

    testWidgets('lists archived channels by category and opens one', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = await library();
      final asked = <String>[];
      await tester.pumpWidget(
        IptvApp(
          library: store,
          catchupLoader: (_, channel) async {
            asked.add(channel.name);
            return [programme];
          },
        ),
      );
      await tester.tap(find.byKey(const Key('browser-toggle')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Catch Up'));
      await tester.pumpAndSettle();
      // Only the channel the provider archives is listed, under its own
      // category, saying how far back it reaches.
      expect(find.text('World News'), findsOneWidget);
      expect(find.text('Shopping'), findsNothing);
      expect(find.text('7 days of catch-up'), findsOneWidget);
      expect(store.groupsOfKind(MediaKind.catchup), ['News']);

      await tester.tap(find.text('World News'));
      await tester.pumpAndSettle();
      expect(asked, ['World News']);
      expect(find.text('Morning News'), findsOneWidget);
      expect(find.text('1 programme'), findsOneWidget);

      // Back returns to the channel list rather than leaving the catalogue.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Morning News'), findsNothing);
      expect(find.text('World News'), findsOneWidget);
      expect(find.byKey(const Key('kind-switch')), findsOneWidget);

      await tester.tap(find.text('World News'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Morning News'));
      await tester.pump();
      // media_kit has no native player under test; that the programme list
      // gave way to the player is the point here.
      tester.takeException();
      expect(find.byTooltip('Close player'), findsOneWidget);
    });

    testWidgets('a failed archive load can be retried', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = await library();
      var fail = true;
      await tester.pumpWidget(
        IptvApp(
          library: store,
          catchupLoader: (_, _) async {
            if (fail) throw const XtreamException('Provider said no.');
            return [programme];
          },
        ),
      );
      await tester.tap(find.byKey(const Key('browser-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Catch Up'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('World News'));
      await tester.pumpAndSettle();
      expect(find.text('Provider said no.'), findsOneWidget);

      fail = false;
      await tester.tap(find.byKey(const Key('retry-catchup')));
      await tester.pumpAndSettle();
      expect(find.text('Morning News'), findsOneWidget);
    });
  });
}
