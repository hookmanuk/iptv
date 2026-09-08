import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<Library> library() async {
    SharedPreferences.setMockInitialValues({});
    return Library(await SharedPreferences.getInstance());
  }

  testWidgets('empty library renders on a narrow phone and desktop', (
    tester,
  ) async {
    final store = await library();
    for (final size in [
      const Size(360, 640),
      const Size(640, 360),
      const Size(1280, 800),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(TunerApp(library: store));
      expect(find.text('Add playlist URL'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('populated library fits a short landscape window', (
    tester,
  ) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
    ], 'Playlist');
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TunerApp(library: store));
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('channel-https://example.com/news')),
      100,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    expect(
      find.byKey(const ValueKey('channel-https://example.com/news')),
      findsOneWidget,
    );
  });

  testWidgets('search and favourites filter channels', (tester) async {
    final store = await library();
    await store.replace(const [
      Channel(
        name: 'World News',
        url: 'https://example.com/news',
        group: 'News',
      ),
      Channel(
        name: 'Cinema',
        url: 'https://example.com/cinema',
        group: 'Films',
      ),
    ], 'Test playlist');
    await tester.pumpWidget(TunerApp(library: store));
    await tester.enterText(find.byType(TextField), 'Cinema');
    await tester.pump();
    expect(find.text('World News'), findsNothing);
    expect(
      find.byKey(const ValueKey('channel-https://example.com/cinema')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Add favourite'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('Favourites'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('channel-https://example.com/cinema')),
      findsOneWidget,
    );
    expect(find.text('World News'), findsNothing);
    final restored = Library(store.preferences);
    expect(restored.channels.length, 2);
    expect(restored.favorites, {'https://example.com/cinema'});
  });
}
