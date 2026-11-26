/// Names for what a viewer records against a stream — progress, favourites,
/// subtitle choices — that hold across devices and across a change of server
/// or password.
///
/// Locally everything is recorded by stream URL, and an Xtream URL carries
/// the server, the username and the password: `host/movie/<user>/<pass>/1.mkv`.
/// Synced under the URL, a record would be lost the day the provider moved
/// host or the password changed, and it would carry the password with it. The
/// provider's own id for the stream is the part that stays put.
///
/// | URL                                         | Key                    |
/// | ------------------------------------------- | ---------------------- |
/// | `live/<user>/<pass>/<id>.<ext>`             | `live:<id>`            |
/// | `movie/<user>/<pass>/<id>.<ext>`            | `movie:<id>`           |
/// | `series/<user>/<pass>/<id>`                 | `series:<id>`          |
/// | `series/<user>/<pass>/<id>.<ext>`           | `episode:<id>`         |
/// | `timeshift/<user>/<pass>/<min>/<start>/<id>.<ext>` | `catchup:<id>:<start>` |
///
/// A series is not playable and its URL has no extension; an episode is
/// played, and has one. A catch-up programme is named by its channel and when
/// it went out, not by its length, which the provider may round differently
/// another day. Keys are opaque: nothing splits one back into its parts.
library;

final _id = RegExp(r'^\d+$');
final _file = RegExp(r'^(\d+)\.[A-Za-z0-9]{1,5}$');

/// The portable key for [url], a stream of [username]'s Xtream account, or
/// null for anything else. M3U channels and directly added streams carry no
/// provider id to be named by, and so are never synced.
///
/// Only the username is matched, not the server or the password, so a stream
/// recorded before either of those changed still has the same key.
String? portableKey(String url, String username) {
  final uri = Uri.tryParse(url);
  if (uri == null || username.isEmpty) return null;
  // Decoded, so an `@` in the username matches however the URL escaped it.
  final segments = uri.pathSegments;
  for (var index = 0; index + 3 < segments.length; index++) {
    if (segments[index + 1] != username) continue;
    final rest = segments.sublist(index + 3);
    final key = switch ((segments[index], rest)) {
      ('live', [final file]) => _prefixed('live', _file.firstMatch(file)),
      ('movie', [final file]) => _prefixed('movie', _file.firstMatch(file)),
      ('series', [final id]) when _id.hasMatch(id) => 'series:$id',
      ('series', [final file]) => _prefixed('episode', _file.firstMatch(file)),
      ('timeshift', [_, final start, final file]) when start.isNotEmpty =>
        _prefixed('catchup', _file.firstMatch(file), ':$start'),
      _ => null,
    };
    if (key != null) return key;
  }
  return null;
}

String? _prefixed(String kind, RegExpMatch? file, [String suffix = '']) =>
    file == null ? null : '$kind:${file[1]}$suffix';
