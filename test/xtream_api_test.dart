import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/xtream_api.dart';

void main() {
  http.Response json(Object value) => http.Response(jsonEncode(value), 200);
  final account = {
    'user_info': {
      'auth': 1,
      'status': 'Active',
      'allowed_output_formats': ['ts', 'm3u8'],
    },
  };
  final categories = [
    {'category_id': '3', 'category_name': 'News'},
  ];
  final streams = [
    {
      'stream_id': 42,
      'name': 'World News',
      'category_id': 3,
      'stream_icon': '/logo.png',
    },
    {'stream_id': '42', 'name': 'Duplicate'},
    {'stream_id': '43', 'name': '', 'category_id': 'missing'},
    {'stream_id': '../bad', 'name': 'Invalid'},
    null,
  ];
  Future<XtreamImport> load(XtreamApi api) => api.importLive(
    server:
        'https://example.com:8080/panel/player_api.php?old=discard#fragment',
    username: ' user+name ',
    password: 'p/a?ss &word',
  );

  test('normalizes roots, ports, subpaths and API URLs', () {
    expect(
      xtreamServerUri(' http://example.com:8080/ ').toString(),
      'http://example.com:8080/',
    );
    expect(
      xtreamServerUri(
        'https://example.com/panel/get.php?password=old',
      ).toString(),
      'https://example.com/panel/',
    );
    expect(
      () => xtreamServerUri('example.com'),
      throwsA(isA<XtreamException>()),
    );
    expect(
      () => xtreamServerUri('file:///tmp'),
      throwsA(isA<XtreamException>()),
    );
    expect(
      () => xtreamServerUri('https://user:pass@example.com'),
      throwsA(isA<XtreamException>()),
    );
  });

  test(
    'authenticates then imports categories, deduplicates and encodes credentials',
    () async {
      final actions = <String?>[];
      final client = MockClient((request) async {
        expect(request.url.path, '/panel/player_api.php');
        expect(request.url.queryParameters['username'], 'user+name');
        expect(request.url.queryParameters['password'], 'p/a?ss &word');
        expect(request.url.queryParameters.containsKey('old'), isFalse);
        final action = request.url.queryParameters['action'];
        actions.add(action);
        return json(
          action == null
              ? account
              : action == 'get_live_categories'
              ? categories
              : streams,
        );
      });
      final result = await load(XtreamApi(client));
      expect(actions.first, isNull);
      expect(
        actions.skip(1),
        unorderedEquals(['get_live_categories', 'get_live_streams']),
      );
      expect(result.sourceName, 'example.com:8080');
      expect(result.channels.length, 2);
      expect(result.channels.first.name, 'World News');
      expect(result.channels.first.group, 'News');
      expect(result.channels.first.logo, 'https://example.com:8080/logo.png');
      expect(Uri.parse(result.channels.first.url).pathSegments, [
        'panel',
        'live',
        'user+name',
        'p/a?ss &word',
        '42.ts',
      ]);
      expect(result.channels.last.name, 'Channel 43');
      expect(result.channels.last.group, 'General');
      expect(result.channels.last.logo, isNull);
    },
  );

  test('accepts string auth and HLS-only accounts', () async {
    final api = XtreamApi(
      MockClient((request) async {
        final action = request.url.queryParameters['action'];
        return json(
          action == null
              ? {
                  'user_info': {
                    'auth': '1',
                    'status': 'active',
                    'allowed_output_formats': ['m3u8'],
                  },
                }
              : action == 'get_live_categories'
              ? {}
              : streams,
        );
      }),
    );
    expect((await load(api)).channels.first.url, endsWith('/42.m3u8'));
  });

  for (final userInfo in [
    {'auth': 0},
    {'auth': '0'},
    {'auth': 1, 'status': 'Expired'},
    {'auth': 1, 'status': 'Disabled'},
    {'auth': 1, 'status': 'Banned'},
  ]) {
    test(
      'rejects unavailable account $userInfo before requesting channels',
      () async {
        var calls = 0;
        final api = XtreamApi(
          MockClient((_) async {
            calls++;
            return json({'user_info': userInfo});
          }),
        );
        await expectLater(load(api), throwsA(isA<XtreamException>()));
        expect(calls, 1);
      },
    );
  }

  test(
    'empty and malformed stream responses fail without a partial import',
    () async {
      for (final response in [
        [],
        {},
        {'unexpected': 'object'},
      ]) {
        final api = XtreamApi(
          MockClient((request) async {
            final action = request.url.queryParameters['action'];
            return json(
              action == null
                  ? account
                  : action == 'get_live_categories'
                  ? categories
                  : response,
            );
          }),
        );
        await expectLater(load(api), throwsA(isA<XtreamException>()));
      }
    },
  );

  test(
    'HTTP errors and invalid JSON never expose server response secrets',
    () async {
      for (final response in [
        http.Response('secret password', 403),
        http.Response('secret password', 502),
        http.Response('<html>secret password</html>', 200),
      ]) {
        final api = XtreamApi(MockClient((_) async => response));
        await expectLater(
          load(api),
          throwsA(
            isA<XtreamException>().having(
              (e) => e.message,
              'message',
              isNot(contains('secret password')),
            ),
          ),
        );
      }
    },
  );

  test('transport errors are sanitized', () async {
    final api = XtreamApi(
      MockClient((_) async => throw http.ClientException('password=secret')),
    );
    await expectLater(
      load(api),
      throwsA(
        isA<XtreamException>().having(
          (e) => e.message,
          'message',
          isNot(contains('secret')),
        ),
      ),
    );
  });

  test('requests time out and oversized responses are rejected', () async {
    final stalled = Completer<http.Response>();
    final slow = XtreamApi(
      MockClient((_) => stalled.future),
      timeout: const Duration(milliseconds: 5),
    );
    await expectLater(
      load(slow),
      throwsA(
        isA<XtreamException>().having(
          (e) => e.message,
          'message',
          contains('too long'),
        ),
      ),
    );
    stalled.complete(json(account));
    final large = XtreamApi(
      MockClient((_) async => json(account)),
      maxResponseBytes: 5,
    );
    await expectLater(
      load(large),
      throwsA(
        isA<XtreamException>().having(
          (e) => e.message,
          'message',
          contains('too large'),
        ),
      ),
    );
  });
}
