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

  testWidgets('favourites are the home view and the browser starts hidden', (
    tester,
  ) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news', group: 'News'),
      Channel(name: 'Cinema', url: 'https://example.com/cinema'),
    ], 'Playlist');
    await store.toggleFavorite(
      const Channel(name: 'News', url: 'https://example.com/news'),
    );
    await tester.pumpWidget(TunerApp(library: store));
    await tester.pump();

    expect(find.text('FAVOURITES'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('favorite-https://example.com/news')),
      findsOneWidget,
    );
    // The unfavourited channel is only in the hidden browser.
    expect(find.text('Cinema'), findsNothing);
    expect(find.text('ALL CHANNELS'), findsNothing);

    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('ALL CHANNELS'), findsOneWidget);
    expect(find.text('Cinema'), findsOneWidget);

    await tester.tap(find.byKey(const Key('browser-hide')));
    await tester.pumpAndSettle();
    expect(find.text('ALL CHANNELS'), findsNothing);
  });

  testWidgets('the first favourite holds focus on arrival', (tester) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
      Channel(name: 'Sport', url: 'https://example.com/sport'),
    ], 'Playlist');
    for (final url in ['https://example.com/news', 'https://example.com/sport']) {
      await store.toggleFavorite(Channel(name: url, url: url));
    }
    await tester.pumpWidget(TunerApp(library: store));
    await tester.pumpAndSettle();

    final first = find.byKey(
      const ValueKey('favorite-https://example.com/news'),
    );
    expect(Focus.of(tester.element(first)).hasPrimaryFocus, isTrue);
  });

  testWidgets('an empty favourites list points at the full channel list', (
    tester,
  ) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
    ], 'Playlist');
    await tester.pumpWidget(TunerApp(library: store));
    await tester.pumpAndSettle();

    expect(find.text('Pin the channels you watch most'), findsOneWidget);
    await tester.tap(find.byKey(const Key('browse-all-empty')));
    await tester.pumpAndSettle();
    expect(find.text('ALL CHANNELS'), findsOneWidget);

    // Starring a channel promotes it to the home view.
    await tester.tap(find.byTooltip('Add favourite'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-hide')));
    await tester.pumpAndSettle();
    final tile = find.byKey(
      const ValueKey('favorite-https://example.com/news'),
    );
    expect(tile, findsOneWidget);
    // A remote must land on the new tile, not on nothing.
    expect(Focus.of(tester.element(tile)).hasPrimaryFocus, isTrue);
  });

  testWidgets('showing and hiding the browser hands focus across', (
    tester,
  ) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
      Channel(name: 'Sport', url: 'https://example.com/sport'),
    ], 'Playlist');
    await store.toggleFavorite(
      const Channel(name: 'Sport', url: 'https://example.com/sport'),
    );
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TunerApp(library: store));
    await tester.pumpAndSettle();

    final favorite = find.byKey(
      const ValueKey('favorite-https://example.com/sport'),
    );
    final row = find.byKey(const ValueKey('channel-https://example.com/news'));
    expect(Focus.of(tester.element(favorite)).hasPrimaryFocus, isTrue);

    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(row)).hasPrimaryFocus, isTrue);

    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(favorite)).hasPrimaryFocus, isTrue);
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

    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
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

  testWidgets('search and favourites filter channels in the browser', (
    tester,
  ) async {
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
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();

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
    expect(restored.favorites, ['https://example.com/cinema']);
  });
}
