import 'package:flutter/foundation.dart';

/// A subtitle choice that can be matched across every episode of a series.
/// Native track IDs are deliberately not stored: providers commonly assign a
/// different ID to the same language in each episode.
@immutable
class SubtitlePreferences {
  const SubtitlePreferences({
    this.enabled = false,
    this.language,
    this.name,
    this.textScale = 1.0,
    this.verticalPosition = 0.0,
  });

  final bool enabled;
  final String? language;
  final String? name;

  /// Relative to Android's system caption size.
  final double textScale;

  /// Symmetric distance toward the nearest edge: bottom cues move down while
  /// top cues move up. Zero preserves the source position.
  final double verticalPosition;

  SubtitlePreferences copyWith({
    bool? enabled,
    String? language,
    String? name,
    double? textScale,
    double? verticalPosition,
  }) => SubtitlePreferences(
    enabled: enabled ?? this.enabled,
    language: language ?? this.language,
    name: name ?? this.name,
    textScale: (textScale ?? this.textScale).clamp(0.5, 2.0),
    verticalPosition: (verticalPosition ?? this.verticalPosition).clamp(
      0.0,
      1.0,
    ),
  );

  SubtitlePreferences withTrack({
    required String language,
    required String name,
  }) => SubtitlePreferences(
    enabled: true,
    language: language,
    name: name,
    textScale: textScale,
    verticalPosition: verticalPosition,
  );

  SubtitlePreferences disabled() => SubtitlePreferences(
    textScale: textScale,
    verticalPosition: verticalPosition,
    language: language,
    name: name,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'language': language,
    'name': name,
    'textScale': textScale,
    'verticalPosition': verticalPosition,
  };

  static SubtitlePreferences? fromJson(Object? value) {
    if (value is! Map) return null;
    return SubtitlePreferences(
      enabled: value['enabled'] == true,
      language: value['language'] as String?,
      name: value['name'] as String?,
      textScale: ((value['textScale'] as num?)?.toDouble() ?? 1.0).clamp(
        0.5,
        2.0,
      ),
      verticalPosition: ((value['verticalPosition'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0),
    );
  }
}
