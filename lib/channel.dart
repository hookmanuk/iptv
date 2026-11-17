/// What a library entry is, and so how opening it behaves.
enum MediaKind {
  /// A live channel or a directly added stream.
  live,

  /// A film, or one episode of a series. Both play from a single URL.
  movie,

  /// A series: a folder of episodes fetched from the provider when opened,
  /// rather than something that plays on its own.
  series,

  /// A programme already broadcast, replayed from a live channel's archive.
  /// Plays from a single URL like a film, but belongs to the channel it went
  /// out on rather than to the catalogue: programmes are fetched when the
  /// channel's archive is opened, never stored in the library.
  ///
  /// It also names the Catch Up catalogue, which lists the live channels the
  /// provider keeps an archive for.
  catchup,
}

/// What the series catalogue is called throughout the app. Providers call it
/// "series"; on a television it reads as TV, which is what the switch, the
/// headings and the favourites filter all say.
const kindLabelTv = 'TV';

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

  /// How many days back the provider keeps this live channel's broadcasts,
  /// or null where it keeps none.
  int? get catchupDays {
    final days = int.tryParse(metadata['catchupDays'] ?? '');
    return days != null && days > 0 ? days : null;
  }

  /// The provider's id for a live channel with an archive, which is what its
  /// past programmes are asked for and replayed by. Kept apart from
  /// [streamId], which names a film to the provider's film lookups.
  String? get liveStreamId => metadata['liveStreamId'];

  /// True for a single episode of a series, which plays like a film but is
  /// listed, described and resumed as part of its series.
  bool get isEpisode => metadata['episode'] == 'true';

  /// True for a factual title, by the only evidence a catalogue gives: the
  /// category the provider filed it under, or the genre it named. The prefix
  /// covers the spellings providers use — documentary, documentaries,
  /// documentaire, documental — without matching anything else.
  bool get isDocumentary =>
      group.toLowerCase().contains('document') ||
      (metadata['genre']?.toLowerCase().contains('document') ?? false);

  /// True for a film the provider filed under Cinema Cams: a recording made
  /// in a cinema, too poor a copy to put forward as trending or recommended.
  bool get isCinemaCam => group.toLowerCase().contains('cinema cam');

  /// The provider's own score out of ten, when the catalogue carried one.
  /// Values a provider gives out of five are left alone: they are shown as
  /// they were supplied rather than being rescaled into a different scale.
  double? get rating {
    final value = double.tryParse(metadata['rating'] ?? '');
    return value != null && value > 0 ? value : null;
  }

  /// An episode's place in its series as `S01E02`, or null where the provider
  /// numbered neither. Episodes rarely carry artwork, so this stands in for a
  /// thumbnail as well as naming the episode.
  String? get episodeLabel {
    if (!isEpisode) return null;
    final season = int.tryParse(metadata['season'] ?? '');
    final number = int.tryParse(metadata['episodeNumber'] ?? '');
    if (season == null && number == null) return null;
    String pad(int? value) => (value ?? 0).toString().padLeft(2, '0');
    return 'S${pad(season)}E${pad(number)}';
  }

  /// A copy scored by [rating], for a catalogue that scores nothing itself.
  /// Kept out of storage: it belongs to whatever supplied it, not to the
  /// provider's own record of the title.
  Channel withRating(double rating) => Channel(
    name: name,
    url: url,
    group: group,
    logo: logo,
    headers: headers,
    kind: kind,
    seriesId: seriesId,
    streamId: streamId,
    metadata: {...metadata, 'rating': formatRating(rating)},
  );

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

/// Scores are shown to one decimal place throughout, so a column of them
/// lines up and a whole number reads as the score it is rather than as a
/// different kind of number from the one above it.
String formatRating(double rating) => rating.toStringAsFixed(1);

/// A playback clock as `12:34`, or `1:02:03` once an hour is in it. Minutes
/// keep their leading zero only when hours are shown, so a film's remaining
/// time does not read as a different kind of number from a short episode's.
String formatPlaybackTime(Duration value) {
  final total = value.isNegative ? Duration.zero : value;
  final hours = total.inHours;
  final minutes = total.inMinutes.remainder(60);
  final seconds = total.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours == 0
      ? '$minutes:$seconds'
      : '$hours:${minutes.toString().padLeft(2, '0')}:$seconds';
}

/// The same, for a score still in the text a provider supplied it as. Text
/// that is not a number is passed through untouched: panels occasionally
/// answer with a certificate such as `PG` under the same field.
String formatRatingText(String rating) {
  final parsed = double.tryParse(rating.trim());
  return parsed == null ? rating : formatRating(parsed);
}

const _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// A release date as `10 Jun 2026`.
///
/// Panels answer with anything from a bare `2026` to a full UTC timestamp.
/// Only something that parses as a date is reformatted; everything else is
/// shown as the provider wrote it, since it is likelier to be a year or a
/// wording than a date in a shape worth guessing at.
///
/// The parsed value's own fields are used rather than a local-time
/// conversion: a date stamped midnight UTC would otherwise slip back a day
/// for anyone west of it.
String formatReleaseDate(String released) {
  final parsed = DateTime.tryParse(released.trim());
  if (parsed == null) return released;
  final day = parsed.day.toString().padLeft(2, '0');
  return '$day ${_monthNames[parsed.month - 1]} ${parsed.year}';
}

/// The months as a card writes them, where September keeps its fourth letter:
/// `Sept` is how the month is usually shortened in running text, which a
/// card's caption reads as.
const _cardMonthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sept',
  'Oct',
  'Nov',
  'Dec',
];

/// A date for a card's caption, as `9th Sept`. The year is written as well
/// where it is not this one, so an episode from years back is not read as one
/// from this autumn.
///
/// The date's own fields are used rather than a local-time conversion, as
/// [formatReleaseDate] does and for the same reason: a date stamped midnight
/// UTC would otherwise slip back a day for anyone west of it.
String formatCardDate(DateTime date, {DateTime? now}) {
  final year = (now ?? DateTime.now()).year == date.year ? '' : ' ${date.year}';
  return '${date.day}${_ordinalSuffix(date.day)} '
      '${_cardMonthNames[date.month - 1]}$year';
}

/// `st`, `nd`, `rd` or `th` for [day] — the teens all take `th`, whatever
/// digit they end on.
String _ordinalSuffix(int day) => switch (day) {
  >= 11 && <= 13 => 'th',
  _ => switch (day % 10) {
    1 => 'st',
    2 => 'nd',
    3 => 'rd',
    _ => 'th',
  },
};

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
