import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/remote_search_field.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  /// The browser opens with the app by default; these tests start from the
  /// home screen unless they say otherwise.
  Future<Library> library({bool browserOnStart = false}) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.setBrowserOnStart(browserOnStart);
    return store;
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
      await tester.pumpWidget(IptvApp(library: store));
      expect(find.text('Add playlist URL'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('the browser opens with the app and takes the focus', (
    tester,
  ) async {
    final store = await library(browserOnStart: true);
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news', group: 'News'),
      Channel(name: 'Cinema', url: 'https://example.com/cinema'),
    ], 'Playlist');
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('kind-switch')), findsOneWidget);
    expect(
      Focus.of(
        tester.element(
          find.byKey(const ValueKey('channel-https://example.com/news')),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );
  });

  testWidgets('left from the leftmost favourite reaches the browser', (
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
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kind-switch')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('kind-switch')), findsOneWidget);
    expect(
      Focus.of(
        tester.element(
          find.byKey(const ValueKey('channel-https://example.com/news')),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );
  });

  testWidgets('starring a channel leaves the focus on its own row', (
    tester,
  ) async {
    final store = await library(browserOnStart: true);
    await store.replace(const [
      Channel(name: 'One', url: 'https://example.com/one'),
      Channel(name: 'Two', url: 'https://example.com/two'),
      Channel(name: 'Three', url: 'https://example.com/three'),
    ], 'Playlist');
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    final middle = find.byKey(
      const ValueKey('channel-https://example.com/two'),
    );
    Focus.of(tester.element(middle)).requestFocus();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add favourite').at(1));
    await tester.pumpAndSettle();

    expect(store.favorites, ['https://example.com/two']);
    // The rebuild must not carry the focus onto a neighbouring row.
    expect(Focus.of(tester.element(middle)).hasPrimaryFocus, isTrue);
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
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pump();

    expect(find.text('FAVOURITE CHANNELS'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('favorite-https://example.com/news')),
      findsOneWidget,
    );
    // The unfavourited channel is only in the hidden browser.
    expect(find.text('Cinema'), findsNothing);
    expect(find.byKey(const Key('kind-switch')), findsNothing);

    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kind-switch')), findsOneWidget);
    expect(find.text('Cinema'), findsOneWidget);

    await tester.tap(find.byKey(const Key('browser-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kind-switch')), findsNothing);
  });

  testWidgets('the first favourite holds focus on arrival', (tester) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
      Channel(name: 'Sport', url: 'https://example.com/sport'),
    ], 'Playlist');
    for (final url in [
      'https://example.com/news',
      'https://example.com/sport',
    ]) {
      await store.toggleFavorite(Channel(name: url, url: url));
    }
    await tester.pumpWidget(IptvApp(library: store));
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
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    expect(find.text('Pin the channels you watch most'), findsOneWidget);
    await tester.tap(find.byKey(const Key('browse-all-empty')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kind-switch')), findsOneWidget);

    // Starring a channel promotes it to the home view.
    await tester.tap(find.byTooltip('Add favourite'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-close')));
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
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    final favorite = find.byKey(
      const ValueKey('favorite-https://example.com/sport'),
    );
    final row = find.byKey(const ValueKey('channel-https://example.com/news'));
    expect(Focus.of(tester.element(favorite)).hasPrimaryFocus, isTrue);

    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    // Browse All is a question about which part of the catalogue to look at,
    // so it lands on the category rather than on the first row under it.
    expect(row, findsOneWidget);
    expect(
      find
          .ancestor(
            of: find.byWidget(
              FocusManager.instance.primaryFocus!.context!.widget,
            ),
            matching: find.byType(DropdownButtonFormField<String>),
          )
          .evaluate(),
      isNotEmpty,
    );

    await tester.tap(find.byKey(const Key('browser-close')));
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(favorite)).hasPrimaryFocus, isTrue);
  });

  /// Whether whatever holds the focus sits inside the widget marked [key].
  bool focusedInside(Key key) {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    var found = false;
    context.visitAncestorElements((element) {
      found = element.widget.key == key;
      return !found;
    });
    return found;
  }

  testWidgets('an empty catalogue is still reachable, on its kind switch', (
    tester,
  ) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
    ], 'Playlist');
    await store.toggleFavorite(
      const Channel(name: 'News', url: 'https://example.com/news'),
    );
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();
    // Nothing but a live channel is starred, so Movies lists nothing at all.
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('channel-https://example.com/news')),
      findsNothing,
    );

    // Leave for the favourites and reach back across. With no row to land on
    // it is the Live/Movies/TV switch that takes the focus, which is the way
    // back out of a catalogue with nothing in it.
    await tester.tap(find.byKey(const Key('browser-close')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('kind-switch')), findsOneWidget);
    expect(focusedInside(const Key('kind-switch')), isTrue);
  });

  testWidgets('a held Up can reach the toolbar', (tester) async {
    final store = await library();
    const news = Channel(name: 'News', url: 'https://example.com/news');
    const film = Channel(
      name: 'A Film',
      url: 'https://example.com/movie/7.mkv',
      kind: MediaKind.movie,
    );
    await store.replace(const [news, film], 'Playlist');
    await store.toggleFavorite(news);
    // Part-way through, so the rows are Favourites and In Progress: a held Up
    // has a row to travel through before it reaches the heading.
    await store.recordProgress(
      film.url,
      const Duration(minutes: 20),
      const Duration(hours: 1),
    );
    await store.setBrowserOnStart(false);
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    Focus.of(
      tester.element(
        find.byKey(const ValueKey('card-https://example.com/movie/7.mkv')),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();

    var reachedToolbar = false;
    for (var press = 0; press < 8; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      reachedToolbar |= focusedInside(const Key('browser-toggle'));
      if (focusedInside(const Key('browser-toggle'))) {
        expect(
          Scrollable.of(
            tester.element(find.byKey(const Key('browser-toggle'))),
          ).position.pixels,
          0,
        );
      }
    }
    expect(reachedToolbar, isTrue);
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
    await tester.pumpWidget(IptvApp(library: store));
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
    await tester.pumpWidget(IptvApp(library: store));
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();

    // The field has to be opened before it accepts text.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Cinema');
    await tester.pump();
    expect(find.text('World News'), findsNothing);
    expect(
      find.byKey(const ValueKey('channel-https://example.com/cinema')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Add favourite'));
    await tester.pumpAndSettle();
    final restored = Library(store.preferences);
    expect(restored.channels.length, 2);
    expect(restored.favorites, ['https://example.com/cinema']);
  });

  testWidgets('search does not open the keyboard until it is chosen', (
    tester,
  ) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
    ], 'Playlist');
    await tester.pumpWidget(IptvApp(library: store));
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();

    // The field's own traversal stop, which sits inside RemoteSearchField.
    final searchNode = tester
        .widget<Focus>(
          find
              .descendant(
                of: find.byType(RemoteSearchField),
                matching: find.byType(Focus),
              )
              .first,
        )
        .focusNode!;

    searchNode.requestFocus();
    await tester.pumpAndSettle();
    // A remote parking on the box must not summon the on-screen keyboard.
    expect(searchNode.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.hasAnyClients, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.hasAnyClients, isFalse);
    // Leaving the text box returns focus to it, not onward to the next control.
    expect(searchNode.hasPrimaryFocus, isTrue);
  });

  testWidgets('the heading controls are reachable from the content', (
    tester,
  ) async {
    final store = await library();
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
    ], 'Playlist');
    await store.toggleFavorite(
      const Channel(name: 'News', url: 'https://example.com/news'),
    );
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();

    // Focus starts on the first favourite; up has to reach the heading.
    expect(
      Focus.of(
        tester.element(
          find.byKey(const ValueKey('favorite-https://example.com/news')),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );
    // Moving up walks the header buttons before leaving the body entirely.
    var reachedHeading = false;
    for (var press = 0; press < 6 && !reachedHeading; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      reachedHeading = Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(const Key('browser-toggle')),
            matching: find.text('Browse All'),
          ),
        ),
      ).hasPrimaryFocus;
    }
    expect(reachedHeading, isTrue);
  });

  for (final systemBack in [true, false]) {
    testWidgets(
      'Back from playback returns home without exit (system: $systemBack)',
      (tester) async {
        final store = await library();
        const news = Channel(name: 'News', url: 'https://example.com/news');
        await store.replace(const [news], 'Playlist');
        await store.toggleFavorite(news);
        await tester.pumpWidget(
          IptvApp(
            library: store,
            playbackBuilder: (_) => const SizedBox(key: Key('test-player')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('favorite-https://example.com/news')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('test-player')), findsOneWidget);
        final playbackBack = tester
            .widget<PopScope>(
              find.byWidgetPredicate((widget) => widget is PopScope),
            )
            .onPopInvokedWithResult!;
        // With the controls up, Back only puts them away; the next leaves.
        for (var press = 0; press < 2; press++) {
          if (systemBack) {
            await tester.binding.handlePopRoute();
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          }
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('test-player')),
            press == 0 ? findsOneWidget : findsNothing,
          );
        }
        expect(find.text('Exit IPTV?'), findsNothing);
        expect(find.byKey(const Key('browser-toggle')), findsOneWidget);

        // A delayed callback still belongs to playback, even after the short
        // remote repeat guard has expired.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 800)),
        );
        playbackBack(false, null);
        await tester.pumpAndSettle();
        expect(find.text('Exit IPTV?'), findsNothing);

        // New Backs from the actual homepage are allowed to ask about exit.
        for (var press = 0; press < 2; press++) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        expect(find.text('Exit IPTV?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('it takes two Backs on the home screen to ask about exiting', (
    tester,
  ) async {
    final store = await library();
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();
    // An empty library opens on the login, put aside before any Back.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // A stray press, or a remote's Back pressed out of habit, asks nothing.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Exit IPTV?'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Exit IPTV?'), findsOneWidget);
    expect(find.textContaining('Press Back again'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Exit IPTV?'), findsNothing);
  });

  testWidgets('Down from the heading enters the rows, and Left the sidebar', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = await library();
    const news = Channel(name: 'News', url: 'https://example.com/news');
    await store.replace(const [news], 'Playlist');
    await store.toggleFavorite(news);
    await tester.pumpWidget(IptvApp(library: store));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-toggle')));
    await tester.pumpAndSettle();

    // The heading belongs to the home screen now, so Down from it lands on
    // the rows; the sidebar beside them is a step to the left of the first
    // card in any of them.
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(const Key('settings-button')),
          matching: find.byType(Icon),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      Focus.of(
        tester.element(
          find.byKey(const ValueKey('favorite-https://example.com/news')),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();

    expect(
      Focus.of(
        tester.element(
          find.byKey(const ValueKey('channel-https://example.com/news')),
        ),
      ).hasPrimaryFocus,
      isTrue,
    );
  });
}
