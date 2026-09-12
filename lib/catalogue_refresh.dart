import 'dart:isolate';

import 'package:http/http.dart' as http;

import 'channel.dart';
import 'xtream_api.dart';
import 'refresh_progress.dart';

class SeriesRefreshResult {
  const SeriesRefreshResult(this.episodes, {required this.failed});

  final Map<String, List<Channel>> episodes;
  final int failed;
}

/// Four workers keep the provider load bounded. A finished request immediately
/// takes the next series, without waiting for the slowest member of a batch.
/// One HTTP client reuses connections across every series in this refresh.
Future<SeriesRefreshResult> refreshSeriesEpisodes(
  XtreamAccount account,
  List<Channel> series, {
  SeriesLoader? loader,
  RefreshProgressCallback? onProgress,
}) {
  if (series.isEmpty) {
    return Future.value(const SeriesRefreshResult({}, failed: 0));
  }
  if (loader != null) {
    return _fetchSeries(
      account,
      series,
      loader: loader,
      onProgress: onProgress,
    );
  }
  return runRefreshWorker(_seriesWorker, (account, series), onProgress);
}

Future<SeriesRefreshResult> _seriesWorker(
  ((XtreamAccount, List<Channel>), SendPort?) input,
) => _fetchSeries(
  input.$1.$1,
  input.$1.$2,
  onProgress: (event) => input.$2?.send(event),
);

Future<SeriesRefreshResult> _fetchSeries(
  XtreamAccount account,
  List<Channel> series, {
  SeriesLoader? loader,
  RefreshProgressCallback? onProgress,
}) async {
  final client = loader == null ? http.Client() : null;
  final load = loader ?? XtreamApi(client!).seriesEpisodes;
  final results = <String, List<Channel>>{};
  var next = 0;
  var failed = 0;
  var completed = 0;
  void report() => onProgress?.call(
    RefreshUpdate(
      'episodes',
      'Update watched series',
      '$completed / ${series.length} series checked'
          '${failed > 0 ? ' ($failed unavailable)' : ''}',
      complete: completed == series.length,
    ),
  );
  report();
  Future<void> worker() async {
    while (next < series.length) {
      final item = series[next++];
      try {
        final episodes = await load(account, item.seriesId!);
        if (episodes.isNotEmpty) {
          results[item.url] = episodes;
        } else {
          failed++;
        }
      } catch (_) {
        // Leave the saved episode list intact on individual provider failures.
        failed++;
      } finally {
        completed++;
        report();
      }
    }
  }

  try {
    await Future.wait([
      for (var i = 0; i < 4 && i < series.length; i++) worker(),
    ]);
    // Completion order must not change which remembered series survive the cap.
    return SeriesRefreshResult({
      for (final item in series) item.url: ?results[item.url],
    }, failed: failed);
  } finally {
    client?.close();
  }
}
