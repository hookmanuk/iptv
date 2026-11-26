import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'channel.dart';
import 'refresh_progress.dart';

class XtreamException implements Exception {
  const XtreamException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The provider login, kept so that a series can be expanded into episodes
/// long after the import that listed it.
class XtreamAccount {
  const XtreamAccount({
    required this.server,
    required this.username,
    required this.password,
  });

  /// A normalised server root, as produced by [xtreamServerUri].
  final String server;
  final String username;
  final String password;

  Uri get base => Uri.parse(server);

  Map<String, dynamic> toJson() => {
    'server': server,
    'username': username,
    'password': password,
  };

  static XtreamAccount? fromJson(Map<String, dynamic> json) {
    final server = json['server'] as String?;
    final username = json['username'] as String?;
    final password = json['password'] as String?;
    if (server == null || username == null || password == null) return null;
    if (networkUri(server) == null) return null;
    return XtreamAccount(
      server: server,
      username: username,
      password: password,
    );
  }
}

class XtreamImport {
  const XtreamImport({
    required this.channels,
    required this.sourceName,
    this.account,
    this.requestMilliseconds = const {},
  });
  final List<Channel> channels;
  final String sourceName;
  final Map<String, int> requestMilliseconds;

  /// Absent when a test or caller supplies channels without a live login.
  final XtreamAccount? account;

  int countOf(MediaKind kind) =>
      channels.where((channel) => channel.kind == kind).length;
}

typedef XtreamLoader =
    Future<XtreamImport> Function({
      required String server,
      required String username,
      required String password,
    });

/// Re-reads a provider's catalogue with a login already stored. Replaceable
/// for tests, which have no provider to ask.
typedef CatalogueRefresher =
    Future<XtreamImport> Function(XtreamAccount account);

/// Fetches a catalogue on a background isolate.
///
/// A large provider answers with several megabytes of JSON and tens of
/// thousands of channels; decoding and building those on the interface
/// isolate stalls it for long enough to be seen. Sign-in stays on the main
/// isolate, where the dialog is waiting on it anyway — this is for the
/// refreshes that happen behind whatever the viewer is doing.
Future<XtreamImport> refreshCatalogue(
  XtreamAccount account, {
  RefreshProgressCallback? onProgress,
}) => runRefreshWorker(_refreshCatalogueWorker, account, onProgress);

Future<XtreamImport> _refreshCatalogueWorker(
  (XtreamAccount, SendPort?) input,
) async {
  final (account, progress) = input;
  final client = http.Client();
  try {
    return await XtreamApi(
      client,
      onProgress: (event) => progress?.send(event),
    ).importCatalogue(
      server: account.server,
      username: account.username,
      password: account.password,
    );
  } finally {
    client.close();
  }
}

/// Expands one series into its playable episodes.
typedef SeriesLoader =
    Future<List<Channel>> Function(XtreamAccount account, String seriesId);

/// Lists the programmes a live channel's archive can replay, newest first.
typedef CatchupLoader =
    Future<List<Channel>> Function(XtreamAccount account, Channel channel);

/// Fetches the provider's description of a film or series.
typedef InfoLoader =
    Future<MediaInfo> Function(XtreamAccount account, Channel channel);

/// Settles the score to show from the two scales panels report.
///
/// Some name it out of ten, some only out of five under `rating_5based`, and
/// many carry both. The five-point value is doubled so one scale is shown
/// throughout, and it wins whenever the ten-point one has been rounded to a
/// whole number — `get_series` typically does exactly that, so 4.35 out of
/// five is a truer 8.7 than a bare 8. A score outside the scale is dropped
/// rather than shown as something it is not.
String? pickRating({String? tenPoint, String? fivePoint}) {
  double? parse(String? value) {
    final parsed = double.tryParse(value?.trim() ?? '');
    return parsed != null && parsed > 0 ? parsed : null;
  }

  final ten = parse(tenPoint);
  final five = parse(fivePoint);
  final chosen = five != null && (ten == null || ten == ten.roundToDouble())
      ? five * 2
      : ten;
  if (chosen == null || chosen > 10) return null;
  // Rounded, because doubling a five-point score can otherwise land on
  // something like 7.400000000000001.
  return ((chosen * 10).round() / 10).toString();
}

/// What a provider says about a film or series. Every field is optional:
/// panels vary widely in what they fill in.
class MediaInfo {
  const MediaInfo({
    this.plot,
    this.genre,
    this.cast,
    this.director,
    this.released,
    this.rating,
    this.certificate,
    this.duration,
    this.cover,
    this.backdrop,
  });

  final String? plot;
  final String? genre;
  final String? cast;
  final String? director;
  final String? released;
  final String? rating;

  /// The age certificate the provider supplied, where its panel carries one.
  final String? certificate;
  final String? duration;
  final String? cover;

  /// A wide promotional still supplied by some panels. Unlike [cover], this
  /// is intended for a landscape surface such as the focused home card.
  final String? backdrop;

  bool get isEmpty =>
      plot == null &&
      genre == null &&
      cast == null &&
      director == null &&
      released == null &&
      rating == null &&
      certificate == null &&
      duration == null &&
      cover == null &&
      backdrop == null;

  /// Fills anything this reply left out from [other], so a detail a catalogue
  /// row already carried is not lost to a thinner per-title lookup.
  MediaInfo withFallback(MediaInfo? other) => other == null
      ? this
      : MediaInfo(
          plot: plot ?? other.plot,
          genre: genre ?? other.genre,
          cast: cast ?? other.cast,
          director: director ?? other.director,
          released: released ?? other.released,
          rating: rating ?? other.rating,
          certificate: certificate ?? other.certificate,
          duration: duration ?? other.duration,
          cover: cover ?? other.cover,
          backdrop: backdrop ?? other.backdrop,
        );

  /// Reads the assorted key spellings different panels use.
  static MediaInfo fromJson(Object? value, {Uri? base}) {
    if (value is! Map) return const MediaInfo();
    String? read(List<String> keys) {
      for (final key in keys) {
        final raw = value[key];
        if (raw == null) continue;
        // Some panels return lists for cast and genre.
        final text = raw is List ? raw.join(', ') : raw.toString();
        final trimmed = text.trim();
        if (trimmed.isNotEmpty && trimmed != '0' && trimmed != 'null') {
          return trimmed;
        }
      }
      return null;
    }

    String? readUrl(List<String> keys) {
      for (final key in keys) {
        final raw = value[key];
        final candidate = raw is List
            ? raw.cast<Object?>().firstWhere(
                (entry) => entry?.toString().trim().isNotEmpty ?? false,
                orElse: () => null,
              )
            : raw;
        final text = candidate?.toString().trim() ?? '';
        if (text.isNotEmpty && text != '0' && text != 'null') return text;
      }
      return null;
    }

    final cover = read(['movie_image', 'cover_big', 'cover']);
    final backdrop = readUrl(['backdrop_path', 'backdrop', 'backdrops']);
    return MediaInfo(
      plot: read(['plot', 'description', 'overview']),
      genre: read(['genre', 'genres']),
      cast: read(['cast', 'actors']),
      director: read(['director']),
      released: read([
        'releasedate',
        'releaseDate',
        'release_date',
        'year',
        'air_date',
      ]),
      rating: pickRating(
        tenPoint: read(['rating', 'vote_average']),
        fivePoint: read(['rating_5based']),
      ),
      certificate: read([
        'certificate',
        'certification',
        'mpaa_rating',
        'rating_mpaa',
        'censor_rating',
        'age',
      ]),
      duration: read(['duration', 'episode_run_time', 'runtime']),
      cover: cover == null ? null : networkUri(cover, base: base)?.toString(),
      backdrop: backdrop == null
          ? null
          : networkUri(backdrop, base: base)?.toString(),
    );
  }
}

/// Reads the frame rate out of a provider's own ffprobe data, which panels
/// give as `50`, `50.00` or `50/1`. Returns null for the `0/0` that ffprobe
/// writes when it could not work one out.
double? providerFrameRate(Object? info) {
  if (info is! Map) return null;
  final video = info['video'];
  if (video is! Map) return null;
  for (final key in const ['avg_frame_rate', 'r_frame_rate', 'frame_rate']) {
    final raw = video[key]?.toString().trim();
    if (raw == null || raw.isEmpty) continue;
    final parts = raw.split('/');
    final value = parts.length == 2
        ? (double.tryParse(parts.first) ?? 0) /
              (double.tryParse(parts.last) ?? 0)
        : double.tryParse(raw);
    if (value != null && value.isFinite && value > 1 && value <= 480) {
      return value;
    }
  }
  return null;
}

/// Where [account]'s streams in [folder] are played from: the server root,
/// then `<folder>/<username>/<password>/`. A stream's URL is this followed by
/// its file. Synced records are turned back into URLs by the same rule, so
/// they match the catalogue's to the character.
String xtreamStreamRoot(XtreamAccount account, String folder, {Uri? base}) {
  final root = base ?? account.base;
  return root
      .replace(
        pathSegments: [
          ...root.pathSegments.where((part) => part.isNotEmpty),
          folder,
          account.username,
          account.password,
          '',
        ],
      )
      .toString();
}

/// Accept a server root or an API URL, without retaining pasted query secrets.
Uri xtreamServerUri(String value) {
  final uri = networkUri(value);
  if (uri == null || uri.userInfo.isNotEmpty) {
    throw const XtreamException(
      'Enter an HTTP or HTTPS server URL, including its port if required.',
    );
  }
  final segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  if (segments.isNotEmpty &&
      const [
        'player_api.php',
        'get.php',
        'xmltv.php',
      ].contains(segments.last.toLowerCase())) {
    segments.removeLast();
  }
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    pathSegments: ['', ...segments, ''],
  );
}

class XtreamApi {
  XtreamApi(
    this.client, {
    this.timeout = const Duration(seconds: 30),
    this.maxResponseBytes = 50 * 1024 * 1024,
    this.onProgress,
  });
  final http.Client client;
  final Duration timeout;
  final int maxResponseBytes;
  final RefreshProgressCallback? onProgress;
  final Map<String, int> _requestMilliseconds = {};
  final Map<String, Uri> _serverRoots = {};
  final Map<(String, String, String, String), String> _streamRoots = {};

  Uri _base(XtreamAccount account) =>
      _serverRoots.putIfAbsent(account.server, () => account.base);

  /// Container extensions are pasted into a URL path, so only plain
  /// alphanumeric suffixes from the provider are trusted.
  static final _extensionPattern = RegExp(r'^[A-Za-z0-9]{1,5}$');
  static final _idPattern = RegExp(r'^\d+$');

  List<String> _prefix(Uri base) =>
      base.pathSegments.where((part) => part.isNotEmpty).toList();

  Uri _apiUri(
    XtreamAccount account, [
    String? action,
    Map<String, String> extra = const {},
  ]) {
    final base = _base(account);
    return base.replace(
      pathSegments: [..._prefix(base), 'player_api.php'],
      queryParameters: {
        'username': account.username,
        'password': account.password,
        'action': ?action,
        ...extra,
      },
    );
  }

  String _streamUrl(XtreamAccount account, String folder, String file) {
    final key = (account.server, account.username, account.password, folder);
    final root = _streamRoots.putIfAbsent(
      key,
      () => xtreamStreamRoot(account, folder, base: _base(account)),
    );
    // IDs and extensions are validated before reaching here. Encode the server
    // path and credentials once per section, instead of once per channel.
    return '$root$file';
  }

  /// Signs in, then imports live channels, movies and series in one pass.
  ///
  /// Live channels decide whether the login succeeded. Movies and series are
  /// optional: a provider that offers neither, or errors on those endpoints,
  /// still yields a usable live import.
  Future<XtreamImport> importCatalogue({
    required String server,
    required String username,
    required String password,
  }) async {
    final base = xtreamServerUri(server);
    _requestMilliseconds.clear();
    final user = username.trim();
    if (user.isEmpty || password.isEmpty) {
      throw const XtreamException('Enter your username and password.');
    }
    final account = XtreamAccount(
      server: base.toString(),
      username: user,
      password: password,
    );

    try {
      final info = await _authenticate(account);
      final rawFormats = info['allowed_output_formats'];
      final formats = rawFormats is List
          ? rawFormats.map((item) => item.toString().toLowerCase()).toSet()
          : <String>{};
      final extension = formats.isEmpty || formats.contains('ts')
          ? 'ts'
          : formats.contains('m3u8')
          ? 'm3u8'
          : null;
      if (extension == null) {
        throw const XtreamException(
          'This account does not allow TS or HLS live streams.',
        );
      }

      // Each section is independent after authentication. Six bounded
      // requests overlap network waits, while optional failures stay optional.
      final sections = await Future.wait<List<Channel>>([
        () async {
          final live = await Future.wait([
            _get(_apiUri(account, 'get_live_categories')),
            _get(_apiUri(account, 'get_live_streams')),
          ]);
          return _liveChannels(account, live[0], live[1], extension);
        }(),
        _optionalSection(() async {
          final vod = await Future.wait([
            _get(_apiUri(account, 'get_vod_categories')),
            _get(_apiUri(account, 'get_vod_streams')),
          ]);
          return _movieChannels(account, vod[0], vod[1]);
        }),
        _optionalSection(() async {
          final series = await Future.wait([
            _get(_apiUri(account, 'get_series_categories')),
            _get(_apiUri(account, 'get_series')),
          ]);
          return _seriesChannels(account, series[0], series[1]);
        }),
      ]);
      final channels = [for (final section in sections) ...section];
      if (channels.isEmpty) {
        throw const XtreamException(
          'Login succeeded, but this account has no available channels.',
        );
      }
      return XtreamImport(
        channels: channels,
        sourceName: base.hasPort ? '${base.host}:${base.port}' : base.host,
        account: account,
        requestMilliseconds: Map.of(_requestMilliseconds),
      );
    } on XtreamException {
      rethrow;
    } on TimeoutException {
      throw const XtreamException(
        'The server took too long to respond. Please try again.',
      );
    } catch (_) {
      // Never display raw exceptions or response bodies: they can contain credentials.
      throw const XtreamException(
        'Unable to connect to the provider. Check the server URL and your connection.',
      );
    }
  }

  /// The seasons and episodes of one series, fetched when it is opened.
  ///
  /// Episodes are returned in season and episode order, grouped by season.
  Future<List<Channel>> seriesEpisodes(
    XtreamAccount account,
    String seriesId,
  ) async {
    if (!_idPattern.hasMatch(seriesId)) {
      throw const XtreamException('This series cannot be opened.');
    }
    try {
      final data = await _get(
        _apiUri(account, 'get_series_info', {'series_id': seriesId}),
      );
      final raw = data is Map ? data['episodes'] : null;
      final groups = raw is Map
          ? raw.values
          : raw is List
          ? raw
          : const [];
      final episodes = <_Episode>[];
      for (final group in groups) {
        if (group is! List) continue;
        for (final item in group) {
          final episode = _episode(account, item);
          if (episode != null) episodes.add(episode);
        }
      }
      if (episodes.isEmpty) {
        throw const XtreamException(
          'This series has no episodes available to play.',
        );
      }
      episodes.sort((a, b) {
        final bySeason = a.season.compareTo(b.season);
        return bySeason != 0 ? bySeason : a.number.compareTo(b.number);
      });
      return [for (final episode in episodes) episode.channel];
    } on XtreamException {
      rethrow;
    } on TimeoutException {
      throw const XtreamException(
        'The server took too long to respond. Please try again.',
      );
    } catch (_) {
      throw const XtreamException(
        'Unable to load this series. Check your connection and try again.',
      );
    }
  }

  /// What the provider knows about a film or series: plot, cast, year and so
  /// on. Returns an empty [MediaInfo] when the item carries no provider id,
  /// as M3U channels and older saved libraries do.
  Future<MediaInfo> mediaInfo(XtreamAccount account, Channel channel) async {
    final (action, parameter, id) = channel.kind == MediaKind.series
        ? ('get_series_info', 'series_id', channel.seriesId)
        : ('get_vod_info', 'vod_id', channel.streamId);
    if (id == null || !_idPattern.hasMatch(id)) return const MediaInfo();
    try {
      final data = await _get(_apiUri(account, action, {parameter: id}));
      // A film's reply is split in two: `info` describes it, `movie_data`
      // echoes its catalogue row. Panels disagree about which half carries
      // the score, so both are read, with `info` winning where both do.
      Map<dynamic, dynamic>? section(String key) =>
          data is Map && data[key] is Map ? data[key] as Map : null;
      final merged = {...?section('movie_data'), ...?section('info')};
      return MediaInfo.fromJson(
        merged.isEmpty ? null : merged,
        base: account.base,
      );
    } on XtreamException {
      rethrow;
    } on TimeoutException {
      throw const XtreamException(
        'The server took too long to respond. Please try again.',
      );
    } catch (_) {
      throw const XtreamException(
        'Unable to load details. Check your connection and try again.',
      );
    }
  }

  /// The programmes [channel]'s archive can replay, newest first.
  ///
  /// `get_simple_data_table` answers with the channel's whole guide, past and
  /// future, titles and descriptions base64-encoded. Only programmes that have
  /// finished and that the provider marks `has_archive` are kept: anything
  /// else would ask the timeshift endpoint for a recording it does not hold.
  Future<List<Channel>> catchupProgrammes(
    XtreamAccount account,
    Channel channel, {
    DateTime? now,
  }) async {
    final id = channel.liveStreamId;
    if (id == null || !_idPattern.hasMatch(id)) {
      throw const XtreamException('This channel has no catch-up.');
    }
    try {
      final data = await _get(
        _apiUri(account, 'get_simple_data_table', {'stream_id': id}),
      );
      final listings = data is Map ? data['epg_listings'] : null;
      final clock = now ?? DateTime.now();
      // A live channel plays as HLS where the account allows nothing else,
      // and its recordings are served the same way.
      final extension = channel.url.toLowerCase().endsWith('.m3u8')
          ? 'm3u8'
          : 'ts';
      final dated = <(int, Channel)>[];
      final seen = <String>{};
      for (final item in listings is List ? listings : const []) {
        if (item is! Map) continue;
        final archived = item['has_archive']?.toString().trim();
        if (archived != '1' && archived != 'true') continue;
        final start = int.tryParse(item['start_timestamp']?.toString() ?? '');
        final stop = int.tryParse(item['stop_timestamp']?.toString() ?? '');
        if (start == null || stop == null || stop <= start) continue;
        final begins = DateTime.fromMillisecondsSinceEpoch(
          start * 1000,
          isUtc: true,
        );
        final ends = DateTime.fromMillisecondsSinceEpoch(
          stop * 1000,
          isUtc: true,
        );
        // Still on air: the archive cannot replay what has not finished.
        if (ends.isAfter(clock)) continue;
        final stamp =
            timeshiftStart(item['start']?.toString()) ??
            _timeshiftStamp(begins);
        if (!seen.add(stamp)) continue;
        // Whole minutes, rounded up, so the recording is not cut short.
        final minutes = (stop - start + 59) ~/ 60;
        final title = _decodeGuideText(item['title']);
        final plot = _decodeGuideText(item['description']);
        dated.add((
          start,
          Channel(
            name: title ?? 'Programme',
            url: _streamUrl(
              account,
              'timeshift',
              '$minutes/$stamp/$id.$extension',
            ),
            group: formatGuideDay(begins.toLocal()),
            logo: channel.logo,
            headers: channel.headers,
            kind: MediaKind.catchup,
            metadata: {
              'channel': channel.name,
              'start': begins.toIso8601String(),
              'end': ends.toIso8601String(),
              'plot': ?plot,
            },
          ),
        ));
      }
      dated.sort((a, b) => b.$1.compareTo(a.$1));
      return [for (final (_, programme) in dated) programme];
    } on XtreamException {
      rethrow;
    } on TimeoutException {
      throw const XtreamException(
        'The server took too long to respond. Please try again.',
      );
    } catch (_) {
      throw const XtreamException(
        'Unable to load catch-up. Check your connection and try again.',
      );
    }
  }

  /// Guide text arrives base64-encoded from most panels and plain from a few,
  /// so text that does not decode as UTF-8 base64 is taken as it came.
  static String? _decodeGuideText(Object? value) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return null;
    String text;
    try {
      text = utf8.decode(base64.decode(raw));
    } catch (_) {
      text = raw;
    }
    text = text.trim();
    return text.isEmpty ? null : text;
  }

  /// A UTC instant as the timeshift path writes it, for a programme whose
  /// listing carried no `start` of its own.
  static String _timeshiftStamp(DateTime utc) {
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${utc.year}-${pad(utc.month)}-${pad(utc.day)}'
        ':${pad(utc.hour)}-${pad(utc.minute)}';
  }

  /// What the provider says a film runs at, or null when it does not say.
  /// This is a metadata request: unlike reading the stream's own header, it
  /// does not open a second connection to the provider.
  Future<double?> videoFrameRate(XtreamAccount account, Channel channel) async {
    final id = channel.streamId;
    if (id == null || !_idPattern.hasMatch(id)) return null;
    try {
      final data = await _get(_apiUri(account, 'get_vod_info', {'vod_id': id}));
      return providerFrameRate(data is Map ? data['info'] : null);
    } catch (_) {
      // A panel that answers nothing useful leaves the display alone.
      return null;
    }
  }

  Future<Map<dynamic, dynamic>> _authenticate(XtreamAccount account) async {
    final response = await _get(_apiUri(account));
    final info = response is Map ? response['user_info'] : null;
    if (info is! Map ||
        !const ['1', 'true'].contains(info['auth'].toString())) {
      throw const XtreamException(
        'Login failed. Check your server, username and password.',
      );
    }
    final status = info['status']?.toString().trim().toLowerCase();
    if (status != null && status.isNotEmpty && status != 'active') {
      throw const XtreamException(
        'This account is expired or inactive. Contact your provider.',
      );
    }
    return info;
  }

  Future<List<Channel>> _optionalSection(
    Future<List<Channel>> Function() build,
  ) async {
    try {
      return await build();
    } catch (_) {
      // Providers without a movie or series catalogue answer these endpoints
      // with errors or junk. Neither should fail a working live import.
      return const [];
    }
  }

  Map<String, String> _categories(dynamic response) {
    final categories = <String, String>{};
    for (final item in _list(response)) {
      if (item is! Map) continue;
      final id = item['category_id']?.toString();
      final name = item['category_name']?.toString().trim() ?? '';
      if (id != null && name.isNotEmpty) categories[id] = name;
    }
    return categories;
  }

  String? _logo(XtreamAccount account, dynamic value) {
    final icon = value?.toString().trim() ?? '';
    return icon.isEmpty
        ? null
        : networkUri(icon, base: _base(account))?.toString();
  }

  List<Channel> _liveChannels(
    XtreamAccount account,
    dynamic categoryResponse,
    dynamic streamResponse,
    String extension,
  ) {
    final categories = _categories(categoryResponse);
    final channels = <Channel>[];
    final seen = <String>{};
    for (final item in _list(streamResponse)) {
      if (item is! Map) continue;
      final id = item['stream_id']?.toString() ?? '';
      if (!_idPattern.hasMatch(id) || int.tryParse(id) == 0 || !seen.add(id)) {
        continue;
      }
      final name = item['name']?.toString().trim() ?? '';
      // Panels flag an archived channel with `tv_archive` and say how many
      // days it reaches back in `tv_archive_duration`. Only those carry the
      // id their programmes are asked for, which keeps the rest as small as
      // they were.
      final archived = const [
        '1',
        'true',
      ].contains(item['tv_archive']?.toString().trim().toLowerCase());
      final days = int.tryParse(
        item['tv_archive_duration']?.toString().trim() ?? '',
      );
      channels.add(
        Channel(
          name: name.isEmpty ? 'Channel $id' : name,
          url: _streamUrl(account, 'live', '$id.$extension'),
          group: categories[item['category_id']?.toString()] ?? 'General',
          logo: _logo(account, item['stream_icon']),
          metadata: archived && days != null && days > 0
              ? {'liveStreamId': id, 'catchupDays': '$days'}
              : const {},
        ),
      );
    }
    return channels;
  }

  List<Channel> _movieChannels(
    XtreamAccount account,
    dynamic categoryResponse,
    dynamic streamResponse,
  ) {
    final categories = _categories(categoryResponse);
    // Providers report when each film reached their catalogue, so newest
    // additions can lead the list. The provider's own position is kept as a
    // tie-break, since Dart's sort is not stable.
    final dated = <(int added, int position, Channel channel)>[];
    final seen = <String>{};
    for (final item in _list(streamResponse)) {
      if (item is! Map) continue;
      final id = item['stream_id']?.toString() ?? '';
      if (!_idPattern.hasMatch(id) || int.tryParse(id) == 0 || !seen.add(id)) {
        continue;
      }
      final raw = item['container_extension']?.toString().trim() ?? '';
      final extension = _extensionPattern.hasMatch(raw) ? raw : 'mp4';
      final name = item['name']?.toString().trim() ?? '';
      final added = int.tryParse(item['added']?.toString() ?? '') ?? 0;
      dated.add((
        added,
        dated.length,
        Channel(
          name: name.isEmpty ? 'Film $id' : name,
          url: _streamUrl(account, 'movie', '$id.$extension'),
          group: categories[item['category_id']?.toString()] ?? 'General',
          logo: _logo(account, item['stream_icon'] ?? item['cover']),
          kind: MediaKind.movie,
          streamId: id,
          metadata: _catalogueMetadata(item),
        ),
      ));
    }
    // Newest first. Films with no date sort last, keeping provider order.
    dated.sort((a, b) {
      final byDate = b.$1.compareTo(a.$1);
      return byDate != 0 ? byDate : a.$2.compareTo(b.$2);
    });
    return [for (final (_, _, channel) in dated) channel];
  }

  List<Channel> _seriesChannels(
    XtreamAccount account,
    dynamic categoryResponse,
    dynamic seriesResponse,
  ) {
    final categories = _categories(categoryResponse);
    // Series rows date themselves with `last_modified` rather than the films'
    // `added`, so newest additions can lead the list the same way. The
    // provider's own position is kept as a tie-break, since Dart's sort is
    // not stable.
    final dated = <(int added, int position, Channel channel)>[];
    final seen = <String>{};
    for (final item in _list(seriesResponse)) {
      if (item is! Map) continue;
      final id = item['series_id']?.toString() ?? '';
      if (!_idPattern.hasMatch(id) || int.tryParse(id) == 0 || !seen.add(id)) {
        continue;
      }
      final name = item['name']?.toString().trim() ?? '';
      final added = _seriesAdded(item);
      dated.add((
        added,
        dated.length,
        Channel(
          // A series is a folder, not a stream. This URL identifies it for
          // favourites and storage; episodes carry the playable URLs.
          name: name.isEmpty ? 'Series $id' : name,
          url: _streamUrl(account, 'series', id),
          group: categories[item['category_id']?.toString()] ?? 'General',
          logo: _logo(account, item['cover'] ?? item['stream_icon']),
          kind: MediaKind.series,
          seriesId: id,
          metadata: _catalogueMetadata(item),
        ),
      ));
    }
    // Newest first. Series with no date sort last, keeping provider order.
    dated.sort((a, b) {
      final byDate = b.$1.compareTo(a.$1);
      return byDate != 0 ? byDate : a.$2.compareTo(b.$2);
    });
    return [for (final (_, _, channel) in dated) channel];
  }

  /// When a series reached the provider's catalogue.
  ///
  /// Panels disagree on the spelling and the scale: most stamp series with
  /// `last_modified`, some copy the films' `added`, and a few report an ISO
  /// date instead of a Unix timestamp. Whatever is found is normalised to
  /// seconds so one comparison orders the whole list.
  static int _seriesAdded(Map<dynamic, dynamic> item) {
    for (final key in const ['last_modified', 'added']) {
      final raw = item[key]?.toString().trim() ?? '';
      if (raw.isEmpty) continue;
      final seconds = int.tryParse(raw);
      if (seconds != null) return seconds;
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed.millisecondsSinceEpoch ~/ 1000;
    }
    return 0;
  }

  /// The facts a film or series list already carries, so a row can show them
  /// without a lookup of its own.
  ///
  /// Panels disagree about where a row's facts live: some put the score and
  /// genre on the row itself, others bury them in a nested `info` object. All
  /// of those places are looked at, and [pickRating] settles the scale.
  static Map<String, String> _catalogueMetadata(Map<dynamic, dynamic> item) {
    // Some panels list the row's facts in a nested object instead.
    final nested = [
      item,
      for (final key in const ['info', 'movie_data', 'movie_properties'])
        if (item[key] is Map) item[key] as Map,
    ];

    String? text(List<String> keys) {
      for (final source in nested) {
        for (final key in keys) {
          final raw = source[key];
          if (raw == null) continue;
          final value = raw is List ? raw.join(', ') : raw.toString().trim();
          // A panel that has nothing to say fills the field with a placeholder
          // rather than leaving it out, so a nested copy still gets a look.
          if (value.isNotEmpty && value != '0' && value != 'null') return value;
        }
      }
      return null;
    }

    final rating = pickRating(
      tenPoint: text(const ['rating', 'vote_average']),
      fivePoint: text(const ['rating_5based']),
    );
    return {
      'rating': ?rating,
      'genre': ?text(const ['genre', 'genres']),
      // The age certificate, under the several names panels give it. Shown
      // on the card itself, so it is read from the catalogue listing rather
      // than waiting for a per-title lookup.
      'certificate': ?text(const [
        'certification',
        'mpaa_rating',
        'rating_mpaa',
        'censor_rating',
        'age',
      ]),
      'tmdbId': ?text(const ['tmdb_id', 'tmdb']),
      'imdbId': ?text(const ['imdb_id', 'imdb']),
      'year': ?text(const ['year', 'release_year']),
      'released': ?text(const [
        'releasedate',
        'release_date',
        'first_air_date',
      ]),
    };
  }

  _Episode? _episode(XtreamAccount account, dynamic item) {
    if (item is! Map) return null;
    final id = item['id']?.toString() ?? '';
    if (!_idPattern.hasMatch(id) || int.tryParse(id) == 0) return null;
    final raw = item['container_extension']?.toString().trim() ?? '';
    final extension = _extensionPattern.hasMatch(raw) ? raw : 'mp4';
    final season = int.tryParse(item['season']?.toString() ?? '') ?? 0;
    final number = int.tryParse(item['episode_num']?.toString() ?? '') ?? 0;
    final title = item['title']?.toString().trim() ?? '';
    final info = item['info'];
    final episodeInfo = MediaInfo.fromJson(info, base: account.base);
    final frameRate = providerFrameRate(info);
    return _Episode(
      season: season,
      number: number,
      channel: Channel(
        name: title.isEmpty
            ? 'Episode ${number == 0 ? id : number}'
            : number == 0
            ? title
            : '$number. $title',
        url: _streamUrl(account, 'series', '$id.$extension'),
        group: season == 0 ? 'Episodes' : 'Season $season',
        logo: _logo(account, info is Map ? info['movie_image'] : null),
        kind: MediaKind.movie,
        streamId: id,
        metadata: {
          'episode': 'true',
          // Episodes almost never carry artwork, so the list falls back to
          // their place in the series to fill the space a thumbnail would.
          if (season > 0) 'season': '$season',
          if (number > 0) 'episodeNumber': '$number',
          // The provider has already probed the file, so the display can be
          // matched to it without opening the stream a second time.
          if (frameRate != null) 'fps': '$frameRate',
          if (episodeInfo.plot != null) 'plot': episodeInfo.plot!,
          if (episodeInfo.genre != null) 'genre': episodeInfo.genre!,
          if (episodeInfo.cast != null) 'cast': episodeInfo.cast!,
          if (episodeInfo.director != null) 'director': episodeInfo.director!,
          if (episodeInfo.released != null) 'released': episodeInfo.released!,
          if (episodeInfo.rating != null) 'rating': episodeInfo.rating!,
          if (episodeInfo.duration != null) 'duration': episodeInfo.duration!,
          if (episodeInfo.cover != null) 'cover': episodeInfo.cover!,
          if (episodeInfo.backdrop != null) 'backdrop': episodeInfo.backdrop!,
        },
      ),
    );
  }

  List<dynamic> _list(dynamic value) {
    if (value is List) return value;
    if (value is Map && value.isEmpty) return [];
    throw const XtreamException(
      'The provider returned an invalid channel list. Please try again.',
    );
  }

  Future<dynamic> _get(Uri uri) async {
    final elapsed = Stopwatch()..start();
    final id = uri.queryParameters['action'] ?? 'authenticate';
    final label = _requestLabel(id);
    onProgress?.call(RefreshUpdate(id, label, 'Waiting for provider'));
    try {
      final result = await _readResponse(uri).timeout(timeout);
      onProgress?.call(
        RefreshUpdate(id, label, 'Downloaded and decoded', complete: true),
      );
      return result;
    } catch (_) {
      onProgress?.call(
        RefreshUpdate(id, label, 'Request failed', failed: true),
      );
      rethrow;
    } finally {
      _requestMilliseconds[uri.queryParameters['action'] ?? 'authenticate'] =
          elapsed.elapsedMilliseconds;
    }
  }

  Future<dynamic> _readResponse(Uri uri) async {
    final id = uri.queryParameters['action'] ?? 'authenticate';
    final label = _requestLabel(id);
    final response = await client.send(
      http.Request('GET', uri)..headers['Accept'] = 'application/json',
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const XtreamException(
        'Access denied. Check your login details and account status.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw XtreamException(
        'The provider returned HTTP ${response.statusCode}. Please try again.',
      );
    }
    final bytes = BytesBuilder(copy: false);
    final reporting = Stopwatch()..start();
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        throw const XtreamException(
          'The provider response is too large to import.',
        );
      }
      bytes.add(chunk);
      if (reporting.elapsedMilliseconds >= 300) {
        onProgress?.call(
          RefreshUpdate(
            id,
            label,
            '${(bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB received',
          ),
        );
        reporting.reset();
      }
    }
    onProgress?.call(
      RefreshUpdate(
        id,
        label,
        'Decoding ${(bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB',
      ),
    );
    try {
      final text = utf8.decode(bytes.takeBytes());
      // Strip a leading byte order mark, which jsonDecode rejects.
      return jsonDecode(
        text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF
            ? text.substring(1)
            : text,
      );
    } on FormatException {
      throw const XtreamException(
        'The server did not return a valid Xtream Codes response. Check the server URL.',
      );
    }
  }
}

String _requestLabel(String id) => switch (id) {
  'authenticate' => 'Sign in to provider',
  'get_live_categories' => 'Live categories',
  'get_live_streams' => 'Live channels',
  'get_vod_categories' => 'Movie categories',
  'get_vod_streams' => 'Movies',
  'get_series_categories' => 'TV categories',
  'get_series' => 'TV series',
  'get_simple_data_table' => 'Catch-up programmes',
  _ => 'Provider request',
};

class _Episode {
  const _Episode({
    required this.season,
    required this.number,
    required this.channel,
  });
  final int season;
  final int number;
  final Channel channel;
}

/// A guide listing's `start` — `2026-10-07 20:00:00`, in the provider's own
/// time zone — as the timeshift path wants it: `2026-10-07:20-00`.
///
/// The listing's own wording is used rather than its Unix timestamp because
/// the timeshift endpoint reads the time in the server's zone, which the
/// listing already speaks and the device need not share. Null for anything
/// not in that shape, so nothing unexpected reaches a URL path.
String? timeshiftStart(String? start) {
  final match = RegExp(
    r'^(\d{4}-\d{2}-\d{2})[ T](\d{2}):(\d{2})',
  ).firstMatch(start?.trim() ?? '');
  return match == null ? null : '${match[1]}:${match[2]}-${match[3]}';
}

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _guideMonthNames = [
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

/// The day a programme went out, as `Tue 7 Oct`, in the viewer's own time.
String formatGuideDay(DateTime local) =>
    '${_weekdayNames[local.weekday - 1]} ${local.day} '
    '${_guideMonthNames[local.month - 1]}';

/// A programme's slot as `20:00–21:00`, in the viewer's own time.
String formatGuideSlot(DateTime start, DateTime end) {
  String clock(DateTime value) {
    final local = value.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  return '${clock(start)}–${clock(end)}';
}
