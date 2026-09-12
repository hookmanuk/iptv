import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv/channel.dart';
import 'package:iptv/library.dart';
import 'package:iptv/main.dart';
import 'package:iptv/media_card.dart';
import 'package:iptv/media_info_dialog.dart';
import 'package:iptv/tmdb_api.dart';
import 'package:iptv/tmdb_details.dart';
import 'package:iptv/tmdb_people.dart';
import 'package:iptv/xtream_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The people TMDB credits on a title, and the filmography each of their
/// names leads to.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const film = Channel(
    name: 'A Film (2020)',
    url: 'https://example.com/movie/1.mkv',
    group: 'Drama',
    kind: MediaKind.movie,
  );
  const series = Channel(
    name: 'A Series',
    url: 'https://example.com/series/12',
    group: 'Comedy',
    kind: MediaKind.series,
  );
  const otherFilm = Channel(
    name: 'Their Other Film (2016)',
    url: 'https://example.com/movie/2.mkv',
    group: 'Drama',
    kind: MediaKind.movie,
  );

  group('the TMDB client', () {
    test('reads a film\'s director, leads and British certificate', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/3/movie/77');
        expect(
          request.url.queryParameters['append_to_response'],
          'credits,release_dates',
        );
        return http.Response(
          jsonEncode({
            'credits': {
              'crew': [
                {'id': 1, 'name': 'A Director', 'job': 'Director'},
                {'id': 2, 'name': 'A Grip', 'job': 'Key Grip'},
              ],
              'cast': [
                {'id': 10, 'name': 'First Lead', 'character': 'Someone'},
                {'id': 11, 'name': 'Second Lead', 'character': 'Another'},
              ],
            },
            'release_dates': {
              'results': [
                {
                  'iso_3166_1': 'US',
                  'release_dates': [
                    {'certification': 'R'},
                  ],
                },
                {
                  'iso_3166_1': 'GB',
                  'release_dates': [
                    {'certification': ''},
                    {'certification': '15'},
                  ],
                },
              ],
            },
          }),
          200,
        );
      });

      final details = await TmdbApi(
        client,
        readAccessToken: 'read-token',
      ).titleDetails(MediaKind.movie, 77);

      // The BBFC's certificate is preferred over the MPA's.
      expect(details.certificate, '15');
      expect(details.directors.single.name, 'A Director');
      expect(details.cast.map((person) => person.name), [
        'First Lead',
        'Second Lead',
      ]);
      expect(details.cast.first.role, 'Someone');
    });

    test('reads a show\'s creators and content rating', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/3/tv/5');
        return http.Response(
          jsonEncode({
            'created_by': [
              {'id': 3, 'name': 'A Creator'},
            ],
            'credits': {
              'cast': [
                {'id': 12, 'name': 'A Regular', 'character': 'Themselves'},
              ],
            },
            'content_ratings': {
              'results': [
                {'iso_3166_1': 'GB', 'rating': '12'},
              ],
            },
          }),
          200,
        );
      });

      final details = await TmdbApi(
        client,
        readAccessToken: 'read-token',
      ).titleDetails(MediaKind.series, 5);

      expect(details.certificate, '12');
      expect(details.directors.single.name, 'A Creator');
      expect(details.cast.single.name, 'A Regular');
    });

    test('names only the billed leads', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'credits': {
              'cast': [
                for (var index = 0; index < 40; index++)
                  {'id': index, 'name': 'Player $index'},
              ],
            },
          }),
          200,
        ),
      );

      final details = await TmdbApi(
        client,
        readAccessToken: 'read-token',
      ).titleDetails(MediaKind.movie, 1);

      expect(details.cast, hasLength(TmdbApi.castLimit));
      expect(details.cast.first.name, 'Player 0');
    });

    test('orders a filmography newest first, undated last', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/3/person/9/combined_credits');
        return http.Response(
          jsonEncode({
            'cast': [
              {
                'id': 1,
                'title': 'Older',
                'media_type': 'movie',
                'release_date': '2001-05-01',
              },
              {'id': 2, 'name': 'A Show', 'media_type': 'tv'},
              {
                'id': 3,
                'title': 'Newer',
                'media_type': 'movie',
                'release_date': '2019-02-02',
                'character': 'Someone',
              },
              // The same title credited twice is listed once.
              {
                'id': 3,
                'title': 'Newer',
                'media_type': 'movie',
                'release_date': '2019-02-02',
              },
            ],
          }),
          200,
        );
      });

      final credits = await TmdbApi(
        client,
        readAccessToken: 'read-token',
      ).personCredits(9);

      expect(credits.map((credit) => credit.title), [
        'Newer',
        'Older',
        'A Show',
      ]);
      expect(credits.first.role, 'Someone');
      expect(credits.last.kind, MediaKind.series);
    });

    test('a director is asked about what they directed', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'cast': [
              {'id': 1, 'title': 'A Cameo', 'media_type': 'movie'},
            ],
            'crew': [
              {
                'id': 2,
                'title': 'Their Film',
                'media_type': 'movie',
                'job': 'Director',
              },
              {
                'id': 3,
                'title': 'Somebody Else\'s Film',
                'media_type': 'movie',
                'job': 'Second Unit',
              },
            ],
          }),
          200,
        ),
      );

      final credits = await TmdbApi(
        client,
        readAccessToken: 'read-token',
      ).personCredits(9, directing: true);

      expect(credits.map((credit) => credit.title), ['Their Film']);
    });
  });

  group('the details store', () {
    Future<Library> libraryWith() async {
      final store = Library(await SharedPreferences.getInstance());
      await store.replace(
        const [film, series, otherFilm],
        'example.com',
        account: const XtreamAccount(
          server: 'https://example.com',
          username: 'user',
          password: 'pass',
        ),
      );
      return store;
    }

    test('asks about a title once and remembers the answer', () async {
      final store = await libraryWith();
      var asked = 0;
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (kind, seed) async {
          asked++;
          expect(kind, MediaKind.movie);
          // The provider's bracketed year is a search hint, not part of the
          // name TMDB is asked about.
          expect(seed.title, 'A Film');
          expect(seed.year, 2020);
          return const TmdbTitleDetails(certificate: '15');
        },
      );

      expect(await tmdb.load(film), isA<TmdbTitleDetails>());
      expect(tmdb.certificateFor(film), '15');
      await tmdb.load(film);
      expect(asked, 1);
    });

    test('a second run reads the stored answer', () async {
      final store = await libraryWith();
      await TmdbDetails(
        library: store,
        detailsLoader: (_, _) async =>
            const TmdbTitleDetails(certificate: 'PG'),
      ).load(film);

      final second = TmdbDetails(
        library: store,
        detailsLoader: (_, _) async =>
            fail('the stored answer should have been used'),
      );
      expect(second.known(film)?.certificate, 'PG');
    });

    test('prefers the certificate the provider supplied', () async {
      final store = await libraryWith();
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (_, _) async => fail('no lookup was needed'),
      );

      expect(
        tmdb.certificateFor(
          const Channel(
            name: 'A Film (2020)',
            url: 'https://example.com/movie/1.mkv',
            kind: MediaKind.movie,
            metadata: {'certificate': 'U'},
          ),
          request: true,
        ),
        'U',
      );
    });

    test('matches a credit against the catalogue', () async {
      final store = await libraryWith();
      final tmdb = TmdbDetails(library: store);

      expect(
        tmdb
            .inLibrary(
              const TmdbPersonCredit(
                tmdbId: 1,
                title: 'Their Other Film',
                kind: MediaKind.movie,
              ),
            )
            ?.url,
        otherFilm.url,
      );
      expect(
        tmdb.inLibrary(
          const TmdbPersonCredit(
            tmdbId: 2,
            title: 'Nothing Here',
            kind: MediaKind.movie,
          ),
        ),
        isNull,
      );
    });
  });

  group('a card', () {
    testWidgets('shows the certificate once TMDB answers', (tester) async {
      final store = Library(await SharedPreferences.getInstance());
      await store.replace(const [film], 'example.com');
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (_, _) async =>
            const TmdbTitleDetails(certificate: '12A'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 340,
                child: MediaCard(channel: film, details: tmdb, onPlay: () {}),
              ),
            ),
          ),
        ),
      );
      expect(find.text('12A'), findsNothing);

      await tester.pumpAndSettle();

      expect(find.text('12A'), findsOneWidget);
    });
  });

  group('the details stack', () {
    testWidgets('back leaves a linked title for the one it came from', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1400, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = Library(await SharedPreferences.getInstance());
      await store.replace(const [film, otherFilm], 'example.com');
      await store.setBrowserOnStart(false);
      // A part-watched film puts a card on the home screen to start from.
      await store.recordProgress(
        film.url,
        const Duration(minutes: 20),
        const Duration(hours: 1),
      );
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (_, seed) async => TmdbTitleDetails(
          certificate: '15',
          cast: [TmdbPerson(id: 10, name: 'First Lead', role: seed.title)],
        ),
        filmographyLoader: (_, _) async => const [
          TmdbPersonCredit(
            tmdbId: 5,
            title: 'Their Other Film',
            kind: MediaKind.movie,
          ),
        ],
      );

      await tester.pumpWidget(
        IptvApp(
          library: store,
          tmdbDetails: tmdb,
          playbackBuilder: (_) => const SizedBox.shrink(),
          infoLoader: (_, channel) async =>
              MediaInfo(plot: 'All about ${channel.name}.'),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(ValueKey('card-${film.url}')).first;
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pump(MediaInfoPanel.creditsDelay);
      await tester.pumpAndSettle();
      expect(find.text(film.name), findsWidgets);

      // Through a name in the cast, into the other film the provider carries.
      await tester.tap(find.text('First Lead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(otherFilm.name));
      await tester.pumpAndSettle();
      expect(find.text(otherFilm.name), findsWidgets);
      expect(find.text(film.name), findsNothing);

      // Back puts the filmography up again — the list it was picked from —
      // rather than skipping past it.
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('Appears in'), findsOneWidget);
      // And the remote is on the list, not on the rows behind it.
      expect(
        Focus.of(
          tester.element(find.text('Their Other Film (2016)')),
        ).hasPrimaryFocus,
        isTrue,
      );

      // And closing that lands on the film the name was read on.
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pump(MediaInfoPanel.creditsDelay);
      await tester.pumpAndSettle();
      expect(find.text(film.name), findsWidgets);
      expect(find.text('MOVIE INFO'), findsOneWidget);

      // And back again leaves the details for the rows they were opened from.
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('MOVIE INFO'), findsNothing);
      expect(find.text('IN PROGRESS', skipOffstage: false), findsOneWidget);
    });
  });

  group('the details view', () {
    testWidgets('keeps the title and the Play button on screen', (
      tester,
    ) async {
      // Short enough that a described film outgrows it, as a television's
      // screen does once a plot and a cast are written above the button.
      await tester.binding.setSurfaceSize(const Size(1000, 560));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = Library(await SharedPreferences.getInstance());
      // The provider's description is only fetched for a signed-in library.
      await store.replace(
        const [film],
        'example.com',
        account: const XtreamAccount(
          server: 'https://example.com',
          username: 'user',
          password: 'pass',
        ),
      );
      await store.setBrowserOnStart(false);
      await store.recordProgress(
        film.url,
        const Duration(minutes: 20),
        const Duration(hours: 1),
      );

      await tester.pumpWidget(
        IptvApp(
          library: store,
          playbackBuilder: (_) => const SizedBox.shrink(),
          infoLoader: (_, _) async =>
              MediaInfo(plot: List.filled(120, 'Something happens.').join(' ')),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(ValueKey('card-${film.url}')).first;
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();

      // Both sit above a description long enough to scroll for, so neither
      // the name of the film nor the way to watch it is ever off the screen.
      final play = tester.getRect(find.byKey(const Key('detail-play')));
      expect(play.bottom, lessThanOrEqualTo(560));
      expect(play.top, greaterThanOrEqualTo(0));
      final title = tester.getRect(find.text(film.name).first);
      expect(title.bottom, lessThanOrEqualTo(play.top));
      expect(title.top, greaterThanOrEqualTo(0));
    });
  });

  group('the details panel', () {
    Future<Library> libraryWith() async {
      final store = Library(await SharedPreferences.getInstance());
      await store.replace(const [film, otherFilm], 'example.com');
      return store;
    }

    Widget panelWith(
      Library store,
      TmdbDetails tmdb, {
      Channel? channel,
      OpenTitle? onOpenTitle,
    }) => MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        textButtonTheme: TextButtonThemeData(style: appButtonStyle),
      ),
      home: Scaffold(
        body: MediaInfoPanel(
          channel: channel ?? film,
          library: store,
          tmdb: tmdb,
          onOpenTitle: onOpenTitle,
        ),
      ),
    );

    const credits = TmdbTitleDetails(
      certificate: '15',
      directors: [TmdbPerson(id: 1, name: 'A Director')],
      cast: [
        TmdbPerson(id: 10, name: 'First Lead', role: 'Someone'),
        TmdbPerson(id: 11, name: 'Second Lead'),
      ],
    );

    testWidgets('names the director, the leads and the certificate', (
      tester,
    ) async {
      final store = await libraryWith();
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (_, _) async => credits,
      );

      await tester.pumpWidget(panelWith(store, tmdb));
      // The lookup waits for the highlight to settle before it is made.
      await tester.pump(MediaInfoPanel.creditsDelay);
      await tester.pumpAndSettle();

      expect(find.text('Director'), findsOneWidget);
      expect(find.text('A Director'), findsOneWidget);
      expect(find.text('Starring'), findsOneWidget);
      expect(find.text('First Lead'), findsOneWidget);
      expect(find.text('15'), findsOneWidget);
    });

    testWidgets('a name opens that person\'s filmography', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = await libraryWith();
      var askedAbout = 0;
      var askedDirecting = false;
      Channel? opened;
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (_, _) async => credits,
        filmographyLoader: (personId, directing) async {
          askedAbout = personId;
          askedDirecting = directing;
          return const [
            TmdbPersonCredit(
              tmdbId: 5,
              title: 'Their Other Film',
              kind: MediaKind.movie,
              released: null,
            ),
            TmdbPersonCredit(
              tmdbId: 6,
              title: 'Not Carried Here',
              kind: MediaKind.movie,
            ),
          ];
        },
      );

      await tester.pumpWidget(
        panelWith(store, tmdb, onOpenTitle: (channel, _) => opened = channel),
      );
      await tester.pump(MediaInfoPanel.creditsDelay);
      await tester.pumpAndSettle();

      await tester.tap(find.text('First Lead'));
      await tester.pumpAndSettle();

      expect(askedAbout, 10);
      expect(askedDirecting, isFalse);
      expect(find.text('Appears in'), findsOneWidget);
      // The cards are the home screen's own, so a title the provider carries
      // is named exactly as the catalogue names it, year and all.
      expect(find.byType(MediaCard), findsNWidgets(2));
      expect(find.text('Their Other Film (2016)'), findsOneWidget);
      expect(find.text('Not Carried Here'), findsOneWidget);

      // Opening one closes the filmography behind it.
      await tester.tap(find.text('Their Other Film (2016)'));
      await tester.pumpAndSettle();
      expect(opened?.url, otherFilm.url);
      expect(find.text('Appears in'), findsNothing);
    });

    testWidgets('a director is asked what they directed', (tester) async {
      final store = await libraryWith();
      var askedDirecting = false;
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (_, _) async => credits,
        filmographyLoader: (_, directing) async {
          askedDirecting = directing;
          return const [];
        },
      );

      await tester.pumpWidget(panelWith(store, tmdb));
      await tester.pump(MediaInfoPanel.creditsDelay);
      await tester.pumpAndSettle();

      await tester.tap(find.text('A Director'));
      await tester.pumpAndSettle();

      expect(askedDirecting, isTrue);
      expect(find.text('Directed'), findsOneWidget);
      expect(find.text('TMDB lists nothing else for them.'), findsOneWidget);
    });

    testWidgets('a show is credited to its creators', (tester) async {
      final store = await libraryWith();
      final tmdb = TmdbDetails(
        library: store,
        detailsLoader: (_, _) async => credits,
      );

      await tester.pumpWidget(panelWith(store, tmdb, channel: series));
      await tester.pump(MediaInfoPanel.creditsDelay);
      await tester.pumpAndSettle();

      expect(find.text('Created by'), findsOneWidget);
      expect(find.text('Director'), findsNothing);
    });
  });
}
