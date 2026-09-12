import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'artwork.dart';
import 'channel.dart';
import 'media_card.dart';
import 'tmdb_api.dart';
import 'tmdb_details.dart';

/// The age certificate, drawn as the boxed letter a listing gives it.
///
/// It is outlined rather than filled so that it reads as a certificate at a
/// glance without competing with the star beside it.
class CertificateBadge extends StatelessWidget {
  const CertificateBadge({
    super.key,
    required this.certificate,
    this.scale = 1,
  });

  final String certificate;
  final double scale;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: 5 * scale, vertical: 1 * scale),
    decoration: BoxDecoration(
      border: Border.all(color: Colors.white54, width: 1 * scale),
      borderRadius: BorderRadius.circular(4 * scale),
    ),
    child: Text(
      certificate.toUpperCase(),
      maxLines: 1,
      style: TextStyle(
        fontSize: 13 * scale,
        height: 1.25,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.5,
        color: Colors.white70,
      ),
    ),
  );
}

/// The filmography a title was opened from, so that Back can put it up again
/// rather than dropping the viewer out of a list they were reading.
class PersonLink {
  const PersonLink({required this.person, required this.directing});

  final TmdbPerson person;
  final bool directing;
}

/// Opens a title the provider carries, saying which filmography it came out
/// of where it came out of one.
typedef OpenTitle = void Function(Channel channel, PersonLink? from);

/// Who made a title and who is in it, each name a way into the rest of their
/// work.
///
/// A provider names its cast as one run of text, which says nothing that can
/// be followed up. These are TMDB's people, so every name here is a button:
/// pressing one asks TMDB what else that person is credited on and shows it,
/// marking whatever the provider actually carries.
class TmdbCreditsView extends StatelessWidget {
  const TmdbCreditsView({
    super.key,
    required this.details,
    required this.tmdb,
    required this.series,
    this.onOpen,
  });

  final TmdbTitleDetails details;
  final TmdbDetails tmdb;

  /// Whether this is a show, which is credited to its creators rather than to
  /// a director.
  final bool series;

  /// Opens a title the provider carries, from the filmography a name leads
  /// to. Null where there is nowhere to open it — the dialog over the
  /// catalogue, which the browser is already standing behind.
  final OpenTitle? onOpen;

  @override
  Widget build(BuildContext context) {
    if (details.directors.isEmpty && details.cast.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (details.directors.isNotEmpty)
          _People(
            key: const Key('credits-directors'),
            label: series ? 'Created by' : 'Director',
            people: details.directors,
            directing: true,
            tmdb: tmdb,
            onOpen: onOpen,
          ),
        if (details.cast.isNotEmpty)
          _People(
            key: const Key('credits-cast'),
            label: 'Starring',
            people: details.cast,
            directing: false,
            tmdb: tmdb,
            onOpen: onOpen,
          ),
      ],
    );
  }
}

/// One labelled run of names, wrapping onto as many lines as it needs.
class _People extends StatelessWidget {
  const _People({
    super.key,
    required this.label,
    required this.people,
    required this.directing,
    required this.tmdb,
    this.onOpen,
  });

  final String label;
  final List<TmdbPerson> people;
  final bool directing;
  final TmdbDetails tmdb;
  final OpenTitle? onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The label lines up with the buttons beside it rather than with the
        // top of the row, which the buttons' own padding sits below.
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SizedBox(
            width: 84,
            child: Text(label, style: const TextStyle(color: Colors.white54)),
          ),
        ),
        Expanded(
          child: Wrap(
            spacing: 2,
            runSpacing: 2,
            children: [
              for (final person in people)
                PersonButton(
                  person: person,
                  directing: directing,
                  tmdb: tmdb,
                  onOpen: onOpen,
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// One person's name. Pressing it opens their filmography.
class PersonButton extends StatelessWidget {
  const PersonButton({
    super.key,
    required this.person,
    required this.directing,
    required this.tmdb,
    this.onOpen,
  });

  final TmdbPerson person;
  final bool directing;
  final TmdbDetails tmdb;
  final OpenTitle? onOpen;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: person.role == null
        ? 'See what ${person.name} is in'
        : '${person.name} as ${person.role}',
    child: TextButton(
      key: Key('person-${person.id}'),
      // Denser than a button that stands on its own: a cast list is eight of
      // these in a row, and they are read as a sentence of names. The app's
      // own focus highlight is what still draws them, so a remote can see
      // which one it is on.
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () => showPersonFilmography(
        context,
        person: person,
        directing: directing,
        tmdb: tmdb,
        onOpen: onOpen,
      ),
      child: Text(person.name),
    ),
  );
}

/// Shows everything TMDB credits [person] on.
Future<void> showPersonFilmography(
  BuildContext context, {
  required TmdbPerson person,
  required bool directing,
  required TmdbDetails tmdb,
  OpenTitle? onOpen,
}) => showDialog<void>(
  context: context,
  builder: (_) => PersonFilmographyDialog(
    person: person,
    directing: directing,
    tmdb: tmdb,
    onOpen: onOpen,
  ),
);

class PersonFilmographyDialog extends StatefulWidget {
  const PersonFilmographyDialog({
    super.key,
    required this.person,
    required this.directing,
    required this.tmdb,
    this.onOpen,
  });

  final TmdbPerson person;

  /// Whether to show what they directed or what they appeared in.
  final bool directing;
  final TmdbDetails tmdb;
  final OpenTitle? onOpen;

  @override
  State<PersonFilmographyDialog> createState() =>
      _PersonFilmographyDialogState();
}

class _PersonFilmographyDialogState extends State<PersonFilmographyDialog> {
  List<TmdbPersonCredit>? _credits;
  String? _error;

  /// The first title in the list, which is where the remote is put once there
  /// is a list. Autofocus is not enough on its own: the dialog can go up over
  /// a screen that is still settling, and whatever it settles on would take
  /// the focus straight back off it.
  final _firstCredit = FocusNode(debugLabel: 'first credit');

  /// Where the focus waits while there is nothing to put it on.
  final _closeFocus = FocusNode(debugLabel: 'filmography close');

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _focusFirst();
  }

  @override
  void dispose() {
    _firstCredit.dispose();
    _closeFocus.dispose();
    super.dispose();
  }

  /// Hands the remote the first title, or the way out where there is none.
  /// Two frames, because the first of them is what builds the grid and the
  /// second is where anything underneath has finished reaching for the focus.
  void _focusFirst() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final node = (_credits?.isNotEmpty ?? false)
            ? _firstCredit
            : _closeFocus;
        if (node.context?.mounted ?? false) node.requestFocus();
      });
    });
  }

  Future<void> _load() async {
    try {
      final credits = await widget.tmdb.filmography(
        widget.person,
        directing: widget.directing,
      );
      if (!mounted) return;
      setState(() => _credits = credits);
      _focusFirst();
    } on TmdbException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to load this filmography.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final credits = _credits;
    return AlertDialog(
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tmdbImageUrl(widget.person.profilePath) case final portrait?) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 48,
                height: 48,
                child: ColoredBox(
                  color: const Color(0xFF202A36),
                  child: Artwork(
                    portrait,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.person.name),
                Text(
                  widget.directing ? 'Directed' : 'Appears in',
                  style: const TextStyle(fontSize: 14, color: Colors.white54),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        // As much of the screen as a dialog may take: these are the home
        // screen's own cards, and they are worth showing at that size.
        width: math.min(MediaQuery.sizeOf(context).width * 0.86, 1180.0),
        height: math.min(MediaQuery.sizeOf(context).height * 0.66, 720.0),
        child: switch ((credits, _error)) {
          (_, final String message) => Center(
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          (null, _) => const Center(child: CircularProgressIndicator()),
          (final List<TmdbPersonCredit> found, _) when found.isEmpty =>
            const Center(
              child: Text(
                'TMDB lists nothing else for them.',
                style: TextStyle(color: Colors.white54),
              ),
            ),
          (final List<TmdbPersonCredit> found, _) => _Filmography(
            credits: found,
            tmdb: widget.tmdb,
            firstFocus: _firstCredit,
            onOpen: widget.onOpen == null
                ? null
                : (channel) {
                    // The dialog closes behind whatever is opened from it,
                    // and says what it was, so that leaving that title again
                    // comes back to this list rather than past it.
                    Navigator.pop(context);
                    widget.onOpen!(
                      channel,
                      PersonLink(
                        person: widget.person,
                        directing: widget.directing,
                      ),
                    );
                  },
          ),
        },
      ),
      actions: [
        TextButton(
          focusNode: _closeFocus,
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// A person's titles, newest first, drawn as the cards the home screen
/// draws — the same artwork, the same caption, the same focus highlight.
///
/// A title the provider carries opens where a card on the home screen would.
/// One it does not is shown all the same, faded, since what a person is in is
/// the question being asked; it simply has nothing to open.
class _Filmography extends StatelessWidget {
  const _Filmography({
    required this.credits,
    required this.tmdb,
    this.firstFocus,
    this.onOpen,
  });

  final List<TmdbPersonCredit> credits;
  final TmdbDetails tmdb;

  /// The first card's node, so the dialog can put the remote on it.
  final FocusNode? firstFocus;

  /// The grid only ever opens a title; saying which list it came out of is
  /// the dialog's part, since the dialog is that list.
  final void Function(Channel channel)? onOpen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final fontScale = tmdb.library.cardFontSize.scale;
      final card = MediaCard.sizeFor(
        constraints.maxHeight,
        fontScale: fontScale,
      );
      return GridView.builder(
        padding: const EdgeInsets.only(top: 4, bottom: 4, right: 4),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: card.width,
          childAspectRatio: card.width / card.height,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: credits.length,
        itemBuilder: (context, index) {
          final credit = credits[index];
          final carried = tmdb.inLibrary(credit);
          final tile = MediaCard(
            key: Key('credit-${credit.tmdbId}'),
            keyPrefix: 'credit',
            channel: carried ?? _asChannel(credit),
            scale: card.scale,
            fontScale: fontScale,
            focusNode: index == 0 ? firstFocus : null,
            autofocus: index == 0,
            subtitle: credit.role,
            watched: carried != null && tmdb.library.isWatched(carried.url),
            progress: carried == null
                ? 0
                : tmdb.library.progressFor(carried.url)?.fraction ?? 0,
            onPlay: carried == null || onOpen == null
                ? () {}
                : () => onOpen!(carried),
          );
          if (carried != null) return tile;
          // Drained of colour as well as faded, and drawn that way whether or
          // not it is the card the remote is on: the highlight is the app's
          // green everywhere else, and a title nothing can open must not look
          // like one that is about to play.
          return Tooltip(
            message: 'Not in your library',
            child: ColorFiltered(
              colorFilter: const ColorFilter.matrix(_greyscale),
              child: Opacity(opacity: 0.35, child: tile),
            ),
          );
        },
      );
    },
  );

  /// Luminance in place of colour, by the weights the eye gives each
  /// channel, leaving a card in shades of grey.
  static const _greyscale = <double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0, //
  ];

  /// A credit dressed as a catalogue entry, so that one card draws both. Its
  /// URL is TMDB's rather than a stream: nothing plays it, and the card only
  /// ever uses it to tell one title from another.
  static Channel _asChannel(TmdbPersonCredit credit) => Channel(
    name: credit.year == null
        ? credit.title
        : '${credit.title} (${credit.year})',
    url: 'tmdb:${credit.kind.name}/${credit.tmdbId}',
    group: credit.kind == MediaKind.series ? kindLabelTv : 'Film',
    logo: tmdbImageUrl(credit.posterPath),
    kind: credit.kind,
    metadata: {if (credit.rating != null) 'rating': '${credit.rating}'},
  );
}
