import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'channel.dart';
import 'library.dart';
import 'tmdb_api.dart';

enum RecommendationSort { newest, mostRecommended }

class TmdbRecommendations extends ChangeNotifier {
  TmdbRecommendations({
    required this.library,
    required this.credentials,
    this.loader,
  });

  final Library library;
  final TmdbCredentials credentials;
  final RecommendationLoader? loader;
  final Map<MediaKind, List<_RecommendationMatch>> _matches = {};
  final Map<MediaKind, Map<String, String>> _subtitles = {};
  final Set<MediaKind> _loading = {};
  final Map<MediaKind, String> _errors = {};
  final Map<String, int> _resolvedSourceIds = {};

  bool get configured =>
      loader != null || credentials.configured || TmdbApi.configured;
  bool loading(MediaKind kind) => _loading.contains(kind);
  String? error(MediaKind kind) => _errors[kind];
  bool hasSources(MediaKind kind) => _sources(kind).isNotEmpty;

  List<Channel> forKind(
    MediaKind kind, {
    RecommendationSort sort = RecommendationSort.newest,
  }) {
    final matches = List.of(_matches[kind] ?? const <_RecommendationMatch>[]);
    matches.sort(
      sort == RecommendationSort.newest ? _byNewest : _byRecommendation,
    );
    return [
      for (final match in matches)
        if (!_watched(match.channel)) match.channel,
    ];
  }

  String? subtitleFor(MediaKind kind, Channel channel) =>
      _subtitles[kind]?[channel.url];

  Future<void> load(MediaKind kind, {bool force = false}) async {
    if (kind == MediaKind.live || _loading.contains(kind)) return;
    if (!force && _matches.containsKey(kind)) return;
    if (!configured) {
      _errors[kind] = 'TMDB access has not been configured.';
      notifyListeners();
      return;
    }
    _loading.add(kind);
    _errors.remove(kind);
    notifyListeners();
    try {
      final sources = _sources(kind);
      if (sources.isEmpty) {
        _matches[kind] = const [];
        return;
      }
      final injected = loader;
      late final List<TmdbTrendingItem> recommendations;
      if (injected != null) {
        recommendations = await injected(kind, sources);
      } else {
        final client = http.Client();
        try {
          final api = TmdbApi(
            client,
            readAccessToken: credentials.readAccessToken,
            apiKey: credentials.apiKey,
          );
          final ids = <int>[];
          for (final source in sources) {
            final key = _sourceKey(kind, source);
            final id =
                _resolvedSourceIds[key] ?? await api.searchId(kind, source);
            if (id == null) continue;
            _resolvedSourceIds[key] = id;
            if (!ids.contains(id)) ids.add(id);
          }
          recommendations = await api.recommendations(kind, ids);
        } finally {
          client.close();
        }
      }
      _matches[kind] = _match(kind, recommendations);
    } on TmdbException catch (error) {
      _errors[kind] = error.message;
    } catch (_) {
      _errors[kind] = 'Unable to load TMDB recommendations.';
    } finally {
      _loading.remove(kind);
      notifyListeners();
    }
  }

  void invalidate() {
    _matches.clear();
    _subtitles.clear();
    _errors.clear();
    notifyListeners();
  }

  List<TmdbRecommendationSeed> _sources(MediaKind kind) {
    final urls = kind == MediaKind.movie
        ? library.watchedUrls.toList().reversed
        : library.seriesUrlsWithProgress.toList().reversed;
    final byUrl = {
      for (final channel in library.channels) channel.url: channel,
    };
    final sources = <TmdbRecommendationSeed>[];
    final seen = <String>{};
    for (final url in urls) {
      final channel = byUrl[url];
      if (channel == null || channel.kind != kind) continue;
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
    MediaKind kind,
    List<TmdbTrendingItem> recommendations,
  ) {
    final catalogue = library.channels
        .where((item) => item.kind == kind)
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
      if (channel == null || _watched(channel)) continue;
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
    _subtitles[kind] = {
      for (final item in ranked) item.channel.url: item.subtitle,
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

  String get subtitle => matches == 1
      ? '#$bestRank'
      : '$matches matches · best #$bestRank';
}
