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
  const TmdbTrendingItem(this.titles);

  final Set<String> titles;
}

typedef TrendingLoader =
    Future<List<TmdbTrendingItem>> Function(MediaKind kind);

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

  /// Gets this week's ranked movies or TV shows. Live channels have no TMDB
  /// equivalent and are deliberately rejected.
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
    final uri = Uri.https('api.themoviedb.org', '/3/trending/$media/week', {
      'language': 'en-US',
      if (readAccessToken.isEmpty) 'api_key': apiKey,
    });
    try {
      final request = http.Request('GET', uri)
        ..headers['Accept'] = 'application/json';
      if (readAccessToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $readAccessToken';
      }
      final response = await client.send(request);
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
      throw const TmdbException(
        'Unable to load TMDB trending titles. Check your connection and try again.',
      );
    }
  }

  TmdbTrendingItem? _item(Object? value, MediaKind kind) {
    if (value is! Map) return null;
    final fields = kind == MediaKind.movie
        ? const ['title', 'original_title']
        : const ['name', 'original_name'];
    final titles = <String>{};
    for (final field in fields) {
      final normalized = normalizeMediaTitle(value[field]?.toString() ?? '');
      if (normalized.isNotEmpty) titles.add(normalized);
    }
    return titles.isEmpty ? null : TmdbTrendingItem(titles);
  }
}

/// Normalizes punctuation and a trailing release year while keeping matching
/// strict enough that short, unrelated catalogue names do not collide.
String normalizeMediaTitle(String value) => value
    .toLowerCase()
    .replaceFirst(RegExp(r'\s*[\[(](?:19|20)\d{2}[\])]\s*$'), '')
    .replaceAll('&', ' and ')
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');
