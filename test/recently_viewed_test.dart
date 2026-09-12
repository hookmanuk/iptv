import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // The sentinel the catalogue files its Recently Viewed category under. It
  // is private to the screen, so the test names it the same way a stored
  // preference does rather than reaching into the widget.
  const recentLiveGroup = '\u0000recent-live';

  Channel live(int index) => Channel(
    name: 'Channel $index',
    url: 'https://example.com/live/$index',
    group: index.isEven ? 'Sport' : 'News',
  );

  const film = Channel(
    name: 'Film',
    url: 'https://example.com/film',
    group: 'Drama',
    kind: MediaKind.movie,
  );

  Future<Library> makeLibrary({int channels = 3}) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace([
      for (var index = 0; index < channels; index++) live(index),
      film,
    ], 'Test');
    return store;
  }

  List<String> names(Library store) => [
    for (final channel in store.recentlyViewedLive) channel.name,
  ];

  group('the library records what was watched', () {
    test('newest first, and only live channels', () async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.recordLiveView(live(1));
      await store.recordLiveView(film);
      expect(names(store), ['Channel 1', 'Channel 0']);
    });

    test('watching one again moves it up rather than repeating it', () async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.recordLiveView(live(1));
      await store.recordLiveView(live(2));
      await store.recordLiveView(live(0));
      expect(names(store), ['Channel 0', 'Channel 2', 'Channel 1']);
    });

    test('flicking back to the channel already on changes nothing', () async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.recordLiveView(live(1));
      await store.recordLiveView(live(1));
      expect(names(store), ['Channel 1', 'Channel 0']);
    });

    test('it holds twenty distinct channels, dropping the oldest', () async {
      final store = await makeLibrary(channels: 25);
      for (var index = 0; index < 25; index++) {
        await store.recordLiveView(live(index));
      }
      expect(store.recentlyViewedLive, hasLength(Library.maxRecentLive));
      expect(names(store).first, 'Channel 24');
      expect(names(store).last, 'Channel 5');
      // The five that fell off the end are gone, not merely out of order.
      expect(names(store), isNot(contains('Channel 4')));
    });

    test('twenty distinct channels survive any amount of flicking', () async {
      final store = await makeLibrary(channels: 25);
      for (var round = 0; round < 3; round++) {
        for (var index = 0; index < 25; index++) {
          await store.recordLiveView(live(index));
        }
      }
      expect(store.recentlyViewedLive, hasLength(Library.maxRecentLive));
      expect(names(store).toSet(), hasLength(Library.maxRecentLive));
    });

    test('the list survives a restart', () async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.recordLiveView(live(2));
      final restored = Library(store.preferences);
      expect(names(restored), ['Channel 2', 'Channel 0']);
    });

    test('a channel the provider has dropped falls out of the list', () async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.recordLiveView(live(1));
      await store.replace([live(1)], 'Test');
      expect(names(store), ['Channel 1']);
    });

    test('clearing it empties the list for good', () async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.clearRecentlyViewedLive();
      expect(store.recentlyViewedLive, isEmpty);
      expect(Library(store.preferences).recentlyViewedLive, isEmpty);
    });
  });

  group('the catalogue offers it as a category', () {
    DropdownButtonFormField<String> category(WidgetTester tester) =>
        tester.widget<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>),
        );

    Future<void> openBrowser(WidgetTester tester, Library store) async {
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          playbackBuilder: (_) => const SizedBox.shrink(),
        ),
      );
      await tester.pumpAndSettle();
      // The catalogue opens with the app by default, so Browse All is only
      // there to press when a stored preference has kept it shut.
      if (find.byKey(const Key('browser-toggle')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('browser-toggle')));
        await tester.pumpAndSettle();
      }
    }

    Future<void> kind(WidgetTester tester, MediaKind value) async {
      tester
          .widget<SegmentedButton<MediaKind>>(
            find.byKey(const Key('kind-switch')),
          )
          .onSelectionChanged!({value});
      await tester.pumpAndSettle();
    }

    testWidgets('it lists the channels last watched, newest first', (
      tester,
    ) async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.recordLiveView(live(2));
      await openBrowser(tester, store);
      category(tester).onChanged!(recentLiveGroup);
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('channel-${live(2).url}')), findsOneWidget);
      expect(find.byKey(ValueKey('channel-${live(0).url}')), findsOneWidget);
      // The one never watched is absent, whatever category it belongs to.
      expect(find.byKey(ValueKey('channel-${live(1).url}')), findsNothing);
      // Newest first: Channel 2's tile sits above Channel 0's.
      expect(
        tester.getTopLeft(find.byKey(ValueKey('channel-${live(2).url}'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(ValueKey('channel-${live(0).url}'))).dy,
        ),
      );
    });

    testWidgets('playing a channel puts it at the head of the list', (
      tester,
    ) async {
      final store = await makeLibrary();
      await openBrowser(tester, store);
      category(tester).onChanged!(null);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('channel-${live(1).url}')));
      await tester.pumpAndSettle();
      expect(names(store), ['Channel 1']);
    });

    testWidgets('the live catalogue offers it and the others do not', (
      tester,
    ) async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await openBrowser(tester, store);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Recently Viewed'), findsWidgets);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await kind(tester, MediaKind.movie);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Recently Viewed'), findsNothing);
    });

    testWidgets('the chosen category survives a restart', (tester) async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await openBrowser(tester, store);
      category(tester).onChanged!(recentLiveGroup);
      await tester.pumpAndSettle();
      expect(category(tester).initialValue, recentLiveGroup);

      await tester.pumpWidget(const SizedBox());
      final restored = Library(store.preferences);
      await openBrowser(tester, restored);
      expect(category(tester).initialValue, recentLiveGroup);
    });

    testWidgets('an empty list says what will fill it', (tester) async {
      final store = await makeLibrary();
      await openBrowser(tester, store);
      category(tester).onChanged!(recentLiveGroup);
      await tester.pumpAndSettle();
      expect(find.textContaining('No channels watched yet'), findsOneWidget);
      expect(find.textContaining('20'), findsOneWidget);
    });
  });

  group('the home screen carries it as a row', () {
    Future<void> openHome(WidgetTester tester, Library store) async {
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        IptvApp(
          library: store,
          playbackBuilder: (_) => const SizedBox.shrink(),
        ),
      );
      await tester.pumpAndSettle();
      // The catalogue opens with the app, and the rows sit behind it.
      if (find.byKey(const Key('browser-close')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('browser-close')));
        await tester.pumpAndSettle();
      }
    }

    Finder rowTitled(String title) => find.text(title, skipOffstage: false);

    testWidgets('Recent Channels sits under In Progress', (tester) async {
      final store = await makeLibrary();
      await store.recordProgress(
        film.url,
        const Duration(minutes: 20),
        const Duration(hours: 1),
      );
      await store.recordLiveView(live(0));
      await openHome(tester, store);

      expect(rowTitled('RECENT CHANNELS'), findsOneWidget);
      expect(rowTitled('IN PROGRESS'), findsOneWidget);
      // Under the queue, and under the favourites above that.
      expect(
        tester.getTopLeft(rowTitled('RECENT CHANNELS')).dy,
        greaterThan(tester.getTopLeft(rowTitled('IN PROGRESS')).dy),
      );
      expect(
        tester.getTopLeft(rowTitled('IN PROGRESS')).dy,
        greaterThan(tester.getTopLeft(rowTitled('FAVOURITE CHANNELS')).dy),
      );
    });

    testWidgets('it shows the channels watched, newest first', (tester) async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await store.recordLiveView(live(2));
      await openHome(tester, store);

      final row = find.ancestor(
        of: rowTitled('RECENT CHANNELS'),
        matching: find.byType(Column),
      );
      expect(row, findsWidgets);
      expect(
        find.descendant(
          of: row.first,
          matching: find.text('Channel 2', skipOffstage: false),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row.first,
          matching: find.text('Channel 1', skipOffstage: false),
        ),
        findsNothing,
      );
    });

    testWidgets('nothing watched leaves the row out', (tester) async {
      final store = await makeLibrary();
      await openHome(tester, store);
      expect(rowTitled('RECENT CHANNELS'), findsNothing);
      // The favourites row keeps its heading even when empty; this one does
      // not, so its absence is what says nothing has been watched.
      expect(rowTitled('FAVOURITE CHANNELS'), findsOneWidget);
    });

    testWidgets('the Movies filter leaves it out', (tester) async {
      final store = await makeLibrary();
      await store.recordLiveView(live(0));
      await openHome(tester, store);
      expect(rowTitled('RECENT CHANNELS'), findsOneWidget);

      tester
          .widget<SegmentedButton<MediaKind?>>(find.byKey(const Key('home-filter')))
          .onSelectionChanged!({MediaKind.movie});
      await tester.pumpAndSettle();
      expect(rowTitled('RECENT CHANNELS'), findsNothing);
    });
  });
}
