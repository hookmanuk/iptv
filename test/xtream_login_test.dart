import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/xtream_api.dart';
import 'package:iptv/xtream_login_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<Library> createLibrary() async {
    SharedPreferences.setMockInitialValues({});
    return Library(await SharedPreferences.getInstance());
  }

  Future<void> fill(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('xtream-server')),
      'https://example.com',
    );
    await tester.enterText(find.byKey(const Key('xtream-username')), 'user');
    await tester.enterText(
      find.byKey(const Key('xtream-password')),
      'password',
    );
  }

  testWidgets(
    'login validates input, hides password, preserves failed imports and retries',
    (tester) async {
      final library = await createLibrary();
      const old = Channel(
        name: 'Existing channel',
        url: 'https://example.com/live/user/password/1.ts',
      );
      await library.replace([old], 'Existing library');
      await library.toggleFavorite(old);
      var calls = 0;
      await tester.pumpWidget(
        IptvApp(
          library: library,
          xtreamLoader:
              ({required server, required username, required password}) async {
                calls++;
                expect(server, 'https://example.com');
                expect(username, 'user');
                expect(password, 'password');
                if (calls == 1) throw const XtreamException('Login failed.');
                return const XtreamImport(
                  channels: [
                    old,
                    Channel(
                      name: 'New channel',
                      url: 'https://example.com/live/user/password/2.ts',
                    ),
                  ],
                  sourceName: 'example.com',
                );
              },
        ),
      );
      // The + menu sits in the home screen's heading, so the catalogue that
      // opens with the app is closed before reaching for it.
      await tester.tap(find.byKey(const Key('browser-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add channels'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xtream Codes login'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign in and import'));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text('Enter your username.'), findsOneWidget);
      await fill(tester);
      final password = find.descendant(
        of: find.byKey(const Key('xtream-password')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(password).obscureText, isTrue);
      await tester.tap(find.text('Sign in and import'));
      await tester.pumpAndSettle();
      expect(find.text('Login failed.'), findsOneWidget);
      expect(library.sourceName, 'Existing library');
      expect(library.channels, [old]);
      await tester.tap(find.text('Sign in and import'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(library.channels.length, 2);
      expect(library.sourceName, 'example.com');
      expect(library.favorites, {old.url});
      expect(Library(library.preferences).channels.length, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel during login does not import a late response', (
    tester,
  ) async {
    final library = await createLibrary();
    final pending = Completer<XtreamImport>();
    var calls = 0;
    await tester.pumpWidget(
      IptvApp(
        library: library,
        xtreamLoader:
            ({required server, required username, required password}) {
              calls++;
              return pending.future;
            },
      ),
    );
    // An empty library asks for the login as it opens.
    await tester.pumpAndSettle();
    await fill(tester);
    await tester.tap(find.text('Sign in and import'));
    await tester.pump();
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Sign in and import'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    pending.complete(
      const XtreamImport(
        channels: [Channel(name: 'Late', url: 'https://example.com/1.ts')],
        sourceName: 'Late',
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(library.channels, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('login remains usable on a phone with the keyboard open', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      tester.view.resetViewInsets();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });
    // An empty library asks for the login as it opens.
    await tester.pumpWidget(IptvApp(library: await createLibrary()));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('xtream-password')));
    await tester.enterText(find.byKey(const Key('xtream-password')), 'test');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a first run asks for the login', (tester) async {
    await tester.pumpWidget(IptvApp(library: await createLibrary()));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Sign in and import'), findsOneWidget);

    // Cancelled, it stays away until asked for.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a library already loaded is not interrupted by the login', (
    tester,
  ) async {
    final library = await createLibrary();
    await library.replace([
      const Channel(name: 'One', url: 'https://example.com/1.ts'),
    ], 'Playlist');
    await tester.pumpWidget(IptvApp(library: library));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a default server leaves only the username and password', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: XtreamLoginDialog(server: 'http://provider.example:8080'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final server = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('xtream-server')),
        matching: find.byType(EditableText),
      ),
    );
    expect(server.controller.text, 'http://provider.example:8080');
    final username = find.descendant(
      of: find.byKey(const Key('xtream-username')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(username).focusNode.hasFocus, isTrue);
  });
}
