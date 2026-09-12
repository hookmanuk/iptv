import 'dart:async';
import 'dart:isolate';

/// Only human-readable stage labels and aggregate counts cross into the UI.
/// URLs, credentials and raw provider exceptions never belong in this stream.
class RefreshUpdate {
  const RefreshUpdate(
    this.id,
    this.label,
    this.detail, {
    this.complete = false,
    this.failed = false,
  });

  final String id;
  final String label;
  final String detail;
  final bool complete;
  final bool failed;
}

typedef RefreshProgressCallback = void Function(RefreshUpdate update);

/// Stream small progress events while the final result is transferred directly
/// from the worker isolate. Keep the UI callback out of the worker's closure.
Future<T> runRefreshWorker<T, M>(
  Future<T> Function((M, SendPort?)) worker,
  M message,
  RefreshProgressCallback? onProgress,
) async {
  final receive = onProgress == null ? null : ReceivePort();
  final drained = Completer<void>();
  final subscription = receive?.listen((event) {
    if (event is RefreshUpdate) onProgress!(event);
    if (event == null && !drained.isCompleted) drained.complete();
  });
  try {
    final result = await _runWorker(worker, message, receive?.sendPort);
    if (receive != null) await drained.future;
    return result;
  } finally {
    await subscription?.cancel();
    receive?.close();
  }
}

Future<T> _runWorker<T, M>(
  Future<T> Function((M, SendPort?)) worker,
  M message,
  SendPort? sendPort,
) => Isolate.run(() async {
  try {
    return await worker((message, sendPort));
  } finally {
    sendPort?.send(null);
  }
});
