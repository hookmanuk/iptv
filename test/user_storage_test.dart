import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/portable_key.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('portable keys', () {
    const root = 'https://example.com:8080';

    test('name each kind of stream by the provider id alone', () {
      expect(portableKey('$root/live/user/pass/101.ts', 'user'), 'live:101');
      expect(portableKey('$root/movie/user/pass/202.mkv', 'user'), 'movie:202');
      expect(portableKey('$root/series/user/pass/303', 'user'), 'series:303');
      expect(
        portableKey('$root/series/user/pass/404.mp4', 'user'),
        'episode:404',
      );
      expect(
        portableKey(
          '$root/timeshift/user/pass/61/2026-10-07:20-00/101.ts',
          'user',
        ),
        'catchup:101:2026-10-07:20-00',
      );
    });

    test('hold across a change of server, password or extension', () {
      const key = 'movie:202';
      expect(portableKey('$root/movie/user/old/202.mkv', 'user'), key);
      expect(
        portableKey('http://other.example.com/movie/user/new/202.mp4', 'user'),
        key,
      );
      expect(portableKey('$root/panel/movie/user/pass/202.mkv', 'user'), key);
    });

    test('match a username however the URL escaped it', () {
      expect(
        portableKey(
          '$root/movie/me%40example.com/pass/202.mkv',
          'me@example.com',
        ),
        'movie:202',
      );
    });

    test('never carry the server or the password', () {
      final key = portableKey('$root/movie/user/secret/202.mkv', 'user')!;
      expect(key, isNot(contains('secret')));
      expect(key, isNot(contains('example.com')));
    });

    test('are null for anything that is not this user\'s Xtream stream', () {
      expect(portableKey('https://example.com/stream.m3u8', 'user'), isNull);
      expect(portableKey('$root/movie/someone/pass/202.mkv', 'user'), isNull);
      expect(portableKey('$root/movie/user/pass/trailer.mkv', 'user'), isNull);
      expect(portableKey('$root/vod/user/pass/202.mkv', 'user'), isNull);
      expect(portableKey('$root/movie/user/pass/202.mkv', ''), isNull);
    });
  });

  group('per-user storage', () {
    const alice = XtreamAccount(
      server: 'https://example.com/',
      username: 'alice',
      password: 'one',
    );
    const bob = XtreamAccount(
      server: 'https://example.com/',
      username: 'bob',
      password: 'two',
    );
    const news = Channel(name: 'News', url: 'https://example.com/live/1.ts');
    const film = Channel(
      name: 'Film',
      url: 'https://example.com/movie/2.mkv',
      kind: MediaKind.movie,
    );
    const catalogue = [news, film];
    const minute = Duration(minutes: 1);
    const hour = Duration(hours: 1);

    test('each login keeps its own history on one device', () async {
      SharedPreferences.setMockInitialValues({});
      final library = Library(await SharedPreferences.getInstance());
      await library.replace(catalogue, 'example.com', account: alice);
      await library.recordProgress(film.url, minute * 10, hour);
      await library.toggleFavorite(news);
      await library.setBrowserOnStart(false);

      await library.replace(catalogue, 'example.com', account: bob);
      expect(library.progressFor(film.url), isNull);
      expect(library.favorites, isEmpty);
      expect(library.browserOnStart, isTrue);
      await library.recordProgress(film.url, minute * 40, hour);

      await library.replace(catalogue, 'example.com', account: alice);
      expect(library.progressFor(film.url)!.position, minute * 10);
      expect(library.favorites, [news.url]);
      expect(library.browserOnStart, isFalse);

      await library.replace(catalogue, 'example.com', account: bob);
      expect(library.progressFor(film.url)!.position, minute * 40);
    });

    test('playback is written every so often, and as it stops', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final library = Library(preferences);
      await library.replace(catalogue, 'example.com', account: alice);
      int? stored() {
        final saved = preferences.getString('u.alice.progress.v1');
        if (saved == null) return null;
        return (jsonDecode(saved) as Map)[film.url]?['position'] as int?;
      }

      await library.recordProgress(film.url, minute, hour);
      expect(stored(), minute.inMilliseconds);
      // Moments later: kept at once, but not yet written out.
      await library.recordProgress(film.url, minute * 2, hour);
      expect(library.progressFor(film.url)!.position, minute * 2);
      expect(stored(), minute.inMilliseconds);

      await library.flushProgress();
      expect(stored(), (minute * 2).inMilliseconds);
    });

    test('a refresh as the same login keeps its history in place', () async {
      SharedPreferences.setMockInitialValues({});
      final library = Library(await SharedPreferences.getInstance());
      await library.replace(catalogue, 'example.com', account: alice);
      // Not awaited: a refresh can land while a save is still on its way.
      library.recordProgress(film.url, minute * 10, hour);
      await library.replace(catalogue, 'example.com', account: alice);
      expect(library.progressFor(film.url)!.position, minute * 10);
    });

    test('a playlist with no login is nobody\'s, and keeps apart', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final library = Library(preferences);
      await library.replace(catalogue, 'example.com', account: alice);
      await library.recordProgress(film.url, minute * 10, hour);

      await library.replace(catalogue, 'Playlist');
      expect(library.progressFor(film.url), isNull);
      await library.recordProgress(film.url, minute * 20, hour);
      expect(preferences.containsKey('progress.v1'), isTrue);

      await library.replace(catalogue, 'example.com', account: alice);
      expect(library.progressFor(film.url)!.position, minute * 10);
    });

    test(
      'an existing install hands its history to the signed-in user',
      () async {
        SharedPreferences.setMockInitialValues({
          'xtream.account': jsonEncode(alice.toJson()),
          'progress.v1': jsonEncode({
            film.url: {'position': 600000, 'duration': 3600000},
          }),
          'favorites.v1': jsonEncode([news.url]),
          'settings.browserOnStart': false,
          'settings.cardFontSize': 'large',
        });
        final preferences = await SharedPreferences.getInstance();
        final library = Library(preferences);
        expect(library.progressFor(film.url)!.position, minute * 10);
        await library.legacyAdoption;

        expect(preferences.containsKey('progress.v1'), isFalse);
        expect(preferences.containsKey('favorites.v1'), isFalse);
        expect(preferences.containsKey('settings.browserOnStart'), isFalse);
        expect(
          preferences.getString('u.alice.favorites.v1'),
          jsonEncode([news.url]),
        );
        expect(preferences.getBool('u.alice.settings.browserOnStart'), isFalse);
        // The card size belongs to the screen, not the viewer.
        expect(preferences.getString('settings.cardFontSize'), 'large');

        final restarted = Library(preferences);
        expect(restarted.progressFor(film.url)!.position, minute * 10);
        expect(restarted.favorites, [news.url]);
        expect(restarted.browserOnStart, isFalse);
      },
    );

    test('only the first login inherits the history from before', () async {
      SharedPreferences.setMockInitialValues({});
      final library = Library(await SharedPreferences.getInstance());
      await library.replace(catalogue, 'Playlist');
      await library.recordProgress(film.url, minute * 10, hour);

      await library.replace(catalogue, 'example.com', account: alice);
      expect(library.progressFor(film.url)!.position, minute * 10);

      // Whatever a playlist records after that stays the playlist's.
      await library.replace(catalogue, 'Playlist');
      await library.recordProgress(film.url, minute * 30, hour);
      await library.replace(catalogue, 'example.com', account: bob);
      expect(library.progressFor(film.url), isNull);
    });

    test(
      'a save still on its way when the first login arrives is kept',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final library = Library(preferences);
        await library.replace(catalogue, 'Playlist');
        library.recordProgress(film.url, minute * 10, hour);
        await library.replace(catalogue, 'example.com', account: alice);

        expect(preferences.containsKey('progress.v1'), isFalse);
        final restarted = Library(preferences);
        expect(restarted.progressFor(film.url)!.position, minute * 10);
      },
    );
  });
}
