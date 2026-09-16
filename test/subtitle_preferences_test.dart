import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/library.dart';
import 'package:iptv/subtitle_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('subtitle preferences are stored against the whole series', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final library = Library(preferences);
    const seriesUrl = 'https://example.com/series/12';
    const setting = SubtitlePreferences(
      enabled: true,
      language: 'eng',
      name: 'English',
      textScale: 1.35,
      verticalPosition: 0.6,
    );

    await library.setSubtitlePreferences(seriesUrl, setting);
    final restored = Library(preferences).subtitlePreferencesFor(seriesUrl);

    expect(restored.enabled, isTrue);
    expect(restored.language, 'eng');
    expect(restored.name, 'English');
    expect(restored.textScale, 1.35);
    expect(restored.verticalPosition, 0.6);
    expect(
      Library(
        preferences,
      ).subtitlePreferencesFor('https://example.com/series/other'),
      isA<SubtitlePreferences>()
          .having((value) => value.enabled, 'enabled', isFalse)
          .having((value) => value.textScale, 'textScale', 1.0),
    );
  });
}
