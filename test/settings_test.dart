import 'package:iptv/card_font_size.dart';
import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/settings_screen.dart';
import 'package:iptv/system_channel.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // These tests stand in for an Android host, which the desktop test runner
  // is not.
  setUp(() => SystemChannel.isSupported = () => true);
  tearDown(() {
    SystemChannel.isSupported = () => Platform.isAndroid;
    SystemChannel.canInstallUpdates = () async => true;
    SystemChannel.requestInstallPermission = () async {};
  });

  Future<Library> makeLibrary() async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
    ], 'Playlist');
    // These tests start from the home screen, so the browser is left closed
    // rather than opening with the app as it does by default.
    await store.setBrowserOnStart(false);
    return store;
  }

  // The installed build under test is 0, so any positive build is an update.
  Future<ReleaseInfo?> newer() async =>
      const ReleaseInfo(version: '9.9.9', build: 999, notes: 'Newer build.');

  Future<void> openSettings(WidgetTester tester, Widget app) async {
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    // Settings sits in the home screen's heading, so the catalogue — which
    // opens with the app — is closed before reaching for it.
    if (find.byKey(const Key('browser-close')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('browser-close')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
  }

  testWidgets('the channel list can be told not to open with the app', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = Library(await SharedPreferences.getInstance());
    await store.replace(const [
      Channel(name: 'News', url: 'https://example.com/news'),
    ], 'Playlist');
    // On by default.
    expect(store.browserOnStart, isTrue);
    await openSettings(tester, IptvApp(library: store));

    await tester.ensureVisible(find.byKey(const Key('browser-on-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-on-start')));
    await tester.pumpAndSettle();
    expect(store.browserOnStart, isFalse);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('browser-on-start')))
          .value,
      isFalse,
    );

    // And it is remembered for the next start.
    expect(Library(store.preferences).browserOnStart, isFalse);
  });

  testWidgets('card font size defaults to medium and remembers every choice', (
    tester,
  ) async {
    final store = await makeLibrary();
    expect(store.cardFontSize, CardFontSize.medium);
    await openSettings(tester, IptvApp(library: store));
    for (final size in CardFontSize.values) {
      final field = find.byKey(const Key('card-font-size'));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text(size.label).last);
      await tester.pumpAndSettle();
      expect(store.cardFontSize, size);
      expect(Library(store.preferences).cardFontSize, size);
    }
  });

  testWidgets('settings shows the version and installs an update', (
    tester,
  ) async {
    var installed = <String>[];
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (onProgress, cancelled) async {
          onProgress(0.5);
          onProgress(1);
          return '/tmp/app-release.apk';
        },
        updateInstaller: (path) async {
          installed.add(path);
          return InstallOutcome.started;
        },
      ),
    );

    expect(find.byKey(const Key('app-version')), findsOneWidget);
    // The server the package comes from is not the user's concern.
    expect(find.textContaining('hookmanstatic'), findsNothing);

    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    // Downloading stops at the package: the installer is a second press, so
    // that it is opened by a gesture of the viewer's rather than by itself.
    expect(installed, isEmpty);
    expect(find.textContaining('Choose Install'), findsOneWidget);

    await tester.tap(find.byKey(const Key('install-button')));
    await tester.pumpAndSettle();
    expect(installed, ['/tmp/app-release.apk']);
    expect(find.textContaining('Confirm the install'), findsOneWidget);
  });

  for (final throws in [false, true]) {
    testWidgets('retry opens the existing APK (installer throws: $throws)', (
      tester,
    ) async {
      var downloads = 0;
      var installs = 0;
      await openSettings(
        tester,
        IptvApp(
          library: await makeLibrary(),
          releaseChecker: newer,
          updateDownloader: (_, _) async {
            downloads++;
            return '/tmp/app-release.apk';
          },
          updateInstaller: (path) async {
            expect(path, '/tmp/app-release.apk');
            installs++;
            if (throws && installs == 1) throw StateError('installer failed');
            return InstallOutcome.started;
          },
        ),
      );
      await tester.tap(find.byKey(const Key('update-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('install-button')));
      await tester.pumpAndSettle();
      if (throws) {
        expect(find.textContaining('could not be opened'), findsOneWidget);
        expect(find.textContaining('could not be downloaded'), findsNothing);
      }
      // The package is downloaded once however many times it is opened.
      await tester.tap(find.byKey(const Key('install-button')));
      await tester.pumpAndSettle();
      expect(downloads, 1);
      expect(installs, 2);
      expect(find.textContaining('Confirm the install'), findsOneWidget);
    });
  }

  testWidgets('downloading asks for nothing and says one thing', (
    tester,
  ) async {
    var asked = 0;
    SystemChannel.canInstallUpdates = () async => false;
    SystemChannel.requestInstallPermission = () async => asked++;
    final installed = <String>[];
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (path) async {
          installed.add(path);
          return InstallOutcome.started;
        },
      ),
    );

    // The download press ends on the package and nothing else: no settings
    // screen the viewer never asked for, and one line of text rather than a
    // second replacing the first.
    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    expect(asked, 0);
    expect(find.textContaining('install unknown apps'), findsNothing);
    expect(find.textContaining('Choose Install'), findsOneWidget);
    expect(installed, isEmpty);

    // And the one press of Install that follows opens the installer.
    await tester.tap(find.byKey(const Key('install-button')));
    await tester.pumpAndSettle();
    expect(installed, ['/tmp/app-release.apk']);
    expect(find.textContaining('Confirm the install'), findsOneWidget);
  });

  testWidgets('the install permission never costs a second press', (
    tester,
  ) async {
    var allowed = false;
    final handed = <String>[];
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (path) async {
          handed.add(path);
          // Android refuses to open an installer for an app that may not
          // install unknown apps. The host opens that setting instead, and
          // the viewer grants it there.
          if (!allowed) {
            allowed = true;
            return InstallOutcome.permissionNeeded;
          }
          return InstallOutcome.started;
        },
      ),
    );

    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    // The single press of Install is what asks, by way of the installer.
    await tester.tap(find.byKey(const Key('install-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('install unknown apps'), findsOneWidget);

    // Coming back finishes it, so that press was the only one it took.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(handed, ['/tmp/app-release.apk', '/tmp/app-release.apk']);
    expect(find.textContaining('Confirm the install'), findsOneWidget);
  });

  testWidgets('nothing is asked for where the permission is already held', (
    tester,
  ) async {
    var asked = 0;
    SystemChannel.canInstallUpdates = () async => true;
    SystemChannel.requestInstallPermission = () async => asked++;
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (_) async => InstallOutcome.started,
      ),
    );

    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    expect(asked, 0);
    expect(find.textContaining('Choose Install'), findsOneWidget);
  });

  testWidgets('a failed download can be retried', (tester) async {
    var attempts = 0;
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (_, _) async {
          attempts++;
          if (attempts == 1) throw StateError('offline');
          return '/tmp/app-release.apk';
        },
        updateInstaller: (_) async => InstallOutcome.started,
      ),
    );

    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be downloaded'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Try again'), findsOneWidget);

    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    expect(attempts, 2);

    await tester.tap(find.byKey(const Key('install-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirm the install'), findsOneWidget);
  });

  testWidgets('reaching the update button shows what is published', (
    tester,
  ) async {
    // Short enough that the update panel sits below the fold, as it does on
    // a television.
    await tester.binding.setSurfaceSize(const Size(700, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: () async => const ReleaseInfo(
          version: '1.2.3',
          build: 7,
          notes: 'Faster startup.',
        ),
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (_) async => InstallOutcome.started,
      ),
    );

    // The button takes the focus as the dialog opens, and what it is about —
    // the version published and what is new in it — comes with it.
    final panel = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(panel).position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, position.maxScrollExtent);
    expect(find.text('Version 1.2.3 is available.'), findsOneWidget);
    expect(find.text('Faster startup.'), findsOneWidget);
  });

  testWidgets('updating scrolls its outcome into view', (tester) async {
    // Short enough that the panel outgrows the dialog, as it does on a
    // television, so what updating reports lands below the fold.
    await tester.binding.setSurfaceSize(const Size(700, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (_) async => InstallOutcome.started,
      ),
    );
    final panel = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('install-button')));
    await tester.pumpAndSettle();

    final position = tester.state<ScrollableState>(panel).position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, position.maxScrollExtent);
    expect(find.textContaining('Confirm the install'), findsOneWidget);
  });

  testWidgets(
    'a package waiting on permission installs itself on the way back',
    (tester) async {
      final handed = <String>[];
      var granted = false;
      await openSettings(
        tester,
        IptvApp(
          library: await makeLibrary(),
          releaseChecker: newer,
          updateDownloader: (_, _) async => '/tmp/app-release.apk',
          updateInstaller: (path) async {
            handed.add(path);
            // Android refuses until this app may install unknown apps; the
            // host opens that setting and the viewer grants it.
            if (!granted) {
              granted = true;
              return InstallOutcome.permissionNeeded;
            }
            return InstallOutcome.started;
          },
        ),
      );
      await tester.tap(find.byKey(const Key('update-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('install-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('install unknown apps'), findsOneWidget);
      expect(handed, ['/tmp/app-release.apk']);

      // Coming back from that screen installs the package already downloaded,
      // rather than costing a second press and a second download.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(handed, ['/tmp/app-release.apk', '/tmp/app-release.apk']);
      expect(find.textContaining('Confirm the install'), findsOneWidget);
    },
  );

  testWidgets('an installer that refuses to open says so', (tester) async {
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (_) async => InstallOutcome.failed,
      ),
    );
    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('install-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be opened'), findsOneWidget);
  });

  testWidgets(
    'a completed download focuses Install for the next remote press',
    (tester) async {
      final finished = Completer<String?>();
      final installed = <String>[];
      await openSettings(
        tester,
        IptvApp(
          library: await makeLibrary(),
          releaseChecker: newer,
          updateDownloader: (_, _) => finished.future,
          updateInstaller: (path) async {
            installed.add(path);
            return InstallOutcome.started;
          },
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('cancel-update-button')), findsOneWidget);
      finished.complete('/tmp/app-release.apk');
      await tester.pumpAndSettle();
      final button = tester.widget<TextButton>(
        find.byKey(const Key('install-button')),
      );
      expect(button.focusNode!.hasPrimaryFocus, isTrue);
      // Android's install permission activity can take focus after the download
      // completes. Returning still leaves Select on Install, without an arrow.
      button.focusNode!.unfocus();
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(button.focusNode!.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(installed, ['/tmp/app-release.apk']);
    },
  );

  testWidgets('a download in progress can be cancelled', (tester) async {
    var installs = 0;
    late bool Function() wasCancelled;
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: newer,
        updateDownloader: (onProgress, cancelled) async {
          wasCancelled = cancelled;
          onProgress(0.25);
          // Hold the download open so the test can press Cancel.
          while (!cancelled()) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          return null;
        },
        updateInstaller: (_) async {
          installs++;
          return InstallOutcome.started;
        },
      ),
    );

    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pump();
    expect(find.textContaining('Downloading'), findsOneWidget);
    expect(wasCancelled(), isFalse);

    await tester.tap(find.byKey(const Key('cancel-update-button')));
    await tester.pumpAndSettle();
    expect(find.text('Update cancelled.'), findsOneWidget);
    // Nothing was handed to the installer, and Download is offered again.
    expect(installs, 0);
    expect(find.byKey(const Key('update-button')), findsOneWidget);
  });

  testWidgets('updating is offered only where a package can be installed', (
    tester,
  ) async {
    SystemChannel.isSupported = () => false;
    await openSettings(tester, IptvApp(library: await makeLibrary()));
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('update-button')))
          .onPressed,
      isNull,
    );
    expect(find.textContaining('replace the installed folder'), findsOneWidget);
  });

  testWidgets('the newest published version is offered', (tester) async {
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: () async => const ReleaseInfo(
          version: '1.2.3',
          build: 7,
          notes: 'Faster startup.',
        ),
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (_) async => InstallOutcome.started,
      ),
    );
    expect(find.text('Version 1.2.3 is available.'), findsOneWidget);
    expect(find.text('Faster startup.'), findsOneWidget);
    expect(find.byKey(const Key('update-button')), findsOneWidget);
  });

  testWidgets('an installed build that is current is not offered an update', (
    tester,
  ) async {
    var downloads = 0;
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        // The test binding reports build 0, so nothing published is newer.
        releaseChecker: () async =>
            const ReleaseInfo(version: '0.0.0', build: 0),
        updateDownloader: (_, _) async {
          downloads++;
          return '/tmp/app-release.apk';
        },
        updateInstaller: (_) async => InstallOutcome.started,
      ),
    );

    expect(find.text('This is the latest version.'), findsOneWidget);
    // Nothing to update to, so the button offers another look instead.
    expect(find.byKey(const Key('update-button')), findsNothing);
    await tester.tap(find.byKey(const Key('recheck-button')));
    await tester.pumpAndSettle();
    expect(downloads, 0);
    expect(find.text('This is the latest version.'), findsOneWidget);
  });

  testWidgets('a version check that fails still allows updating', (
    tester,
  ) async {
    await openSettings(
      tester,
      IptvApp(
        library: await makeLibrary(),
        releaseChecker: () async => throw StateError('offline'),
        updateDownloader: (_, _) async => '/tmp/app-release.apk',
        updateInstaller: (_) async => InstallOutcome.started,
      ),
    );

    expect(find.textContaining('Could not check for updates'), findsOneWidget);
    await tester.tap(find.byKey(const Key('update-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('install-button')));
    await tester.pumpAndSettle();
    // A missing version file must not be able to block updating altogether.
    expect(find.textContaining('Confirm the install'), findsOneWidget);
  });

  group('frame rate matching', () {
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannel.channel, (call) async {
            calls.add(call);
            return call.method == 'matchFrameRate' ? true : null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannel.channel, null);
    });

    test('50fps selects 50Hz', () async {
      expect(await SystemChannel.matchFrameRate(50), isTrue);
      expect(calls.single.method, 'matchFrameRate');
      expect(calls.single.arguments, {'refreshRate': 50.0});
    });

    test('24fps stays in the 60Hz family', () async {
      expect(await SystemChannel.matchFrameRate(23.976), isTrue);
      expect(calls.single.arguments, {'refreshRate': 60.0});
    });

    test('unknown frame rates do not request a display mode', () async {
      expect(await SystemChannel.matchFrameRate(18), isFalse);
      expect(calls, isEmpty);
    });

    test('ending playback hands the refresh rate back', () async {
      await SystemChannel.clearFrameRate();
      expect(calls.single.method, 'clearFrameRate');
    });

    test('a host without mode switching is not an error', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannel.channel, (call) async {
            throw MissingPluginException();
          });
      expect(await SystemChannel.matchFrameRate(50), isFalse);
    });

    test('nothing is sent on platforms without the host', () async {
      SystemChannel.isSupported = () => false;
      expect(await SystemChannel.matchFrameRate(50), isFalse);
      await SystemChannel.clearFrameRate();
      expect(await SystemChannel.updateFilePath(), isNull);
      expect(
        await SystemChannel.installUpdate('/tmp/x.apk'),
        InstallOutcome.failed,
      );
      expect(calls, isEmpty);
    });
  });

  group('delete account', () {
    const account = XtreamAccount(
      server: 'https://example.com/',
      username: 'user',
      password: 'pass',
    );
    const news = Channel(name: 'News', url: 'https://example.com/live/1.ts');

    Future<Library> signedIn() async {
      SharedPreferences.setMockInitialValues({});
      final store = Library(await SharedPreferences.getInstance());
      await store.replace(const [news], 'example.com', account: account);
      await store.setBrowserOnStart(false);
      await store.toggleFavorite(news);
      return store;
    }

    testWidgets('a playlist without a login offers nothing to delete', (
      tester,
    ) async {
      await openSettings(tester, IptvApp(library: await makeLibrary()));
      expect(find.byKey(const Key('delete-account')), findsNothing);
    });

    testWidgets('the button is red and asks before it deletes', (tester) async {
      final store = await signedIn();
      await openSettings(tester, IptvApp(library: store));
      final button = find.byKey(const Key('delete-account'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final error = Theme.of(tester.element(button)).colorScheme.error;
      expect(
        tester
            .widget<ButtonStyleButton>(button)
            .style
            ?.foregroundColor
            ?.resolve({}),
        error,
      );

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Delete account?'), findsOneWidget);
      // Cancel is where the remote starts, and keeps everything.
      final cancel = find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.text('Cancel'),
      );
      expect(Focus.of(tester.element(cancel)).hasPrimaryFocus, isTrue);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(find.text('Delete account?'), findsNothing);
      expect(store.account, isNotNull);
      expect(store.favorites, [news.url]);
    });

    testWidgets('deleting signs out, forgets the user and asks for a login', (
      tester,
    ) async {
      final store = await signedIn();
      await store.recordProgress(
        news.url,
        const Duration(minutes: 5),
        const Duration(hours: 1),
      );
      final preferences = store.preferences;
      // Someone else signed in on this device before keeps what is theirs.
      await preferences.setString('u.other.favorites.v1', '[]');
      expect(
        preferences.getKeys().any((key) => key.startsWith('u.user.')),
        isTrue,
      );

      await openSettings(tester, IptvApp(library: store));
      await tester.ensureVisible(find.byKey(const Key('delete-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-delete-account')));
      await tester.pumpAndSettle();

      expect(store.account, isNull);
      expect(store.channels, isEmpty);
      expect(store.favorites, isEmpty);
      expect(preferences.getString('xtream.account'), isNull);
      expect(
        preferences.getKeys().where((key) => key.startsWith('u.user.')),
        isEmpty,
      );
      expect(preferences.getString('u.other.favorites.v1'), '[]');
      // Settings has gone, and the login a first run shows is up instead.
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Sign in and import'), findsOneWidget);
    });
  });
}
