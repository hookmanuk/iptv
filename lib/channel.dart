/// What a library entry is, and so how opening it behaves.
enum MediaKind {
  /// A live channel or a directly added stream.
  live,

  /// A film, or one episode of a series. Both play from a single URL.
  movie,

  /// A series: a folder of episodes fetched from the provider when opened,
  /// rather than something that plays on its own.
  series,
}

class Channel {
  const Channel({
    required this.name,
    required this.url,
    this.group = 'General',
    this.logo,
    this.headers = const {},
    this.kind = MediaKind.live,
    this.seriesId,
    this.streamId,
    this.metadata = const {},
  });

  final String name;

  /// The stream to play. For [MediaKind.series] this is not playable; it
  /// identifies the series for storage and favourites.
  final String url;
  final String group;
  final String? logo;
  final Map<String, String> headers;
  final MediaKind kind;

  /// The provider's series id, set only for [MediaKind.series].
  final String? seriesId;

  /// The provider's stream id, set for films so their details can be looked
  /// up. Null for M3U channels and for libraries saved before this existed.
  final String? streamId;

  /// Provider facts already supplied with a catalogue/episode response.
  final Map<String, String> metadata;

  bool get playable => kind != MediaKind.series;

  /// What the provider said this runs at, when the catalogue supplied it.
  /// Used to match the display's refresh rate without reading the stream.
  double? get frameRate => double.tryParse(metadata['fps'] ?? '');

  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    'group': group,
    'logo': logo,
    'headers': headers,
    'kind': kind.name,
    'seriesId': seriesId,
    'streamId': streamId,
    'metadata': metadata,
  };

  factory Channel.fromJson(Map<String, dynamic> json) => Channel(
    name: json['name'] as String,
    url: json['url'] as String,
    group: json['group'] as String? ?? 'General',
    logo: json['logo'] as String?,
    headers: Map<String, String>.from(json['headers'] as Map? ?? {}),
    // Libraries saved before movies and series existed hold live channels.
    kind: MediaKind.values.asNameMap()[json['kind']] ?? MediaKind.live,
    seriesId: json['seriesId'] as String?,
    streamId: json['streamId'] as String?,
    metadata: Map<String, String>.from(json['metadata'] as Map? ?? {}),
  );
}

Uri? networkUri(String value, {Uri? base}) {
  final parsed = Uri.tryParse(value.trim());
  if (parsed == null) return null;
  final uri = base == null ? parsed : base.resolveUri(parsed);
  return (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty
      ? uri
      : null;
}

/// Parses extended M3U channel lists, preserving commas inside quoted metadata.
List<Channel> parseM3u(String text, {Uri? base}) {
  final normalized = text.replaceAll('\uFEFF', '').trim();
  if (!normalized.startsWith('#EXTM3U') &&
      !normalized
          .split(RegExp(r'\r?\n'))
          .any((line) => networkUri(line) != null)) {
    throw const FormatException('This response is not an M3U playlist.');
  }
  if (text.contains('#EXT-X-TARGETDURATION:') ||
      text.contains('#EXT-X-STREAM-INF:')) {
    throw const FormatException(
      'This is an HLS stream. Use Open stream instead.',
    );
  }
  final channels = <Channel>[];
  final seen = <String>{};
  var name = '';
  var group = 'General';
  String? logo;
  var headers = <String, String>{};
  for (final raw in text.replaceAll('\uFEFF', '').split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF:')) {
      name = '';
      group = 'General';
      logo = null;
      headers = {};
      final attributes = <String, String>{};
      for (final match in RegExp(r'([\w-]+)="([^"]*)"').allMatches(line)) {
        attributes[match[1]!] = match[2]!;
      }
      var quoted = false;
      for (var i = 8; i < line.length; i++) {
        if (line[i] == '"') quoted = !quoted;
        if (line[i] == ',' && !quoted) {
          name = line.substring(i + 1).trim();
          break;
        }
      }
      if (name.isEmpty) name = attributes['tvg-name'] ?? '';
      group = attributes['group-title']?.trim() ?? 'General';
      if (group.isEmpty) group = 'General';
      final logoValue = attributes['tvg-logo']?.trim() ?? '';
      logo = logoValue.isEmpty
          ? null
          : networkUri(logoValue, base: base)?.toString();
    } else if (line.startsWith('#EXTGRP:')) {
      group = line.substring(8).trim();
      if (group.isEmpty) group = 'General';
    } else if (line.startsWith('#EXTVLCOPT:http-user-agent=')) {
      headers['User-Agent'] = line.substring(
        '#EXTVLCOPT:http-user-agent='.length,
      );
    } else if (line.startsWith('#EXTVLCOPT:http-referrer=')) {
      headers['Referer'] = line.substring('#EXTVLCOPT:http-referrer='.length);
    } else if (!line.startsWith('#')) {
      final uri = networkUri(line, base: base);
      if (uri != null && seen.add(uri.toString())) {
        channels.add(
          Channel(
            name: name.isEmpty ? 'Channel ${channels.length + 1}' : name,
            url: uri.toString(),
            group: group,
            logo: logo,
            headers: Map.of(headers),
          ),
        );
      }
      name = '';
      group = 'General';
      logo = null;
      headers = {};
    }
  }
  if (channels.isEmpty) {
    throw const FormatException(
      'No HTTP or HTTPS channels found in this playlist.',
    );
  }
  return channels;
}
