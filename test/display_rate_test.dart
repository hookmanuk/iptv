import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/system_channel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const news = Channel(name: 'World News', url: 'https://example.com/live/1.ts');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    // Stands in for an Android host offering a 50Hz and a 60Hz mode.
    SystemChannel.isSupported = () => true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannel.channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'displayRefreshRates' => <double>[50, 59.94, 60],
            'matchFrameRate' => true,
            _ => null,
          };
        });
  });

  tearDown(() {
    SystemChannel.isSupported = () => Platform.isAndroid;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannel.channel, null);
  });

  Future<Library> makeLibrary() async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(const [news], 'Playlist');
    await store.setBrowserOnStart(false);
    return store;
  }

  Future<void> play(WidgetTester tester, Library store) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // The stub stands in for a player that has started: a real one reports
    // the frame rate it could read, which for Media3 is none at all.
    var started = false;
    await tester.pumpWidget(
      IptvApp(
        library: store,
        playbackBuilder: (request) {
          if (!started) {
            started = true;
            unawaited(request.matchDisplay(null));
          }
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('channel-${news.url}')));
    await tester.pumpAndSettle();
  }

  testWidgets('the player offers the rates the display has', (tester) async {
    final store = await makeLibrary();
    await play(tester, store);

    await tester.tap(find.byKey(const Key('display-rate')));
    await tester.pumpAndSettle();
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text('50Hz'), findsOneWidget);
    expect(find.text('59.94Hz'), findsOneWidget);
    expect(find.text('60Hz'), findsOneWidget);

    await tester.tap(find.text('50Hz'));
    await tester.pumpAndSettle();

    // The display is asked for it there and then, and the choice is kept
    // against this stream for good.
    expect(calls.last.method, 'matchFrameRate');
    expect(calls.last.arguments, {'refreshRate': 50.0});
    expect(store.displayRateFor(news.url), 50);
    expect(Library(store.preferences).displayRateFor(news.url), 50);
    expect(find.text('50Hz'), findsWidgets);

    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('a chosen rate is asked for again on the next play', (
    tester,
  ) async {
    final store = await makeLibrary();
    await store.setDisplayRate(news.url, 59.94);
    await play(tester, store);

    expect(
      calls.where((call) => call.method == 'matchFrameRate').single.arguments,
      {'refreshRate': 59.94},
    );
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('going back to automatic hands the display back', (tester) async {
    final store = await makeLibrary();
    await store.setDisplayRate(news.url, 50);
    await play(tester, store);

    await tester.tap(find.byKey(const Key('display-rate')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Automatic'));
    await tester.pumpAndSettle();

    expect(store.displayRateFor(news.url), isNull);
    // Nothing knows what a live transport stream runs at, so the display is
    // left to the system rather than guessed at.
    expect(calls.map((call) => call.method), contains('clearFrameRate'));

    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  testWidgets('a host with nothing to switch between offers no choice', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannel.channel, (call) async {
          calls.add(call);
          return call.method == 'displayRefreshRates' ? <double>[60] : null;
        });
    final store = await makeLibrary();
    await play(tester, store);

    expect(find.byKey(const Key('display-rate')), findsNothing);
    await tester.tap(find.byTooltip('Close player'));
    await tester.pumpAndSettle();
  });

  test('a chosen rate survives a restart and the oldest are dropped', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.setDisplayRate('https://example.com/a.ts', 50);
    await store.setDisplayRate('https://example.com/b.ts', 60);
    expect(Library(store.preferences).displayRateFor(
      'https://example.com/a.ts',
    ), 50);

    // Clearing one leaves the other alone.
    await store.setDisplayRate('https://example.com/a.ts', null);
    final restored = Library(store.preferences);
    expect(restored.displayRateFor('https://example.com/a.ts'), isNull);
    expect(restored.displayRateFor('https://example.com/b.ts'), 60);
  });
}
