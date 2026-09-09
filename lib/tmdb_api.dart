import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'channel.dart';

const tmdbReadAccessToken = String.fromEnvironment('TMDB_READ_ACCESS_TOKEN');
const tmdbApiKey = String.fromEnvironment('TMDB_API_KEY');

class TmdbCredentials {
  const TmdbCredentials({this.readAccessToken = '', this.apiKey = ''});

  final String readAccessToken;
  final String apiKey;

  bool get configured => readAccessToken.isNotEmpty || apiKey.isNotEmpty;

  factory TmdbCredentials.fromEnv(String contents) {
    final values = <String, String>{};
    for (final rawLine in contents.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final separator = line.indexOf('=');
      if (separator <= 0) continue;
      final key = line.substring(0, separator).trim();
      var value = line.substring(separator + 1).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      values[key] = value;
    }
    return TmdbCredentials(
      readAccessToken: values['TMDB_READ_ACCESS_TOKEN'] ?? '',
      apiKey: values['TMDB_API_KEY'] ?? '',
    );
  }
}

class TmdbException implements Exception {
  const TmdbException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A ranked TMDB result and all the names by which it can be found locally.
class TmdbTrendingItem {
  const TmdbTrendingItem(
    this.titles, {
    this.tmdbId,
    this.firstAired,
    this.rating,
    this.recommendationRank,
  });

  final Set<String> titles;
  final int? tmdbId;

  /// A film's release date or a show's first air date, which is what the
  /// trending list is ordered by. Null when TMDB supplies none.
  final DateTime? firstAired;

  /// TMDB's own score out of ten. It comes back with the trending list at no
  /// extra cost, and stands in for the catalogues — films especially — where
  /// a provider scores nothing at all.
  final double? rating;

  /// One-based position in a single direct TMDB recommendation response.
  /// Null for trending and search results.
  final int? recommendationRank;

  Map<String, dynamic> toJson() => {
    'titles': titles.toList(),
    if (tmdbId != null) 'id': tmdbId,
    if (firstAired != null) 'date': firstAired!.toIso8601String(),
    if (rating != null) 'rating': rating,
    if (recommendationRank != null) 'rank': recommendationRank,
  };

  static TmdbTrendingItem? fromJson(Object? value) {
    if (value is! Map) return null;
    final titles = <String>{
      for (final title in (value['titles'] as List?) ?? const [])
        if (title is String && title.isNotEmpty) title,
    };
    if (titles.isEmpty) return null;
    final date = value['date'];
    return TmdbTrendingItem(
      titles,
      tmdbId: (value['id'] as num?)?.toInt(),
      firstAired: date is String ? DateTime.tryParse(date) : null,
      rating: (value['rating'] as num?)?.toDouble(),
      recommendationRank: (value['rank'] as num?)?.toInt(),
    );
  }

  TmdbTrendingItem withRecommendationRank(int rank) => TmdbTrendingItem(
    titles,
    tmdbId: tmdbId,
    firstAired: firstAired,
    rating: rating,
    recommendationRank: rank,
  );
}

typedef TrendingLoader =
    Future<List<TmdbTrendingItem>> Function(MediaKind kind);

class TmdbRecommendationSeed {
  const TmdbRecommendationSeed({required this.title, this.year});

  final String title;
  final int? year;
}

typedef RecommendationLoader =
    Future<List<TmdbTrendingItem>> Function(
      MediaKind kind,
      List<TmdbRecommendationSeed> sources,
    );

class TmdbApi {
  TmdbApi(
    this.client, {
    this.readAccessToken = tmdbReadAccessToken,
    this.apiKey = tmdbApiKey,
    this.timeout = const Duration(seconds: 15),
    this.maxResponseBytes = 1024 * 1024,
  });

  final http.Client client;
  final String readAccessToken;
  final String apiKey;
  final Duration timeout;
  final int maxResponseBytes;

  static bool get configured =>
      tmdbReadAccessToken.isNotEmpty || tmdbApiKey.isNotEmpty;

  /// How many trending titles to gather, and how many TMDB returns per page.
  static const trendingLimit = 100;
  static const _pageSize = 20;

  /// A page cap, so a provider that keeps answering cannot be walked forever.
  static const _maxPages = 10;

  /// The most recently watched titles used as recommendation sources. TMDB
  /// publishes no hard rate limit, and each answer is cached for a day, so
  /// what this costs is one slower load rather than a repeated expense.
  static const recommendationSourceLimit = 50;

  /// Gets this week's ranked movies or TV shows, newest first. Live channels
  /// have no TMDB equivalent and are deliberately rejected.
  Future<List<TmdbTrendingItem>> trending(MediaKind kind) async {
    if (kind == MediaKind.live) {
      throw const TmdbException(
        'Trending is only available for movies and series.',
      );
    }
    if (readAccessToken.isEmpty && apiKey.isEmpty) {
      throw const TmdbException('TMDB access has not been configured.');
    }
    final media = kind == MediaKind.movie ? 'movie' : 'tv';
    // TMDB answers a page at a time, so a hundred titles is five requests.
    final gathered = <TmdbTrendingItem>[];
    for (
      var page = 1;
      page <= _maxPages && gathered.length < trendingLimit;
      page++
    ) {
      final result = await _page(media, page, kind);
      gathered.addAll(result.items);
      if (page >= result.totalPages) break;
    }
    // Titles TMDB is already trailing ahead of their release are not in any
    // library yet, so they are dropped while the list is gathered rather than
    // filling the catalogue with rows nothing can match.
    final today = DateTime.now();
    final cutoff = DateTime.utc(today.year, today.month, today.day);
    final released = [
      for (final item in gathered)
        if (item.firstAired == null || !item.firstAired!.isAfter(cutoff)) item,
    ];
    // Newest first. TMDB's own ranking breaks ties and carries the titles it
    // gives no date at all, which go last rather than being dropped.
    final ranked = released.indexed.toList()
      ..sort((a, b) {
        final left = a.$2.firstAired;
        final right = b.$2.firstAired;
        if (left == null || right == null) {
          if (left != right) return left == null ? 1 : -1;
          return a.$1.compareTo(b.$1);
        }
        final byDate = right.compareTo(left);
        return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
      });
    return [for (final (_, item) in ranked.take(trendingLimit)) item];
  }

  /// Combines TMDB's direct recommendations for recently watched titles.
  /// No discovery or popularity results are added when TMDB has no match.
  Future<List<TmdbTrendingItem>> recommendations(
    MediaKind kind,
    Iterable<int> sourceIds,
  ) async {
    if (kind == MediaKind.live) return const [];
    if (readAccessToken.isEmpty && apiKey.isEmpty) {
      throw const TmdbException('TMDB access has not been configured.');
    }
    final media = kind == MediaKind.movie ? 'movie' : 'tv';
    final combined = <TmdbTrendingItem>[];
    for (final sourceId in sourceIds.take(recommendationSourceLimit)) {
      final page = await _recommendationPage(media, sourceId, kind);
      for (final item in page) {
        final id = item.tmdbId;
        if (id != null && id != sourceId) combined.add(item);
      }
    }
    return combined;
  }

  /// Resolves watched catalogue titles through TMDB search before requesting
  /// their direct recommendations. This works with IPTV catalogues that carry
  /// titles and years but omit TMDB's numeric IDs.
  Future<List<TmdbTrendingItem>> recommendationsForTitles(
    MediaKind kind,
    Iterable<TmdbRecommendationSeed> sources,
  ) async {
    final ids = <int>[];
    for (final source in sources.take(recommendationSourceLimit)) {
      final id = await searchId(kind, source);
      if (id != null && !ids.contains(id)) ids.add(id);
    }
    return recommendations(kind, ids);
  }

  /// TMDB's recommendations for a single watched title, already ranked.
  Future<List<TmdbTrendingItem>> recommendationsForId(
    MediaKind kind,
    int sourceId,
  ) async {
    if (kind == MediaKind.live) return const [];
    if (readAccessToken.isEmpty && apiKey.isEmpty) {
      throw const TmdbException('TMDB access has not been configured.');
    }
    final media = kind == MediaKind.movie ? 'movie' : 'tv';
    return [
      for (final item in await _recommendationPage(media, sourceId, kind))
        if (item.tmdbId != null && item.tmdbId != sourceId) item,
    ];
  }

  Future<int?> searchId(MediaKind kind, TmdbRecommendationSeed source) async {
    final movie = kind == MediaKind.movie;
    final uri =
        Uri.https('api.themoviedb.org', '/3/search/${movie ? 'movie' : 'tv'}', {
          'query': source.title,
          'language': 'en-US',
          'include_adult': 'false',
          if (source.year != null)
            movie ? 'year' : 'first_air_date_year': '${source.year}',
          if (readAccessToken.isEmpty) 'api_key': apiKey,
        });
    final results = await _items(uri, kind, recommendation: true);
    final wanted = normalizeMediaTitle(source.title);
    for (final result in results) {
      if (!result.titles.contains(wanted)) continue;
      if (source.year != null && result.firstAired?.year != source.year) {
        continue;
      }
      return result.tmdbId;
    }
    return null;
  }

  Future<List<TmdbTrendingItem>> _recommendationPage(
    String media,
    int sourceId,
    MediaKind kind,
  ) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/$media/$sourceId/recommendations',
      {
        'language': 'en-US',
        'page': '1',
        if (readAccessToken.isEmpty) 'api_key': apiKey,
      },
    );
    final items = await _items(uri, kind, recommendation: true);
    return [
      for (final (index, item) in items.indexed)
        item.withRecommendationRank(index + 1),
    ];
  }

  Future<({List<TmdbTrendingItem> items, int totalPages})> _page(
    String media,
    int page,
    MediaKind kind,
  ) async {
    final uri = Uri.https('api.themoviedb.org', '/3/trending/$media/week', {
      'language': 'en-US',
      'page': '$page',
      if (readAccessToken.isEmpty) 'api_key': apiKey,
    });
    try {
      final request = http.Request('GET', uri)
        ..headers['Accept'] = 'application/json';
      if (readAccessToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $readAccessToken';
      }
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const TmdbException(
          'TMDB denied access. Check its API credentials.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw TmdbException(
          'TMDB returned HTTP ${response.statusCode}. Please try again.',
        );
      }
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw const TmdbException(
            'TMDB returned an unexpectedly large response.',
          );
        }
        bytes.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      final results = decoded is Map ? decoded['results'] : null;
      if (results is! List) throw const FormatException();
      // A response that does not say how many pages there are is treated as
      // the last one, so a single-page answer is asked for only once.
      final totalPages = decoded is Map
          ? (decoded['total_pages'] as num?)?.toInt() ?? page
          : page;
      return (
        items: results
            .map((result) => _item(result, kind))
            .whereType<TmdbTrendingItem>()
            .toList(),
        totalPages: results.length < _pageSize ? page : totalPages,
      );
    } on TmdbException {
      rethrow;
    } on TimeoutException {
      throw const TmdbException(
        'TMDB took too long to respond. Please try again.',
      );
    } catch (_) {
      throw const TmdbException(
        'Unable to load TMDB trending titles. Check your connection and try again.',
      );
    }
  }

  Future<List<TmdbTrendingItem>> _items(
    Uri uri,
    MediaKind kind, {
    required bool recommendation,
  }) async {
    try {
      final request = http.Request('GET', uri)
        ..headers['Accept'] = 'application/json';
      if (readAccessToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $readAccessToken';
      }
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const TmdbException(
          'TMDB denied access. Check its API credentials.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw TmdbException(
          'TMDB returned HTTP ${response.statusCode}. Please try again.',
        );
      }
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw const TmdbException(
            'TMDB returned an unexpectedly large response.',
          );
        }
        bytes.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      final results = decoded is Map ? decoded['results'] : null;
      if (results is! List) throw const FormatException();
      return results
          .map((result) => _item(result, kind))
          .whereType<TmdbTrendingItem>()
          .toList();
    } on TmdbException {
      rethrow;
    } on TimeoutException {
      throw const TmdbException(
        'TMDB took too long to respond. Please try again.',
      );
    } catch (_) {
      throw TmdbException(
        recommendation
            ? 'Unable to load TMDB recommendations. Check your connection and try again.'
            : 'Unable to load TMDB titles. Check your connection and try again.',
      );
    }
  }

  TmdbTrendingItem? _item(Object? value, MediaKind kind) {
    if (value is! Map) return null;
    final movie = kind == MediaKind.movie;
    final fields = movie
        ? const ['title', 'original_title']
        : const ['name', 'original_name'];
    final titles = <String>{};
    for (final field in fields) {
      final normalized = normalizeMediaTitle(value[field]?.toString() ?? '');
      if (normalized.isNotEmpty) titles.add(normalized);
    }
    if (titles.isEmpty) return null;
    // A film's release date stands in for a show's first air date.
    final dated = value[movie ? 'release_date' : 'first_air_date']?.toString();
    final score = (value['vote_average'] as num?)?.toDouble();
    return TmdbTrendingItem(
      titles,
      tmdbId: (value['id'] as num?)?.toInt(),
      firstAired: dated == null || dated.isEmpty
          ? null
          : DateTime.tryParse(dated),
      rating: score != null && score > 0 && score <= 10 ? score : null,
    );
  }
}

/// The release year a catalogue name carries in brackets, as `Title (2026)`,
/// or null where it names none. Providers list the same title once per
/// release, so this is what tells those copies apart.
int? mediaTitleYear(String value) {
  final match = _bracketedYear.firstMatch(value.trim());
  return match == null ? null : int.parse(match[1]!);
}

/// Normalizes punctuation and a trailing release year while keeping matching
/// strict enough that short, unrelated catalogue names do not collide.
String normalizeMediaTitle(String value) => value
    .toLowerCase()
    .replaceFirst(_trailingYear, '')
    .replaceAll('&', ' and ')
    .replaceAll(_notAlphanumeric, ' ')
    .trim()
    .replaceAll(_runsOfSpace, ' ');

/// A catalogue title suitable for a TMDB text search, without a provider's
/// trailing `(2026)` or `[2026]` disambiguator.
String mediaSearchTitle(String value) =>
    value.trim().replaceFirst(_trailingYear, '').trim();

// Built once rather than per call. Matching a recommendation against a
// catalogue runs these over every title in it, so a provider's fifty thousand
// films used to mean a quarter of a million throwaway patterns — enough to
// exhaust a television box before it had matched anything.
final _bracketedYear = RegExp(r'[\[(]((?:19|20)\d{2})[\])]\s*$');
final _trailingYear = RegExp(r'\s*[\[(](?:19|20)\d{2}[\])]\s*$');
final _notAlphanumeric = RegExp(r'[^a-z0-9]+');
final _runsOfSpace = RegExp(r'\s+');
