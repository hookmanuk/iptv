import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const names = ['News', 'Sport', 'Films', 'Music', 'Kids', 'Docs'];

  Channel channelAt(int index) => Channel(
    name: names[index],
    url: 'https://example.com/${names[index].toLowerCase()}',
    group: 'General',
  );

  /// A library whose first [favorites] channels are all starred, in order.
  Future<Library> libraryWith({required int favorites}) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace([
      for (var i = 0; i < names.length; i++) channelAt(i),
    ], 'Playlist');
    // These tests start from the home screen, so the browser is left closed
    // rather than opening with the app as it does by default.
    await store.setBrowserOnStart(false);
    for (var i = 0; i < favorites; i++) {
      await store.toggleFavorite(channelAt(i));
    }
    return store;
  }

  List<String> order(Library store) =>
      store.favoriteChannels.map((channel) => channel.name).toList();

  Finder tileFor(String name) => find.byKey(
    ValueKey('favorite-https://example.com/${name.toLowerCase()}'),
  );

  /// Tiles are sized so this width gives exactly four columns, which is what
  /// up and down move a favourite by.
  Future<void> pumpHome(WidgetTester tester, Library store) async {
    await tester.binding.setSurfaceSize(const Size(620, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();
  }

  /// Reordering is reached from a tile's menu, which the remote's menu button,
  /// a long press or a right-click all open.
  Future<void> startReordering(WidgetTester tester) async {
    Focus.of(tester.element(tileFor('News'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reorder favourites'));
    await tester.pumpAndSettle();
  }

  testWidgets('a TV remote picks a favourite up, moves it and drops it', (
    tester,
  ) async {
    final store = await libraryWith(favorites: 3);
    await pumpHome(tester, store);
    await startReordering(tester);

    // Reorder mode leaves focus on the grid, so OK picks the tile up.
    Focus.of(tester.element(tileFor('News'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.textContaining('Moving News'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(order(store), ['Sport', 'News', 'Films']);

    // The tile stays picked up and keeps focus, so it can travel further.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(order(store), ['Sport', 'Films', 'News']);
    expect(Focus.of(tester.element(tileFor('News'))).hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.textContaining('Moving News'), findsNothing);

    // Directional buttons return to moving focus once the tile is down.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(order(store), ['Sport', 'Films', 'News']);
  });

  testWidgets('the directional buttons move a favourite a row at a time', (
    tester,
  ) async {
    final store = await libraryWith(favorites: 6);
    await pumpHome(tester, store);
    await startReordering(tester);

    Focus.of(tester.element(tileFor('News'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(order(store), ['Sport', 'Films', 'Music', 'Kids', 'News', 'Docs']);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(order(store), ['News', 'Sport', 'Films', 'Music', 'Kids', 'Docs']);
  });

  testWidgets('back puts a moving favourite down without leaving the app', (
    tester,
  ) async {
    final store = await libraryWith(favorites: 3);
    await pumpHome(tester, store);
    await startReordering(tester);
    Focus.of(tester.element(tileFor('News'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.textContaining('Moving News'), findsNothing);
    // Still in reorder mode, just no longer carrying a tile.
    expect(find.byKey(const Key('reorder-done')), findsOneWidget);
  });

  testWidgets('shift with an arrow key moves a favourite without a mode', (
    tester,
  ) async {
    final store = await libraryWith(favorites: 3);
    await pumpHome(tester, store);

    // The first favourite already holds focus on arrival.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(order(store), ['Sport', 'News', 'Films']);
  });

  testWidgets('touch reorders with the arrow buttons on each tile', (
    tester,
  ) async {
    final store = await libraryWith(favorites: 3);
    await pumpHome(tester, store);
    await startReordering(tester);

    await tester.tap(find.byTooltip('Move News later'));
    await tester.pumpAndSettle();
    expect(order(store), ['Sport', 'News', 'Films']);

    await tester.tap(find.byTooltip('Move News earlier'));
    await tester.pumpAndSettle();
    expect(order(store), ['News', 'Sport', 'Films']);
  });

  testWidgets('touch and mouse reorder by dragging one tile onto another', (
    tester,
  ) async {
    final store = await libraryWith(favorites: 3);
    await pumpHome(tester, store);
    await startReordering(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(tileFor('News')),
    );
    // Hold past the long-press delay before the drag starts.
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(tester.getCenter(tileFor('Films')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(order(store), ['Sport', 'Films', 'News']);
  });

  testWidgets('a plain tap still plays while reorder mode is off', (
    tester,
  ) async {
    final store = await libraryWith(favorites: 3);
    await pumpHome(tester, store);

    await tester.tap(tileFor('Sport'));
    await tester.pump();
    // The player replaces the grid. media_kit has no native player in a test
    // binding, so the widget it builds throws; the swap itself is the point.
    tester.takeException();
    expect(tileFor('Sport'), findsNothing);
    expect(order(store), ['News', 'Sport', 'Films']);
  });

  testWidgets('the chosen order survives a restart', (tester) async {
    final store = await libraryWith(favorites: 3);
    await pumpHome(tester, store);
    await startReordering(tester);
    await tester.tap(find.byTooltip('Move News later'));
    await tester.pumpAndSettle();

    final restored = Library(store.preferences);
    expect(restored.favorites, [
      'https://example.com/sport',
      'https://example.com/news',
      'https://example.com/films',
    ]);
  });

  test(
    'moving a favourite ignores entries the playlist no longer has',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = Library(await SharedPreferences.getInstance());
      await store.replace([
        channelAt(0),
        channelAt(1),
        channelAt(2),
      ], 'Playlist');
      for (var i = 0; i < 3; i++) {
        await store.toggleFavorite(channelAt(i));
      }
      // A playlist without Sport keeps its favourite entry out of the grid.
      await store.replace([channelAt(0), channelAt(2)], 'Playlist');
      expect(order(store), ['News', 'Films']);

      await store.moveFavorite(
        store.favoriteChannels.first.url,
        store.favoriteChannels.last.url,
      );
      expect(order(store), ['Films', 'News']);
    },
  );
}
