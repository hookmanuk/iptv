import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/live_recovery.dart';

void main() {
  testWidgets('tries play before reconnecting a stalled live stream', (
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
    recovery.stalled();
    await tester.pump(const Duration(seconds: 5));
    expect(plays, 1);
    expect(reconnects, 0);
    await tester.pump(const Duration(seconds: 15));
    expect(reconnects, 1);
    recovery.stop();
  });

  testWidgets('playing again ends recovery instead of restarting the stream', (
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
    // A pause and resume: the stream rebuffers, then runs.
    recovery.stalled();
    await tester.pump(const Duration(seconds: 1));
    recovery.playing();
    await tester.pump(const Duration(minutes: 5));
    expect(plays, 0);
    expect(reconnects, 0);
    recovery.stop();
  });

  testWidgets('a stream reporting no timestamps is left alone once playing', (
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
    recovery.playing();
    await tester.pump(const Duration(minutes: 10));
    expect(calls, 0);
    recovery.stop();
  });

  testWidgets('frozen timestamps still bring the stream back', (tester) async {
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
    // Fifteen seconds of the same timestamp counts as frozen, and recovery
    // runs from there.
    await tester.pump(const Duration(seconds: 15));
    expect(plays, 0);
    await tester.pump(const Duration(seconds: 5));
    expect(plays, 1);
    await tester.pump(const Duration(seconds: 15));
    expect(reconnects, 1);
    recovery.stop();
  });

  testWidgets('progress keeps the stream running untouched', (tester) async {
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
    for (var i = 0; i < 60; i++) {
      recovery.progress();
      await tester.pump(const Duration(seconds: 1));
    }
    expect(calls, 0);
    recovery.stop();
  });

  testWidgets('one stall reopens the stream once, not on a loop', (
    tester,
  ) async {
    var reconnects = 0;
    // The cooldown is measured against the wall clock, so the test moves it
    // along with the pumps.
    var now = DateTime(2026);
    final recovery = LiveRecovery(
      play: () async {},
      reconnect: () async {
        reconnects++;
      },
      clock: () => now,
    );
    Future<void> elapse(Duration by) async {
      now = now.add(by);
      await tester.pump(by);
    }

    recovery.start();
    recovery.stalled();
    await elapse(const Duration(seconds: 20));
    expect(reconnects, 1);
    // The reopened stream keeps stalling; the cooldown holds the next
    // reopening back rather than restarting every twenty seconds.
    for (var i = 0; i < 60; i++) {
      recovery.stalled();
      await elapse(const Duration(seconds: 1));
    }
    expect(reconnects, 1);
    await elapse(const Duration(seconds: 31));
    expect(reconnects, 2);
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
