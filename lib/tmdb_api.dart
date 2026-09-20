import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'channel.dart';
import 'upcoming.dart';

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

/// Someone TMDB credits on a title: the name a viewer reads, and the id the
/// rest of their work is fetched with.
class TmdbPerson {
  const TmdbPerson({
    required this.id,
    required this.name,
    this.role,
    this.profilePath,
  });

  final int id;
  final String name;

  /// The part played, or the job done. Shown beside the name so that a list
  /// of people says what each of them did.
  final String? role;
  final String? profilePath;
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (role != null) 'role': role,
    if (profilePath != null) 'profile': profilePath,
  };

  static TmdbPerson? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = (value['id'] as num?)?.toInt();
    final name = value['name'];
    if (id == null || name is! String || name.isEmpty) return null;
    return TmdbPerson(
      id: id,
      name: name,
      role: value['role'] as String?,
      profilePath: value['profile'] as String?,
    );
  }
}

/// One title out of a person's filmography.
class TmdbPersonCredit {
  const TmdbPersonCredit({
    required this.tmdbId,
    required this.title,
    required this.kind,
    this.role,
    this.released,
    this.posterPath,
    this.rating,
  });

  final int tmdbId;
  final String title;

  /// Whether TMDB lists this as a film or a show, which is what decides
  /// which half of the local catalogue it could be found in.
  final MediaKind kind;
  final String? role;
  final DateTime? released;
  final String? posterPath;
  final double? rating;

  int? get year => released?.year;
}

/// What TMDB knows about a title that a provider's own catalogue rarely
/// carries: who made it, who is in it, and how it was certified.
class TmdbTitleDetails {
  const TmdbTitleDetails({
    this.certificate,
    this.backdropPath,
    this.directors = const [],
    this.cast = const [],
  });

  /// The age certificate, as the preferred certifying body awarded it.
  final String? certificate;

  /// TMDB's wide promotional image, used by focused home cards rather than
  /// stretching a portrait poster across the row.
  final String? backdropPath;

  /// A film's director, or the people a show is credited to.
  final List<TmdbPerson> directors;

  /// The billed leads, in the order TMDB bills them.
  final List<TmdbPerson> cast;

  bool get isEmpty =>
      certificate == null &&
      backdropPath == null &&
      directors.isEmpty &&
      cast.isEmpty;
  Map<String, dynamic> toJson() => {
    if (certificate != null) 'certificate': certificate,
    if (backdropPath != null) 'backdrop': backdropPath,
    if (directors.isNotEmpty)
      'directors': [for (final person in directors) person.toJson()],
    if (cast.isNotEmpty) 'cast': [for (final person in cast) person.toJson()],
  };

  static TmdbTitleDetails fromJson(Object? value) {
    if (value is! Map) return const TmdbTitleDetails();
    List<TmdbPerson> people(Object? entries) => [
      for (final entry in entries is List ? entries : const [])
        ?TmdbPerson.fromJson(entry),
    ];
    return TmdbTitleDetails(
      certificate: value['certificate'] as String?,
      backdropPath: value['backdrop'] as String?,
      directors: people(value['directors']),
      cast: people(value['cast']),
    );
  }
}

/// The full URL for a TMDB image path, at the given rendered width. Null for
/// the titles and people TMDB illustrates with nothing.
String? tmdbImageUrl(String? path, {String size = 'w342'}) =>
    path == null || path.isEmpty
    ? null
    : 'https://image.tmdb.org/t/p/$size$path';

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

  /// Searches films and television together for titles the viewer wants to
  /// keep an eye on. People and other TMDB result types are left out.
  Future<List<UpcomingItem>> searchUpcoming(String query) async {
    _requireCredentials();
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final uri = Uri.https('api.themoviedb.org', '/3/search/multi', {
      'query': trimmed,
      'language': 'en-US',
      'include_adult': 'false',
      'page': '1',
      if (readAccessToken.isEmpty) 'api_key': apiKey,
    });
    final decoded = await _json(
      uri,
      'Unable to search TMDB. Check your connection and try again.',
    );
    final results = decoded is Map ? decoded['results'] : null;
    if (results is! List) {
      throw const TmdbException(
        'Unable to search TMDB. Check your connection and try again.',
      );
    }
    return [for (final value in results) ?_upcomingItem(value)];
  }

  UpcomingItem? _upcomingItem(Object? value) {
    if (value is! Map) return null;
    final mediaType = value['media_type'];
    final kind = switch (mediaType) {
      'movie' => MediaKind.movie,
      'tv' => MediaKind.series,
      _ => null,
    };
    if (kind == null) return null;
    final movie = kind == MediaKind.movie;
    final id = (value['id'] as num?)?.toInt();
    final title = value[movie ? 'title' : 'name']?.toString().trim();
    if (id == null || title == null || title.isEmpty) return null;
    final original = value[movie ? 'original_title' : 'original_name']
        ?.toString()
        .trim();
    final dated = value[movie ? 'release_date' : 'first_air_date']?.toString();
    final score = (value['vote_average'] as num?)?.toDouble();
    final overview = value['overview']?.toString().trim();
    final poster = value['poster_path']?.toString().trim();
    return UpcomingItem(
      tmdbId: id,
      title: title,
      originalTitle: original == null || original.isEmpty ? null : original,
      kind: kind,
      releaseDate: dated == null || dated.isEmpty
          ? null
          : DateTime.tryParse(dated),
      overview: overview == null || overview.isEmpty ? null : overview,
      posterPath: poster == null || poster.isEmpty ? null : poster,
      rating: score != null && score > 0 && score <= 10 ? score : null,
    );
  }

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

  /// How many billed cast members are named. The leads are who a viewer
  /// recognises; TMDB's full list runs to hundreds of walk-on parts.
  static const castLimit = 8;

  /// How much of a person's filmography is shown. Enough for a long career,
  /// and short of asking a television to build a thousand posters.
  static const filmographyLimit = 100;

  /// Whose certificate is shown, in order of preference. The BBFC's rating is
  /// the one a British viewer reads; the MPA's stands in where TMDB holds no
  /// British one.
  static const certificateRegions = ['GB', 'US'];

  /// The people and the certificate for one title. A title TMDB credits
  /// nobody on comes back empty rather than as a failure.
  Future<TmdbTitleDetails> titleDetails(MediaKind kind, int id) async {
    if (kind == MediaKind.live) return const TmdbTitleDetails();
    _requireCredentials();
    final movie = kind == MediaKind.movie;
    final uri =
        Uri.https('api.themoviedb.org', '/3/${movie ? 'movie' : 'tv'}/$id', {
          'language': 'en-US',
          'append_to_response': movie
              ? 'credits,release_dates'
              : 'credits,content_ratings',
          if (readAccessToken.isEmpty) 'api_key': apiKey,
        });
    final decoded = await _json(uri, _detailsFailure);
    if (decoded is! Map) throw const TmdbException(_detailsFailure);
    final credits = decoded['credits'];
    final crew = credits is Map ? credits['crew'] : null;
    final cast = credits is Map ? credits['cast'] : null;
    return TmdbTitleDetails(
      certificate: _certificate(decoded, movie: movie),
      backdropPath: decoded['backdrop_path']?.toString(),
      directors: movie
          ? _crewNamed(crew, const {'director'})
          : _creators(decoded['created_by'], crew),
      cast: _billedCast(cast),
    );
  }

  /// Everything TMDB credits a person on, newest first.
  ///
  /// [directing] picks which half of a career is wanted: the titles they
  /// directed or created, or the ones they appeared in. Asking about a
  /// director means their films, not their cameos.
  Future<List<TmdbPersonCredit>> personCredits(
    int personId, {
    bool directing = false,
  }) async {
    _requireCredentials();
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/person/$personId/combined_credits',
      {'language': 'en-US', if (readAccessToken.isEmpty) 'api_key': apiKey},
    );
    final decoded = await _json(uri, _filmographyFailure);
    if (decoded is! Map) throw const TmdbException(_filmographyFailure);
    final entries = directing
        ? _directedEntries(decoded['crew'])
        : (decoded['cast'] as List?) ?? const [];
    final credits = <int, TmdbPersonCredit>{};
    for (final entry in entries) {
      final credit = _credit(entry);
      // The same title appears once per job a person did on it, so the first
      // reading of it wins and the repeats are dropped.
      if (credit != null) credits.putIfAbsent(credit.tmdbId, () => credit);
    }
    final ordered = credits.values.toList()
      ..sort((a, b) {
        final left = a.released;
        final right = b.released;
        // Anything TMDB gives no date goes last rather than being dropped: an
        // unreleased film is still part of a filmography.
        if (left == null || right == null) {
          return left == right ? 0 : (left == null ? 1 : -1);
        }
        return right.compareTo(left);
      });
    return ordered.take(filmographyLimit).toList();
  }

  /// The TMDB id for a catalogue title. An exact name and year are preferred;
  /// where nothing matches that strictly, TMDB's own best answer is taken,
  /// since providers rename and re-punctuate titles freely.
  Future<int?> findId(MediaKind kind, TmdbRecommendationSeed source) async {
    if (kind == MediaKind.live) return null;
    _requireCredentials();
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
    final results = await _items(uri, kind, recommendation: false);
    if (results.isEmpty) return null;
    final wanted = normalizeMediaTitle(source.title);
    for (final result in results) {
      if (!result.titles.contains(wanted)) continue;
      if (source.year != null && result.firstAired?.year != source.year) {
        continue;
      }
      return result.tmdbId;
    }
    return results.first.tmdbId;
  }

  void _requireCredentials() {
    if (readAccessToken.isEmpty && apiKey.isEmpty) {
      throw const TmdbException('TMDB access has not been configured.');
    }
  }

  static const _detailsFailure =
      'Unable to load TMDB details. Check your connection and try again.';
  static const _filmographyFailure =
      'Unable to load this filmography. Check your connection and try again.';

  /// The certificate the preferred body awarded, reading the two shapes TMDB
  /// answers in: a film's dated releases, and a show's flat content ratings.
  String? _certificate(Map<Object?, Object?> value, {required bool movie}) {
    final block = value[movie ? 'release_dates' : 'content_ratings'];
    final results = block is Map ? block['results'] : null;
    if (results is! List) return null;
    String? rated(Object? entry) {
      if (entry is! Map) return null;
      if (!movie) {
        final rating = entry['rating']?.toString().trim();
        return rating == null || rating.isEmpty ? null : rating;
      }
      final releases = entry['release_dates'];
      if (releases is! List) return null;
      for (final release in releases) {
        if (release is! Map) continue;
        final certification = release['certification']?.toString().trim();
        if (certification != null && certification.isNotEmpty) {
          return certification;
        }
      }
      return null;
    }

    for (final region in certificateRegions) {
      for (final entry in results) {
        if (entry is! Map) continue;
        if (entry['iso_3166_1'] != region) continue;
        final certificate = rated(entry);
        if (certificate != null) return certificate;
      }
    }
    return null;
  }

  List<TmdbPerson> _crewNamed(Object? crew, Set<String> jobs) {
    if (crew is! List) return const [];
    final people = <int, TmdbPerson>{};
    for (final entry in crew) {
      if (entry is! Map) continue;
      final job = entry['job']?.toString().toLowerCase();
      if (job == null || !jobs.contains(job)) continue;
      final person = _person(entry, role: entry['job']?.toString());
      if (person != null) people.putIfAbsent(person.id, () => person);
    }
    return people.values.toList();
  }

  /// Who a show is credited to: the creators TMDB names outright, falling
  /// back to whoever it credits with running or directing the thing.
  List<TmdbPerson> _creators(Object? createdBy, Object? crew) {
    final people = <int, TmdbPerson>{};
    if (createdBy is List) {
      for (final entry in createdBy) {
        final person = _person(entry, role: 'Creator');
        if (person != null) people.putIfAbsent(person.id, () => person);
      }
    }
    if (people.isEmpty) {
      for (final person in _crewNamed(crew, const {
        'creator',
        'director',
        'executive producer',
      })) {
        people.putIfAbsent(person.id, () => person);
      }
    }
    return people.values.toList();
  }

  List<TmdbPerson> _billedCast(Object? cast) {
    if (cast is! List) return const [];
    final billed = <TmdbPerson>[];
    for (final entry in cast) {
      if (entry is! Map) continue;
      final person = _person(entry, role: entry['character']?.toString());
      if (person == null) continue;
      if (billed.any((other) => other.id == person.id)) continue;
      billed.add(person);
      if (billed.length >= castLimit) break;
    }
    return billed;
  }

  TmdbPerson? _person(Object? value, {String? role}) {
    if (value is! Map) return null;
    final id = (value['id'] as num?)?.toInt();
    final name = value['name']?.toString().trim();
    if (id == null || name == null || name.isEmpty) return null;
    final part = role?.trim();
    return TmdbPerson(
      id: id,
      name: name,
      role: part == null || part.isEmpty ? null : part,
      profilePath: value['profile_path']?.toString(),
    );
  }

  /// The crew credits worth calling a director's own work. A television
  /// career is credited under many jobs, so where TMDB names none of the
  /// directing ones the whole crew list is kept rather than nothing.
  List<Object?> _directedEntries(Object? crew) {
    if (crew is! List) return const [];
    const directing = {'director', 'creator', 'series director'};
    final directed = [
      for (final entry in crew)
        if (entry is Map &&
            directing.contains(entry['job']?.toString().toLowerCase()))
          entry,
    ];
    return directed.isEmpty ? crew : directed;
  }

  TmdbPersonCredit? _credit(Object? value) {
    if (value is! Map) return null;
    final id = (value['id'] as num?)?.toInt();
    if (id == null) return null;
    final series = value['media_type'] == 'tv';
    final title = (series ? value['name'] : value['title'])?.toString().trim();
    if (title == null || title.isEmpty) return null;
    final dated = value[series ? 'first_air_date' : 'release_date']?.toString();
    final score = (value['vote_average'] as num?)?.toDouble();
    final character = value['character']?.toString().trim();
    final job = value['job']?.toString().trim();
    final role = character != null && character.isNotEmpty ? character : job;
    return TmdbPersonCredit(
      tmdbId: id,
      title: title,
      kind: series ? MediaKind.series : MediaKind.movie,
      role: role == null || role.isEmpty ? null : role,
      released: dated == null || dated.isEmpty
          ? null
          : DateTime.tryParse(dated),
      posterPath: value['poster_path']?.toString(),
      rating: score != null && score > 0 && score <= 10 ? score : null,
    );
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
    final decoded = await _json(
      uri,
      'Unable to load TMDB trending titles. Check your connection and try again.',
    );
    final results = decoded is Map ? decoded['results'] : null;
    if (results is! List) {
      throw const TmdbException(
        'Unable to load TMDB trending titles. Check your connection and try again.',
      );
    }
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
  }

  Future<List<TmdbTrendingItem>> _items(
    Uri uri,
    MediaKind kind, {
    required bool recommendation,
  }) async {
    final failure = recommendation
        ? 'Unable to load TMDB recommendations. Check your connection and try again.'
        : 'Unable to load TMDB titles. Check your connection and try again.';
    final decoded = await _json(uri, failure);
    final results = decoded is Map ? decoded['results'] : null;
    if (results is! List) throw TmdbException(failure);
    return results
        .map((result) => _item(result, kind))
        .whereType<TmdbTrendingItem>()
        .toList();
  }

  /// One TMDB request, decoded. Every call the app makes goes through here,
  /// so authentication, the response cap and the wording of a failure are
  /// settled in one place.
  Future<Object?> _json(Uri uri, String failure) async {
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
      return jsonDecode(utf8.decode(bytes));
    } on TmdbException {
      rethrow;
    } on TimeoutException {
      throw const TmdbException(
        'TMDB took too long to respond. Please try again.',
      );
    } catch (_) {
      throw TmdbException(failure);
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
// Providers sometimes append their year to a title that already carries the
// same suffix, producing names such as `The Paper (2025) (2025)`. Treat the
// whole repeated suffix as catalogue decoration rather than leaving one copy
// behind in the normalized title.
final _trailingYear = RegExp(
  r'(?:\s*(?:\((?:19|20)\d{2}\)|\[(?:19|20)\d{2}\]))+\s*$',
);
final _notAlphanumeric = RegExp(r'[^a-z0-9]+');
final _runsOfSpace = RegExp(r'\s+');
