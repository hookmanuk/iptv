import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'channel.dart';
import 'library.dart';
import 'tmdb_api.dart';

enum RecommendationSort { newest, mostRecommended }

/// One list of recommendations: what kind it is drawn from, and whether it is
/// the factual half of the movie catalogue. Documentaries are seeded by the
/// documentaries watched and films by the films, so the two lists answer
/// different questions rather than one being a filter over the other.
typedef RecommendationScope = ({MediaKind kind, bool documentaries});

class TmdbRecommendations extends ChangeNotifier {
  TmdbRecommendations({
    required this.library,
    required this.credentials,
    this.loader,
  });

  /// Runs the matching. Another isolate in the app, since that is the whole
  /// point of it; overridable because a widget test drives a clock of its own,
  /// which a real isolate does not answer to.
  @visibleForTesting
  static Future<T> Function<T>(T Function() work) runner = _onOwnIsolate;

  static Future<T> _onOwnIsolate<T>(T Function() work) => Isolate.run(work);

  final Library library;
  final TmdbCredentials credentials;
  final RecommendationLoader? loader;
  final Map<RecommendationScope, List<_RecommendationMatch>> _matches = {};
  final Map<RecommendationScope, Map<String, String>> _subtitles = {};
  final Map<RecommendationScope, Map<String, RecommendationScore>> _scores = {};

  /// TMDB's score out of ten for each recommended title, by catalogue URL.
  /// It comes back with the recommendation itself, so a list drawn from TMDB
  /// can show a star rating for a provider that supplies none.
  final Map<RecommendationScope, Map<String, double>> _ratings = {};
  final Set<RecommendationScope> _loading = {};
  final Map<RecommendationScope, String> _errors = {};
  final Map<String, int> _resolvedSourceIds = {};

  bool get configured =>
      loader != null || credentials.configured || TmdbApi.configured;
  bool loading(RecommendationScope scope) => _loading.contains(scope);
  String? error(RecommendationScope scope) => _errors[scope];
  bool hasSources(RecommendationScope scope) => _sources(scope).isNotEmpty;

  List<Channel> forScope(
    RecommendationScope scope, {
    RecommendationSort sort = RecommendationSort.newest,
  }) {
    final matches = List.of(_matches[scope] ?? const <_RecommendationMatch>[]);
    matches.sort(
      sort == RecommendationSort.newest ? _byNewest : _byRecommendation,
    );
    return [
      for (final match in matches)
        if (!_watched(match.channel) && !_dismissed(match.channel))
          match.channel,
    ];
  }

  String? subtitleFor(RecommendationScope scope, Channel channel) =>
      _subtitles[scope]?[channel.url];

  /// How strongly this title was recommended, for the priority bar.
  RecommendationScore? scoreFor(RecommendationScope scope, Channel channel) =>
      _scores[scope]?[channel.url];

  /// TMDB's score out of ten for a recommended title, or null where TMDB gave
  /// it none.
  double? ratingFor(RecommendationScope scope, Channel channel) =>
      _ratings[scope]?[channel.url];

  Future<void> load(RecommendationScope scope, {bool force = false}) async {
    if (scope.kind == MediaKind.live || _loading.contains(scope)) return;
    if (!force && _matches.containsKey(scope)) return;
    if (!configured) {
      _errors[scope] = 'TMDB access has not been configured.';
      notifyListeners();
      return;
    }
    _loading.add(scope);
    _errors.remove(scope);
    notifyListeners();
    try {
      final sources = _sources(scope);
      if (sources.isEmpty) {
        _matches[scope] = const [];
        return;
      }
      final injected = loader;
      late final List<TmdbTrendingItem> recommendations;
      if (injected != null) {
        recommendations = await injected(scope.kind, sources);
      } else {
        final client = http.Client();
        try {
          final api = TmdbApi(
            client,
            readAccessToken: credentials.readAccessToken,
            apiKey: credentials.apiKey,
          );
          recommendations = await _gather(api, scope.kind, sources);
        } finally {
          client.close();
        }
      }
      _matches[scope] = await _match(scope, recommendations);
    } on TmdbException catch (error) {
      _errors[scope] = error.message;
    } catch (_) {
      _errors[scope] = 'Unable to load TMDB recommendations.';
    } finally {
      _loading.remove(scope);
      notifyListeners();
    }
  }

  void invalidate() {
    _matches.clear();
    _subtitles.clear();
    _scores.clear();
    _ratings.clear();
    _errors.clear();
    notifyListeners();
  }

  /// Asks TMDB about each watched title in turn, reusing the day-old answer
  /// stored for it wherever there is one. A seed TMDB will not answer for —
  /// one it cannot find, or one it refuses because too much has been asked at
  /// once — costs only itself; every other seed still contributes, and only a
  /// seed that answered is stored, so a reload retries the ones that did not.
  Future<List<TmdbTrendingItem>> _gather(
    TmdbApi api,
    MediaKind kind,
    List<TmdbRecommendationSeed> sources,
  ) async {
    final combined = <TmdbTrendingItem>[];
    final seenIds = <int>{};
    // Held back and written in one go at the end: storing each answer as it
    // arrives re-encodes the whole cache once per watched title.
    final store = <String, Map<String, dynamic>>{};
    var answered = 0;
    TmdbException? failure;
    try {
      for (final source in sources) {
        final key = _sourceKey(kind, source);
        final cached = library.cachedRecommendation(key);
        if (cached != null) {
          answered++;
          final id = (cached['id'] as num?)?.toInt();
          if (id != null) _resolvedSourceIds[key] = id;
          if (id != null && !seenIds.add(id)) continue;
          for (final value in (cached['items'] as List?) ?? const []) {
            final item = TmdbTrendingItem.fromJson(value);
            if (item != null) combined.add(item);
          }
          continue;
        }
        try {
          final id =
              _resolvedSourceIds[key] ?? await api.searchId(kind, source);
          if (id == null) {
            answered++;
            store[key] = const {'items': []};
            continue;
          }
          _resolvedSourceIds[key] = id;
          answered++;
          if (!seenIds.add(id)) continue;
          final items = await api.recommendationsForId(kind, id);
          combined.addAll(items);
          store[key] = {
            'id': id,
            'items': [for (final item in items) item.toJson()],
          };
        } on TmdbException catch (error) {
          failure = error;
        }
      }
    } finally {
      // Whatever did answer is worth keeping, even where the run as a whole
      // gave up part-way: the seeds that failed are simply retried next time.
      if (store.isNotEmpty) await library.cacheRecommendations(store);
    }
    // Nothing at all came back, so the failure is the answer.
    if (answered == 0 && failure != null) throw failure;
    return combined;
  }

  List<TmdbRecommendationSeed> _sources(RecommendationScope scope) {
    // Both are already most-recently-watched first, which is the order the
    // seeds are taken in once the limit is reached.
    final urls = scope.kind == MediaKind.movie
        ? library.watchedUrls
        : library.seriesUrlsWithProgress;
    final sources = <TmdbRecommendationSeed>[];
    final seen = <String>{};
    for (final url in urls) {
      final channel = library.channelForUrl(url);
      if (channel == null || channel.kind != scope.kind) continue;
      // A documentary recommends other documentaries, and a film other films,
      // so each list is seeded only by what it is a list of.
      if (scope.kind == MediaKind.movie &&
          channel.isDocumentary != scope.documentaries) {
        continue;
      }
      final title = mediaSearchTitle(channel.name);
      if (title.isEmpty) continue;
      final year =
          int.tryParse(channel.metadata['year'] ?? '') ??
          mediaTitleYear(channel.name);
      final key = '${normalizeMediaTitle(title)}|${year ?? ''}';
      if (seen.add(key)) {
        sources.add(TmdbRecommendationSeed(title: title, year: year));
      }
      if (sources.length >= TmdbApi.recommendationSourceLimit) break;
    }
    return sources;
  }

  /// Pairs what TMDB recommended with what the catalogue actually carries.
  ///
  /// The catalogue is reduced to the few fields matching needs and handed to
  /// another isolate, which is where every title in it is normalized and
  /// indexed. On a television that work is far too much to do between two
  /// frames, and doing it on the interface isolate is what used to take the
  /// app down.
  Future<List<_RecommendationMatch>> _match(
    RecommendationScope scope,
    List<TmdbTrendingItem> recommendations,
  ) async {
    // Only the catalogue of the kind recommended is looked through, and the
    // library keeps that list ready: three rows each walking every channel
    // of every kind, on the thread that draws the screen, held a TV stick up
    // for seconds whenever something was watched.
    final ofKind = library.catalogueOfKind(scope.kind);
    final catalogue = [
      for (final channel in ofKind)
        // A cinema cam is too poor a copy to recommend.
        if (!channel.isCinemaCam)
          _CatalogueEntry(
            url: channel.url,
            name: channel.name,
            year: channel.metadata['year'],
            tmdbId: int.tryParse(channel.metadata['tmdbId'] ?? ''),
          ),
    ];
    final today = DateTime.now();
    final request = _MatchRequest(
      catalogue: catalogue,
      recommendations: recommendations,
      // Anything not yet released is no use as a recommendation, and what has
      // been watched or turned down has already had its answer.
      cutoff: DateTime.utc(today.year, today.month, today.day),
      excluded: {
        for (final channel in ofKind)
          if (_watched(channel) || _dismissed(channel)) channel.url,
      },
    );
    final rows = await runner(() => _matchRecommendations(request));
    final ranked = [
      for (final row in rows)
        if (library.channelForUrl(row.url) case final channel?)
          _RecommendationMatch(
            channel: channel,
            date: row.date,
            firstSeen: row.firstSeen,
            matches: row.matches,
            bestRank: row.bestRank,
            rankTotal: row.rankTotal,
            rating: row.rating,
          ),
    ];
    ranked.sort(_byNewest);
    _subtitles[scope] = {
      for (final item in ranked) item.channel.url: item.subtitle,
    };
    _scores[scope] = {
      for (final item in ranked)
        item.channel.url: RecommendationScore(
          rank: item.bestRank,
          matches: item.matches,
        ),
    };
    _ratings[scope] = {
      for (final item in ranked) item.channel.url: ?item.rating,
    };
    return ranked;
  }

  bool _dismissed(Channel channel) => library.isNotInterested(channel.url);

  bool _watched(Channel channel) => channel.kind == MediaKind.series
      ? library.isSeriesWatched(channel.url)
      : library.isWatched(channel.url);

  String _sourceKey(MediaKind kind, TmdbRecommendationSeed source) =>
      '${kind.name}|${normalizeMediaTitle(source.title)}|${source.year ?? ''}';

  static int _byNewest(_RecommendationMatch left, _RecommendationMatch right) {
    final byDate = _compareDates(left.date, right.date);
    return byDate != 0 ? byDate : _byRecommendation(left, right);
  }

  static int _byRecommendation(
    _RecommendationMatch left,
    _RecommendationMatch right,
  ) {
    final byMatches = right.matches.compareTo(left.matches);
    if (byMatches != 0) return byMatches;
    final byBestRank = left.bestRank.compareTo(right.bestRank);
    if (byBestRank != 0) return byBestRank;
    final byRankTotal = left.rankTotal.compareTo(right.rankTotal);
    if (byRankTotal != 0) return byRankTotal;
    final byDate = _compareDates(left.date, right.date);
    return byDate != 0 ? byDate : left.firstSeen.compareTo(right.firstSeen);
  }

  static int _compareDates(DateTime? left, DateTime? right) {
    if (left == null || right == null) {
      if (left != right) return left == null ? 1 : -1;
      return 0;
    }
    return right.compareTo(left);
  }
}

/// One catalogue title reduced to what matching needs, and to what can cross
/// between isolates: no Channel, no library, nothing that holds a listener.
class _CatalogueEntry {
  const _CatalogueEntry({
    required this.url,
    required this.name,
    required this.year,
    required this.tmdbId,
  });

  final String url;
  final String name;

  /// The provider's own year, still as the text it supplied it as. Parsing it
  /// is the isolate's work, along with falling back to the name's own year.
  final String? year;
  final int? tmdbId;
}

/// Everything the matcher needs, gathered on the interface isolate where the
/// library lives and read on the one that does the work.
class _MatchRequest {
  const _MatchRequest({
    required this.catalogue,
    required this.recommendations,
    required this.cutoff,
    required this.excluded,
  });

  final List<_CatalogueEntry> catalogue;
  final List<TmdbTrendingItem> recommendations;
  final DateTime cutoff;

  /// Catalogue URLs already watched or turned down, which no longer have
  /// anything to be recommended about them.
  final Set<String> excluded;
}

/// A matched title, named by URL: the Channel it belongs to is looked up again
/// on the isolate that owns it.
class _MatchRow {
  const _MatchRow({
    required this.url,
    required this.date,
    required this.firstSeen,
    required this.matches,
    required this.bestRank,
    required this.rankTotal,
    required this.rating,
  });

  final String url;
  final DateTime? date;
  final int firstSeen;
  final int matches;
  final int bestRank;
  final int rankTotal;

  /// TMDB's score out of ten, which most providers supply for nothing.
  final double? rating;

  _MatchRow add(int rank, double? rating) => _MatchRow(
    url: url,
    date: date,
    firstSeen: firstSeen,
    matches: matches + 1,
    bestRank: rank < bestRank ? rank : bestRank,
    rankTotal: rankTotal + rank,
    // Every recommendation naming this title is the same title, so the first
    // score TMDB gave it is the score.
    rating: this.rating ?? rating,
  );
}

/// Matches TMDB's answers against the catalogue, off the interface isolate.
///
/// The catalogue is indexed once, by TMDB id and by normalized title, and each
/// recommendation is then a lookup. Scanning the whole catalogue afresh for
/// every recommendation — normalizing all fifty thousand names each time — is
/// what made this too much work to survive on a television.
List<_MatchRow> _matchRecommendations(_MatchRequest request) {
  final catalogue = request.catalogue;
  final byId = <int, int>{};
  final byTitle = <String, List<int>>{};
  final years = List<int?>.filled(catalogue.length, null);
  for (final (index, entry) in catalogue.indexed) {
    final id = entry.tmdbId;
    if (id != null) byId.putIfAbsent(id, () => index);
    (byTitle[normalizeMediaTitle(entry.name)] ??= <int>[]).add(index);
    years[index] = int.tryParse(entry.year ?? '') ?? mediaTitleYear(entry.name);
  }

  final matched = <String, _MatchRow>{};
  for (final (rank, recommendation) in request.recommendations.indexed) {
    if (recommendation.firstAired?.isAfter(request.cutoff) ?? false) continue;
    final id = recommendation.tmdbId;
    final index =
        (id == null ? null : byId[id]) ??
        _titleMatch(byTitle, years, recommendation);
    if (index == null) continue;
    final url = catalogue[index].url;
    if (request.excluded.contains(url)) continue;
    final sourceRank = recommendation.recommendationRank ?? rank + 1;
    final existing = matched[url];
    matched[url] =
        existing?.add(sourceRank, recommendation.rating) ??
        _MatchRow(
          url: url,
          date: recommendation.firstAired,
          firstSeen: rank,
          matches: 1,
          bestRank: sourceRank,
          rankTotal: sourceRank,
          rating: recommendation.rating,
        );
  }
  return matched.values.toList();
}

/// The one catalogue title a recommendation names, or null where the catalogue
/// carries none of them or carries more than one. Two candidates are no better
/// than none: picking either would be a guess at which release was meant.
int? _titleMatch(
  Map<String, List<int>> byTitle,
  List<int?> years,
  TmdbTrendingItem recommendation,
) {
  final year = recommendation.firstAired?.year;
  int? found;
  for (final title in recommendation.titles) {
    for (final index in byTitle[title] ?? const <int>[]) {
      final entryYear = years[index];
      if (year != null && entryYear != null && entryYear != year) continue;
      if (found != null && found != index) return null;
      found = index;
    }
  }
  return found;
}

/// Where a recommendation stands: the best position TMDB gave it among any
/// one watched title's recommendations, and how many watched titles led to it.
class RecommendationScore {
  const RecommendationScore({required this.rank, required this.matches});

  final int rank;
  final int matches;
}

class _RecommendationMatch {
  const _RecommendationMatch({
    required this.channel,
    required this.date,
    required this.firstSeen,
    required this.matches,
    required this.bestRank,
    required this.rankTotal,
    this.rating,
  });

  final Channel channel;
  final DateTime? date;
  final int firstSeen;
  final int matches;
  final int bestRank;
  final int rankTotal;
  final double? rating;

  _RecommendationMatch add(int rank) => _RecommendationMatch(
    channel: channel,
    date: date,
    firstSeen: firstSeen,
    matches: matches + 1,
    bestRank: rank < bestRank ? rank : bestRank,
    rankTotal: rankTotal + rank,
    rating: rating,
  );

  String get subtitle =>
      matches == 1 ? '#$bestRank' : '$matches matches · best #$bestRank';
}
