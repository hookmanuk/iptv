import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<Library> library() async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(const [
      Channel(
        name: 'Football',
        url: 'https://example.com/football',
        group: 'Premier League',
      ),
      Channel(name: 'News', url: 'https://example.com/news', group: 'News'),
      Channel(
        name: 'Film',
        url: 'https://example.com/film',
        group: 'Drama',
        kind: MediaKind.movie,
      ),
      Channel(
        name: 'Show',
        url: 'https://example.com/show',
        group: 'Comedy',
        kind: MediaKind.series,
      ),
    ], 'Test');
    return store;
  }

  DropdownButtonFormField<String> category(WidgetTester tester) =>
      tester.widget<DropdownButtonFormField<String>>(
        find.byType(DropdownButtonFormField<String>),
      );

  Future<void> kind(WidgetTester tester, MediaKind value) async {
    tester
        .widget<SegmentedButton<MediaKind>>(
          find.byKey(const Key('kind-switch')),
        )
        .onSelectionChanged!({value});
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Premier League defaults once; category choices survive switching and restart',
    (tester) async {
      final store = await library();
      await tester.pumpWidget(IptvApp(library: store));
      await tester.pumpAndSettle();
      expect(category(tester).initialValue, 'Premier League');
      category(tester).onChanged!('News');
      await tester.pumpAndSettle();
      await kind(tester, MediaKind.movie);
      category(tester).onChanged!('Drama');
      await tester.pumpAndSettle();
      await kind(tester, MediaKind.series);
      category(tester).onChanged!('Comedy');
      await tester.pumpAndSettle();
      await kind(tester, MediaKind.live);
      expect(category(tester).initialValue, 'News');
      await tester.pumpWidget(const SizedBox());
      final restored = Library(store.preferences);
      await tester.pumpWidget(IptvApp(library: restored));
      await tester.pumpAndSettle();
      expect(category(tester).initialValue, 'News');
      await kind(tester, MediaKind.movie);
      expect(category(tester).initialValue, 'Drama');
      await kind(tester, MediaKind.series);
      expect(category(tester).initialValue, 'Comedy');
    },
  );

  testWidgets('All is remembered and a removed category falls back safely', (
    tester,
  ) async {
    final store = await library();
    await store.setCategory(MediaKind.live, null);
    await store.setCategory(MediaKind.movie, 'Removed');
    await tester.pumpWidget(IptvApp(library: Library(store.preferences)));
    await tester.pumpAndSettle();
    expect(category(tester).initialValue, isNull);
    await kind(tester, MediaKind.movie);
    expect(category(tester).initialValue, isNull);
    expect(
      find.byKey(const ValueKey('channel-https://example.com/film')),
      findsOneWidget,
    );
  });
}
