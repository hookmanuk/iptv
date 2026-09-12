import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/refresh_progress.dart';
import 'package:iptv/refresh_progress_dialog.dart';

void main() {
  testWidgets('live stages update in place and results remain readable', (
    tester,
  ) async {
    final report = RefreshReport()..start();
    addTearDown(report.dispose);
    report.update(
      const RefreshUpdate('movies', 'Movies', 'Waiting for provider'),
    );
    await tester.pumpWidget(
      MaterialApp(home: RefreshProgressDialog(report: report)),
    );
    expect(find.text('Refreshing catalogue'), findsOneWidget);
    report.update(const RefreshUpdate('movies', 'Movies', '12.5 MB received'));
    await tester.pump();
    expect(report.stages, hasLength(1));
    expect(find.text('12.5 MB received'), findsOneWidget);
    report.update(
      const RefreshUpdate(
        'movies',
        'Movies',
        'Downloaded and decoded',
        complete: true,
      ),
    );
    report.finish('Catalogue refreshed: 50000 items.', success: true);
    await tester.pumpAndSettle();
    expect(find.text('Refresh results'), findsOneWidget);
    expect(find.text('Catalogue refreshed: 50000 items.'), findsOneWidget);
    expect(find.text('Downloaded and decoded'), findsOneWidget);
  });

  testWidgets('failed refresh stops active stages and shows the reason', (
    tester,
  ) async {
    final report = RefreshReport()..start();
    addTearDown(report.dispose);
    report.update(
      const RefreshUpdate('save', 'Save catalogue', 'Writing to device'),
    );
    report.finish('The device could not save the catalogue.', success: false);
    await tester.pumpWidget(
      MaterialApp(home: RefreshProgressDialog(report: report)),
    );
    expect(find.text('Stopped'), findsOneWidget);
    expect(
      find.text('The device could not save the catalogue.'),
      findsOneWidget,
    );
    expect(report.stages.values.single.finished, isNotNull);
  });

  for (final size in [const Size(960, 540), const Size(640, 360)]) {
    testWidgets('progress fits $size and can be reviewed with the remote', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final report = RefreshReport()..start();
      addTearDown(report.dispose);
      const labels = [
        'Download catalogue',
        'Sign in to provider',
        'Live categories',
        'Live channels',
        'Movie categories',
        'Movies',
        'TV categories',
        'TV series',
        'Save catalogue',
        'Update watched series',
        'Save episode updates',
      ];
      for (var i = 0; i < labels.length; i++) {
        report.update(
          RefreshUpdate(
            '$i',
            labels[i],
            i == 9 ? '24 / 32 series checked' : 'Downloaded and decoded',
            complete: i < 8,
          ),
        );
      }
      const fontPath = String.fromEnvironment('IPTV_SCREENSHOT_FONT');
      if (fontPath.isNotEmpty) {
        await tester.runAsync(() async {
          final font = FontLoader('UiReview')
            ..addFont(
              File(
                fontPath,
              ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
            );
          await font.load();
          final icons = FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
          await icons.load();
        });
      }
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark().copyWith(
              textTheme: ThemeData.dark().textTheme.apply(
                fontFamily: fontPath.isEmpty ? null : 'UiReview',
              ),
            ),
            home: RefreshProgressDialog(report: report),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final close = find.byKey(const Key('close-refresh-progress'));
      expect(tester.widget<TextButton>(close).autofocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus!.context, isNotNull);
      // Every stage can be reached even when it starts below the fold.
      final last = find.byKey(const ValueKey('refresh-stage-10'));
      final focus = find
          .descendant(of: last, matching: find.byType(Focus))
          .first;
      final node = Focus.of(
        tester.element(
          find.descendant(of: focus, matching: find.byType(Container)).first,
        ),
      );
      node.requestFocus();
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(scroll.position.pixels, greaterThan(0));
      expect(node.hasPrimaryFocus, isTrue);
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('IPTV_SCREENSHOT') && size.width == 960) {
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/refresh-progress.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      report.finish('Catalogue refreshed: 50000 items.', success: true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
