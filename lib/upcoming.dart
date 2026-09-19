import 'channel.dart';

/// A film or television show saved from a TMDB search until it appears in the
/// provider catalogue.
class UpcomingItem {
  const UpcomingItem({
    required this.tmdbId,
    required this.title,
    required this.kind,
    this.originalTitle,
    this.releaseDate,
    this.overview,
    this.posterPath,
    this.rating,
  });

  final int tmdbId;
  final String title;
  final String? originalTitle;
  final MediaKind kind;
  final DateTime? releaseDate;
  final String? overview;
  final String? posterPath;
  final double? rating;

  String get key => '${kind.name}:$tmdbId';

  Iterable<String> get titles => [
    title,
    if (originalTitle != null && originalTitle != title) originalTitle!,
  ];

  Map<String, dynamic> toJson() => {
    'id': tmdbId,
    'title': title,
    'kind': kind.name,
    if (originalTitle != null) 'originalTitle': originalTitle,
    if (releaseDate != null) 'releaseDate': releaseDate!.toIso8601String(),
    if (overview != null) 'overview': overview,
    if (posterPath != null) 'posterPath': posterPath,
    if (rating != null) 'rating': rating,
  };

  static UpcomingItem? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = (value['id'] as num?)?.toInt();
    final title = value['title'];
    final kind = MediaKind.values.asNameMap()[value['kind']];
    if (id == null || title is! String || title.isEmpty) return null;
    if (kind != MediaKind.movie && kind != MediaKind.series) return null;
    final release = value['releaseDate'];
    return UpcomingItem(
      tmdbId: id,
      title: title,
      kind: kind!,
      originalTitle: value['originalTitle'] as String?,
      releaseDate: release is String ? DateTime.tryParse(release) : null,
      overview: value['overview'] as String?,
      posterPath: value['posterPath'] as String?,
      rating: (value['rating'] as num?)?.toDouble(),
    );
  }
}

typedef UpcomingSearchLoader =
    Future<List<UpcomingItem>> Function(String query);
