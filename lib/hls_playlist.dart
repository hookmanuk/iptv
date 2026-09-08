/// An HLS master playlist may declare what its variants run at, which is the
/// one place a live stream states its frame rate in plain text. Reading it
/// costs a few kilobytes rather than a second connection to the video itself.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Whether [url] looks like a playlist worth asking for.
bool isHlsUrl(String url) {
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
  return path.endsWith('.m3u8') || path.endsWith('.m3u');
}

final _frameRate = RegExp(r'FRAME-RATE=(\d+(?:\.\d+)?)');

/// The frame rate a master playlist declares, or null when it declares none.
///
/// A playlist may offer variants at different rates; the highest is taken,
/// since that is the one a player on a fast connection will settle on.
double? hlsFrameRate(String playlist) {
  double? best;
  for (final rawLine in LineSplitter.split(playlist)) {
    final line = rawLine.trim();
    if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
    for (final match in _frameRate.allMatches(line)) {
      final value = double.tryParse(match.group(1)!);
      if (value == null || value <= 1 || value > 480) continue;
      if (best == null || value > best) best = value;
    }
  }
  return best;
}

/// Fetches the playlist at [url] and reads the frame rate out of it. Returns
/// null for anything that is not a playlist, cannot be fetched, or says
/// nothing about its frame rate.
Future<double?> fetchHlsFrameRate(
  http.Client client,
  String url,
  Map<String, String> headers, {
  Duration timeout = const Duration(seconds: 8),
  int maxBytes = 512 * 1024,
}) async {
  if (!isHlsUrl(url)) return null;
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  try {
    final response = await client
        .send(http.Request('GET', uri)..headers.addAll(headers))
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      bytes.addAll(chunk);
      // A master playlist is small; anything larger is a media playlist full
      // of segments, which carries no frame rate anyway.
      if (bytes.length > maxBytes) break;
    }
    return hlsFrameRate(utf8.decode(bytes, allowMalformed: true));
  } catch (_) {
    // Nothing here is worth interrupting playback for.
    return null;
  }
}
