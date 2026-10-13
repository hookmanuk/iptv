import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'channel.dart';
import 'library.dart';
import 'tmdb_api.dart';

/// Answers what TMDB knows about one title. Left null outside tests, where
/// the real TMDB lookup is used.
typedef TitleDetailsLoader =
    Future<TmdbTitleDetails> Function(
      MediaKind kind,
      TmdbRecommendationSeed seed,
    );

/// Answers what one person is credited on.
typedef FilmographyLoader =
    Future<List<TmdbPersonCredit>> Function(int personId, bool directing);

/// Who made a title, who is in it and how it was certified — fetched from
/// TMDB once and then remembered.
///
/// A provider's catalogue names a director and a cast as plain text and
/// usually certifies nothing at all. TMDB names the same people with ids, so
/// each of them can be asked about in turn, and it holds the certificate the
/// BBFC gave the film. Both are worth a request, and neither is worth making
/// twice: an answer is kept in memory for the run and on disk between runs.
///
/// Cards ask through [certificateFor], which never blocks. A title nothing
/// has looked up yet is queued, a few at a time, and the card is told when
/// its answer lands.
class TmdbDetails extends ChangeNotifier {
  TmdbDetails({
    required this.library,
    this.credentials = const TmdbCredentials(),
    this.detailsLoader,
    this.filmographyLoader,
  });

  final Library library;
  final TmdbCredentials credentials;
  final TitleDetailsLoader? detailsLoader;
  final FilmographyLoader? filmographyLoader;

  /// How many TMDB lookups a scrolling catalogue may have in flight. Each
  /// card that appears wants one; this is what keeps a fast scroll from
  /// opening a hundred connections on a television.
  static const maxConcurrentLookups = 3;

  /// How many cards may be waiting. A long scroll leaves the ones it flew
  /// past behind rather than working through a queue nobody is looking at.
  static const maxQueued = 40;

  final Map<String, TmdbTitleDetails> _known = {};
  final Map<String, Future<TmdbTitleDetails>> _loading = {};
  final Map<int, Future<List<TmdbPersonCredit>>> _filmographies = {};
  final List<Channel> _queue = [];
  int _active = 0;

  /// The catalogue by normalised title, so a filmography can say which of a
  /// person's titles the provider actually carries.
  final Map<String, Channel> _byTitle = {};
  final Map<String, Channel> _byTitleAndYear = {};
  int _indexedCount = -1;

  bool get configured =>
      detailsLoader != null || credentials.configured || TmdbApi.configured;

  /// Films and series are looked up; a live channel or a programme out of
  /// its archive has no TMDB entry, and an episode is described by the series
  /// it belongs to rather than on its own.
  static bool supported(Channel channel) =>
      (channel.kind == MediaKind.movie || channel.kind == MediaKind.series) &&
      !channel.isEpisode;

  /// What a title is remembered under: its name without the provider's
  /// punctuation, and the release year the provider named, since a catalogue
  /// lists the same title once per remake.
  static String keyFor(Channel channel) =>
      '${channel.kind.name}:${normalizeMediaTitle(channel.name)}'
      ':${mediaTitleYear(channel.name) ?? ''}';

  /// What is already known about [channel] without asking TMDB anything:
  /// this run's answer, or one stored by an earlier run. Null where the title
  /// has never been looked up.
  TmdbTitleDetails? known(Channel channel) {
    if (!supported(channel)) return null;
    final key = keyFor(channel);
    final remembered = _known[key];
    if (remembered != null) return remembered;
    final stored = library.cachedTitleDetails(key);
    if (stored == null) return null;
    return _known[key] = TmdbTitleDetails.fromJson(stored);
  }

  /// The certificate to show for [channel]: the provider's own, where its
  /// catalogue carried one, and TMDB's otherwise.
  ///
  /// With [request] set, a title nothing is known about is queued for lookup
  /// and listeners are told once its answer arrives. Nothing is awaited here,
  /// so a card can call this while it builds.
  String? certificateFor(Channel channel, {bool request = false}) {
    final provided = channel.metadata['certificate'];
    if (provided != null && provided.isNotEmpty) return provided;
    if (!supported(channel)) return null;
    final remembered = known(channel);
    if (remembered != null) return remembered.certificate;
    if (request) _enqueue(channel);
    return null;
  }

  /// Everything TMDB has on [channel], fetched if this is the first ask.
  /// Returns an empty answer rather than failing, since the details it fills
  /// in sit beside a description that stands on its own.
  Future<TmdbTitleDetails> load(Channel channel) {
    if (!supported(channel) || !configured) {
      return Future.value(const TmdbTitleDetails());
    }
    final key = keyFor(channel);
    final remembered = known(channel);
    if (remembered != null) return Future.value(remembered);
    return _loading[key] ?? _start(channel, key);
  }

  /// The catalogue entry for a TMDB credit, or null where the provider does
  /// not carry it. The name is matched as the recommendations are matched —
  /// punctuation and a trailing year set aside — with the year preferred but
  /// not required, since a catalogue often names none.
  Channel? inLibrary(TmdbPersonCredit credit) {
    _reindex();
    final wanted = '${credit.kind.name}:${normalizeMediaTitle(credit.title)}';
    return _byTitleAndYear['$wanted:${credit.year ?? ''}'] ?? _byTitle[wanted];
  }

  /// Rebuilds the title index when the catalogue behind it has changed.
  /// Normalising fifty thousand names is worth doing once, and worth not
  /// doing again for every credit in a filmography.
  void _reindex() {
    if (_indexedCount == library.channels.length) return;
    _indexedCount = library.channels.length;
    _byTitle.clear();
    _byTitleAndYear.clear();
    for (final channel in library.channels) {
      if (channel.kind == MediaKind.live || channel.isEpisode) continue;
      final key = '${channel.kind.name}:${normalizeMediaTitle(channel.name)}';
      _byTitle.putIfAbsent(key, () => channel);
      _byTitleAndYear.putIfAbsent(
        '$key:${mediaTitleYear(channel.name) ?? ''}',
        () => channel,
      );
    }
  }

  /// What a person is credited on, newest first. Repeated asks about the same
  /// person share one request, so stepping back into a filmography is free.
  Future<List<TmdbPersonCredit>> filmography(
    TmdbPerson person, {
    required bool directing,
  }) {
    final cacheKey = directing ? -person.id : person.id;
    final existing = _filmographies[cacheKey];
    if (existing != null) return existing;
    final request = _filmography(person.id, directing);
    _filmographies[cacheKey] = request;
    // A failure is not remembered: the next ask is a fresh attempt rather
    // than the same connection error handed back forever.
    unawaited(
      request.then(
        (_) {},
        onError: (Object _) {
          _filmographies.remove(cacheKey);
        },
      ),
    );
    return request;
  }

  Future<List<TmdbPersonCredit>> _filmography(int personId, bool directing) {
    final injected = filmographyLoader;
    if (injected != null) return injected(personId, directing);
    return _withApi((api) => api.personCredits(personId, directing: directing));
  }

  Future<TmdbTitleDetails> _fetch(Channel channel, String key) async {
    try {
      final seed = TmdbRecommendationSeed(
        title: mediaSearchTitle(channel.name),
        year: mediaTitleYear(channel.name),
      );
      final injected = detailsLoader;
      final details = injected != null
          ? await injected(channel.kind, seed)
          : await _withApi((api) async {
              final id = await api.findId(channel.kind, seed);
              if (id == null) return const TmdbTitleDetails();
              return api.titleDetails(channel.kind, id);
            });
      _known[key] = details;
      // Stored even when it is empty. A title TMDB cannot find would
      // otherwise be searched for again every time its card is built.
      library.cacheTitleDetails(key, details.toJson());
      notifyListeners();
      return details;
    } catch (_) {
      // A failed lookup is left unknown rather than remembered as empty, so
      // a connection that comes back fills the gap in.
      return const TmdbTitleDetails();
    }
  }

  /// Starts a lookup and records it, so that everything else asking about the
  /// same title waits on the one request rather than opening another.
  Future<TmdbTitleDetails> _start(Channel channel, String key) {
    final request = _fetch(channel, key);
    _loading[key] = request;
    unawaited(request.whenComplete(() => _loading.remove(key)));
    return request;
  }

  Future<T> _withApi<T>(Future<T> Function(TmdbApi api) work) async {
    final client = http.Client();
    try {
      return await work(
        TmdbApi(
          client,
          readAccessToken: credentials.readAccessToken.isNotEmpty
              ? credentials.readAccessToken
              : tmdbReadAccessToken,
          apiKey: credentials.apiKey.isNotEmpty
              ? credentials.apiKey
              : tmdbApiKey,
        ),
      );
    } finally {
      client.close();
    }
  }

  void _enqueue(Channel channel) {
    if (!configured) return;
    final key = keyFor(channel);
    if (_loading.containsKey(key)) return;
    if (_queue.any((queued) => keyFor(queued) == key)) return;
    _queue.add(channel);
    // The head of the queue is the oldest card, which is the one furthest
    // behind wherever the viewer has scrolled to.
    while (_queue.length > maxQueued) {
      _queue.removeAt(0);
    }
    _pump();
  }

  void _pump() {
    while (_active < maxConcurrentLookups && _queue.isNotEmpty) {
      final channel = _queue.removeLast();
      final key = keyFor(channel);
      if (known(channel) != null || _loading.containsKey(key)) continue;
      _active++;
      final request = _start(channel, key);
      unawaited(
        request.whenComplete(() {
          _active--;
          _pump();
        }),
      );
    }
  }
}
