import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/playback.dart';

typedef _Track = ({String language, String name});

void main() {
  _Track? choose(List<_Track> tracks) => preferredEnglishTrack(
    tracks,
    language: (track) => track.language,
    name: (track) => track.name,
  );

  test('picks the English track over the first one', () {
    const tracks = [
      (language: 'fre', name: 'Français'),
      (language: 'eng', name: 'English'),
    ];
    expect(choose(tracks), tracks[1]);
  });

  test('reads the language from a regional code', () {
    const tracks = [
      (language: 'de', name: 'Deutsch'),
      (language: 'en-US', name: 'Stereo'),
    ];
    expect(choose(tracks), tracks[1]);
  });

  test('falls back to the display name where no code names a language', () {
    const tracks = [
      (language: '', name: 'Español'),
      (language: '', name: 'English (AAC)'),
    ];
    expect(choose(tracks), tracks[1]);
  });

  test('leaves commentary and described tracks to last', () {
    const tracks = [
      (language: 'eng', name: 'English (director commentary)'),
      (language: 'eng', name: 'English audio description'),
      (language: 'eng', name: 'English'),
    ];
    expect(choose(tracks), tracks[2]);
  });

  test('takes a commentary track where English is on offer nowhere else', () {
    const tracks = [
      (language: 'ita', name: 'Italiano'),
      (language: 'eng', name: 'English commentary'),
    ];
    expect(choose(tracks), tracks[1]);
  });

  test('names nothing where the stream carries no English', () {
    const tracks = [
      (language: 'ita', name: 'Italiano'),
      (language: 'pol', name: 'Polski'),
    ];
    expect(choose(tracks), isNull);
  });
}
