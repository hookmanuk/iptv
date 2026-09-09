import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Artwork kept on disk between runs.
///
/// Channel logos and posters come from the provider and from TMDB, and both
/// hand back the same picture every time. Flutter's own image cache only
/// lasts as long as the app does, so without this a television downloads the
/// whole home screen again on every start, over a connection that is usually
/// the slowest thing about it.
///
/// A file is named for a hash of its URL rather than for the URL itself:
/// poster URLs are longer than a file name may be, and carry characters a
/// file system will not take.
abstract final class ArtworkCache {
  /// How much artwork is kept. Enough for a large catalogue's posters, and
  /// small enough to sit unnoticed on a set-top box.
  static const maxBytes = 200 * 1024 * 1024;

  /// Where the files live, worked out once. Null once it is known that there
  /// is nowhere to put them — a platform without the plugin, or a directory
  /// that cannot be made — so that every image after the first stops asking.
  static Future<Directory?>? _directory;

  /// Replaces the store the cache reads and writes, for tests. Passing null
  /// puts the real one back.
  @visibleForTesting
  static set directoryForTesting(Directory? directory) {
    _directory = directory == null ? null : Future.value(directory);
  }

  static Future<Directory?> _open() => _directory ??= () async {
    try {
      final support = await getApplicationSupportDirectory();
      final directory = Directory('${support.path}/artwork');
      if (!directory.existsSync()) await directory.create(recursive: true);
      return directory;
    } on Object {
      // No plugin, no permission, no disk: the artwork still shows, it is
      // just fetched again next time.
      return null;
    }
  }();

  /// The file [url] is kept in. Named for a hash of the URL and its length,
  /// which two different URLs are vanishingly unlikely to agree on.
  static String fileNameFor(String url) {
    // FNV-1a, 64 bits, which is enough to tell a catalogue's worth of URLs
    // apart and needs no dependency to compute.
    var hash = 0xcbf29ce484222325;
    for (final unit in url.codeUnits) {
      hash = (hash ^ unit) * 0x100000001b3;
      hash &= 0xFFFFFFFFFFFFFFFF;
    }
    return '${hash.toRadixString(16)}-${url.length}';
  }

  /// The artwork already held for [url], or null where none is.
  static Future<Uint8List?> read(String url) async {
    final directory = await _open();
    if (directory == null) return null;
    try {
      final file = File('${directory.path}/${fileNameFor(url)}');
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } on Object {
      return null;
    }
  }

  /// Keeps [bytes] as the artwork for [url]. Failing to write is not worth
  /// reporting: the picture is already on screen.
  static Future<void> write(String url, Uint8List bytes) async {
    final directory = await _open();
    if (directory == null) return;
    try {
      // Written beside the real name and moved into place, so a run that is
      // cut short cannot leave half a picture to be read back as a whole one.
      final path = '${directory.path}/${fileNameFor(url)}';
      final partial = File('$path.part');
      await partial.writeAsBytes(bytes, flush: true);
      await partial.rename(path);
    } on Object {
      // Nothing to do about it.
    }
  }

  /// Drops the oldest artwork until what is left fits in [maxBytes]. Called
  /// once as the app comes up: the cache only grows while it runs, and a
  /// television is restarted often enough for that to be the moment.
  static Future<void> prune() async {
    final directory = await _open();
    if (directory == null) return;
    try {
      final files = <(DateTime, int, File)>[];
      var total = 0;
      await for (final entry in directory.list()) {
        if (entry is! File) continue;
        final stat = await entry.stat();
        total += stat.size;
        files.add((stat.modified, stat.size, entry));
      }
      if (total <= maxBytes) return;
      files.sort((a, b) => a.$1.compareTo(b.$1));
      for (final (_, size, file) in files) {
        if (total <= maxBytes) return;
        await file.delete();
        total -= size;
      }
    } on Object {
      // A cache that cannot be pruned is still a cache.
    }
  }
}

/// A picture fetched once and then read from disk.
///
/// Stands in for [NetworkImage], which holds what it downloads only for as
/// long as the app is running.
@immutable
class CachedArtwork extends ImageProvider<CachedArtwork> {
  const CachedArtwork(this.url, {this.scale = 1.0});

  final String url;
  final double scale;

  /// The client the artwork is fetched with. Replaceable so tests can answer
  /// without a network.
  static http.Client client = http.Client();

  @override
  Future<CachedArtwork> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CachedArtwork>(this);

  @override
  ImageStreamCompleter loadImage(
    CachedArtwork key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(key, decode),
    scale: key.scale,
    debugLabel: key.url,
    informationCollector: () => [ErrorDescription('Artwork: ${key.url}')],
  );

  Future<ui.Codec> _load(CachedArtwork key, ImageDecoderCallback decode) async {
    final cached = await ArtworkCache.read(key.url);
    if (cached != null) {
      try {
        return await decode(await ui.ImmutableBuffer.fromUint8List(cached));
      } on Object {
        // Something unreadable was kept: fetch it again rather than showing
        // the fallback icon for good.
      }
    }
    final response = await client.get(Uri.parse(key.url));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw NetworkImageLoadException(
        statusCode: response.statusCode,
        uri: Uri.parse(key.url),
      );
    }
    final bytes = response.bodyBytes;
    unawaited(ArtworkCache.write(key.url, bytes));
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is CachedArtwork && other.url == url && other.scale == scale;

  @override
  int get hashCode => Object.hash(url, scale);

  @override
  String toString() => 'CachedArtwork("$url", scale: $scale)';
}

/// Artwork from the network, kept on disk between runs.
///
/// The same call [Image.network] takes, so that every picture in the app is
/// fetched the once whichever screen it is on.
class Artwork extends StatelessWidget {
  const Artwork(this.url, {super.key, this.fit, required this.errorBuilder});

  final String url;
  final BoxFit? fit;
  final ImageErrorWidgetBuilder errorBuilder;

  @override
  Widget build(BuildContext context) =>
      Image(image: CachedArtwork(url), fit: fit, errorBuilder: errorBuilder);
}
