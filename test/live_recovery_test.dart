import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/live_recovery.dart';

void main() {
  testWidgets('tries play before reconnecting a frozen live stream', (
    tester,
  ) async {
    var plays = 0;
    var reconnects = 0;
    final recovery = LiveRecovery(
      play: () async {
        plays++;
      },
      reconnect: () async {
        reconnects++;
      },
    );
    recovery.start();
    recovery.progress();
    await tester.pump(const Duration(seconds: 5));
    expect(plays, 1);
    expect(reconnects, 0);
    await tester.pump(const Duration(seconds: 15));
    expect(reconnects, 1);
    recovery.stop();
  });

  testWidgets('progress after Play cancels the pending reconnect', (
    tester,
  ) async {
    var reconnects = 0;
    final recovery = LiveRecovery(
      play: () async {},
      reconnect: () async {
        reconnects++;
      },
    );
    recovery.start();
    recovery.progress();
    await tester.pump(const Duration(seconds: 5));
    for (var i = 0; i < 25; i++) {
      recovery.progress();
      await tester.pump(const Duration(seconds: 1));
    }
    expect(reconnects, 0);
    recovery.stop();
  });

  testWidgets('pause or disposal cancels recovery despite late events', (
    tester,
  ) async {
    var calls = 0;
    final recovery = LiveRecovery(
      play: () async {
        calls++;
      },
      reconnect: () async {
        calls++;
      },
    );
    recovery.start();
    recovery.stalled();
    recovery.stop();
    recovery.progress();
    recovery.stalled();
    await tester.pump(const Duration(seconds: 30));
    expect(calls, 0);
  });

  testWidgets('startup is left alone until progress or a stall is observed', (
    tester,
  ) async {
    var calls = 0;
    final recovery = LiveRecovery(
      play: () async {
        calls++;
      },
      reconnect: () async {
        calls++;
      },
    );
    recovery.start();
    await tester.pump(const Duration(seconds: 30));
    expect(calls, 0);
    recovery.stop();
  });

  testWidgets(
    'a failed Play still reconnects and repeated stalls do not delay it',
    (tester) async {
      var reconnects = 0;
      final recovery = LiveRecovery(
        play: () async {
          throw StateError('disconnected');
        },
        reconnect: () async {
          reconnects++;
        },
      );
      recovery.start();
      recovery.stalled();
      for (var i = 0; i < 20; i++) {
        recovery.stalled();
        await tester.pump(const Duration(seconds: 1));
      }
      expect(reconnects, 1);
      recovery.stop();
    },
  );

  testWidgets('does not overlap recovery operations', (tester) async {
    final pending = Completer<void>();
    var reconnects = 0;
    final recovery = LiveRecovery(
      play: () => pending.future,
      reconnect: () async {
        reconnects++;
      },
    );
    recovery.start();
    recovery.stalled();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 15));
    expect(reconnects, 0);
      pending.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(reconnects, 1);
      recovery.stop();
  });
}
