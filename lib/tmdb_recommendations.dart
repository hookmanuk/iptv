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

  final Library library;
  final TmdbCredentials credentials;
  final RecommendationLoader? loader;
  final Map<RecommendationScope, List<_RecommendationMatch>> _matches = {};
  final Map<RecommendationScope, Map<String, String>> _subtitles = {};
  final Map<RecommendationScope, Map<String, RecommendationScore>> _scores = {};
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
      _matches[scope] = _match(scope, recommendations);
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
    var answered = 0;
    TmdbException? failure;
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
        final id = _resolvedSourceIds[key] ?? await api.searchId(kind, source);
        if (id == null) {
          answered++;
          await library.cacheRecommendation(key, const {'items': []});
          continue;
        }
        _resolvedSourceIds[key] = id;
        answered++;
        if (!seenIds.add(id)) continue;
        final items = await api.recommendationsForId(kind, id);
        combined.addAll(items);
        await library.cacheRecommendation(key, {
          'id': id,
          'items': [for (final item in items) item.toJson()],
        });
      } on TmdbException catch (error) {
        failure = error;
      }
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
    final byUrl = {
      for (final channel in library.channels) channel.url: channel,
    };
    final sources = <TmdbRecommendationSeed>[];
    final seen = <String>{};
    for (final url in urls) {
      final channel = byUrl[url];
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

  List<_RecommendationMatch> _match(
    RecommendationScope scope,
    List<TmdbTrendingItem> recommendations,
  ) {
    final catalogue = library.channels
        .where((item) => item.kind == scope.kind)
        .toList();
    final byId = <int, Channel>{};
    for (final channel in catalogue) {
      final id = int.tryParse(channel.metadata['tmdbId'] ?? '');
      if (id != null) byId.putIfAbsent(id, () => channel);
    }
    final matched = <String, _RecommendationMatch>{};
    final today = DateTime.now();
    final cutoff = DateTime.utc(today.year, today.month, today.day);
    for (final (rank, recommendation) in recommendations.indexed) {
      if (recommendation.firstAired?.isAfter(cutoff) ?? false) continue;
      Channel? channel = recommendation.tmdbId == null
          ? null
          : byId[recommendation.tmdbId];
      channel ??= _titleMatch(catalogue, recommendation);
      if (channel == null || _watched(channel) || _dismissed(channel)) {
        continue;
      }
      final sourceRank = recommendation.recommendationRank ?? rank + 1;
      final existing = matched[channel.url];
      if (existing == null) {
        matched[channel.url] = _RecommendationMatch(
          channel: channel,
          date: recommendation.firstAired,
          firstSeen: rank,
          matches: 1,
          bestRank: sourceRank,
          rankTotal: sourceRank,
        );
      } else {
        matched[channel.url] = existing.add(sourceRank);
      }
    }
    final ranked = matched.values.toList();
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
    return ranked;
  }

  Channel? _titleMatch(
    List<Channel> catalogue,
    TmdbTrendingItem recommendation,
  ) {
    final year = recommendation.firstAired?.year;
    final candidates = catalogue
        .where((channel) {
          if (!recommendation.titles.contains(
            normalizeMediaTitle(channel.name),
          )) {
            return false;
          }
          final channelYear =
              int.tryParse(channel.metadata['year'] ?? '') ??
              mediaTitleYear(channel.name);
          return year == null || channelYear == null || channelYear == year;
        })
        .take(2)
        .toList();
    return candidates.length == 1 ? candidates.single : null;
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
  });

  final Channel channel;
  final DateTime? date;
  final int firstSeen;
  final int matches;
  final int bestRank;
  final int rankTotal;

  _RecommendationMatch add(int rank) => _RecommendationMatch(
    channel: channel,
    date: date,
    firstSeen: firstSeen,
    matches: matches + 1,
    bestRank: rank < bestRank ? rank : bestRank,
    rankTotal: rankTotal + rank,
  );

  String get subtitle =>
      matches == 1 ? '#$bestRank' : '$matches matches · best #$bestRank';
}
