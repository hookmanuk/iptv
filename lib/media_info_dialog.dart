import 'dart:async';

import 'package:flutter/material.dart';
import 'channel.dart';
import 'favorite_tile.dart';
import 'library.dart';
import 'tmdb_api.dart';
import 'tmdb_details.dart';
import 'tmdb_people.dart';
import 'xtream_api.dart';

/// What the app knows about a film or series, plus whatever the provider adds.
///
/// The local facts show straight away; the provider's description arrives
/// afterwards, and its absence is not an error worth interrupting for.
class MediaInfoDialog extends StatefulWidget {
  const MediaInfoDialog({
    super.key,
    required this.channel,
    required this.library,
    this.loader,
    this.isEpisode = false,
    this.tmdb,
    this.onOpenTitle,
  });

  final Channel channel;
  final Library library;

  /// Left null outside tests, where the real Xtream lookup is used.
  final InfoLoader? loader;
  final bool isEpisode;

  /// Who made the title and who is in it, as TMDB names them, so that each
  /// of them can be asked about. Null where TMDB is not configured.
  final TmdbDetails? tmdb;

  /// Opens a title reached from a person's filmography.
  final OpenTitle? onOpenTitle;

  @override
  State<MediaInfoDialog> createState() => _MediaInfoDialogState();
}

/// An episode's description gives away what happens in the very thing about
/// to be watched, so it is kept back unless the viewer asked for it.
bool _plotHidden(Channel channel, Library library, {required bool isEpisode}) =>
    (isEpisode || channel.metadata['episode'] == 'true') &&
    !library.showEpisodePlots;

/// Says why a description is missing, rather than leaving a gap.
Widget _hiddenPlotNote() => const Padding(
  padding: EdgeInsets.only(top: 18),
  child: Text(
    'Episode descriptions are hidden. Settings can turn them on.',
    style: TextStyle(color: Colors.white38, height: 1.5),
  ),
);

class _MediaInfoDialogState extends State<MediaInfoDialog> {
  MediaInfo? _info;
  String? _error;
  bool _loading = false;
  TmdbTitleDetails? _credits;

  @override
  void initState() {
    super.initState();
    _info = _localInfo(widget.channel);
    _load();
    _loadCredits();
  }

  /// TMDB's people and certificate. The dialog was opened deliberately, so
  /// unlike the panel this asks straight away.
  void _loadCredits() {
    final tmdb = widget.tmdb;
    if (tmdb == null || widget.isEpisode) return;
    _credits = tmdb.known(widget.channel);
    if (_credits != null) return;
    unawaited(
      tmdb.load(widget.channel).then((details) {
        if (mounted) setState(() => _credits = details);
      }),
    );
  }

  Future<void> _load() async {
    final account = widget.library.account;
    final load = widget.loader;
    if (account == null ||
        load == null ||
        widget.channel.kind == MediaKind.catchup ||
        (widget.isEpisode || widget.channel.metadata['episode'] == 'true')) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await load(account, widget.channel);
      if (mounted) {
        setState(() => _info = info.withFallback(_localInfo(widget.channel)));
      }
    } on XtreamException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to load details.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _kindLabel => switch (widget.channel.kind) {
    MediaKind.live => 'Live channel',
    MediaKind.movie =>
      widget.isEpisode || widget.channel.metadata['episode'] == 'true'
          ? 'Episode'
          : 'Film',
    MediaKind.series => 'Series',
    MediaKind.catchup => 'Catch-up programme',
  };

  String? get _watchedLabel {
    final progress = widget.library.progressFor(widget.channel.url);
    if (progress == null) return null;
    if (progress.watched) return 'Watched';
    return '${(progress.fraction * 100).round()}% watched';
  }

  /// The certificate to show: the provider's own, or TMDB's where the
  /// provider certified nothing.
  String? get _certificate =>
      _info?.certificate ??
      widget.channel.metadata['certificate'] ??
      _credits?.certificate;

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final credits = _credits;
    final rows = <(String, String)>[
      ('Type', _kindLabel),
      ('Category', widget.channel.group),
      if (_watchedLabel != null) ('Progress', _watchedLabel!),
      if (info?.released != null)
        ('Released', formatReleaseDate(info!.released!)),
      if (info?.genre != null) ('Genre', info!.genre!),
      if (info?.duration != null) ('Runtime', info!.duration!),
      // Starred so a score reads as one at a glance, the same way the
      // catalogue rows and the details panel show it.
      if (info?.rating != null)
        ('Rating', '★ ${formatRatingText(info!.rating!)}'),
      if (_certificate != null) ('Certificate', _certificate!),
      // TMDB's own people are shown under the poster, as buttons. The
      // provider's flat text stands in only where TMDB named nobody.
      if (credits?.directors.isEmpty ?? true)
        if (info?.director != null) ('Director', info!.director!),
      if (credits?.cast.isEmpty ?? true)
        if (info?.cast != null) ('Cast', info!.cast!),
    ];

    return AlertDialog(
      title: Text(widget.channel.name),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 96,
                      height: 96,
                      child: ColoredBox(
                        color: const Color(0xFF202A36),
                        child: ChannelLogo(
                          label: widget.channel.episodeLabel,
                          channel: info?.cover == null
                              ? widget.channel
                              : Channel(
                                  name: widget.channel.name,
                                  url: widget.channel.url,
                                  logo: info!.cover,
                                ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (label, value) in rows)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '$label  ',
                                    style: const TextStyle(
                                      color: Colors.white54,
                                    ),
                                  ),
                                  TextSpan(text: value),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if ((credits, widget.tmdb) case (
                final details?,
                final tmdb?,
              ) when !details.isEmpty)
                TmdbCreditsView(
                  details: details,
                  tmdb: tmdb,
                  series: widget.channel.kind == MediaKind.series,
                  onOpen: widget.onOpenTitle,
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.only(top: 18),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Text('Loading details...'),
                    ],
                  ),
                ),
              if (_plotHidden(
                widget.channel,
                widget.library,
                isEpisode: widget.isEpisode,
              ))
                _hiddenPlotNote()
              else if (info?.plot != null)
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Text(info!.plot!, style: const TextStyle(height: 1.5)),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (!_loading && _error == null && (info?.isEmpty ?? false))
                const Padding(
                  padding: EdgeInsets.only(top: 18),
                  child: Text(
                    'Your provider supplied no description for this title.',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

MediaInfo? _localInfo(Channel channel) {
  final data = channel.metadata;
  if (data.isEmpty) return null;
  return MediaInfo(
    plot: data['plot'],
    genre: data['genre'],
    cast: data['cast'],
    director: data['director'],
    released: data['released'],
    rating: data['rating'],
    certificate: data['certificate'],
    duration: data['duration'],
    cover: data['cover'],
    backdrop: data['backdrop'],
  );
}

/// The focused, expanded card used by an on-demand home row.
///
/// This deliberately is not the full details panel squeezed into a card. Its
/// artwork fills the available width, and the text is limited to the facts a
/// viewer can scan while moving along a row. Cast and crew stay in the full
/// details view opened with OK.
class HomePreviewArtworkReady extends Notification {
  const HomePreviewArtworkReady();
}

class HomeMediaPreview extends StatefulWidget {
  const HomeMediaPreview({
    super.key,
    required this.channel,
    required this.library,
    required this.summary,
    this.status,
    this.loader,
    this.infoFuture,
    this.tmdb,
    this.progress = 0,
    this.watched = false,
    this.greyedOut = false,
    this.desktop = false,
  });

  final Channel channel;
  final Library library;
  final String summary;
  final String? status;
  final InfoLoader? loader;
  final Future<MediaInfo>? infoFuture;
  final TmdbDetails? tmdb;
  final double progress;
  final bool watched;
  final bool greyedOut;
  final bool desktop;

  @override
  State<HomeMediaPreview> createState() => _HomeMediaPreviewState();
}

class _HomeMediaPreviewState extends State<HomeMediaPreview> {
  MediaInfo? _info;
  String? _tmdbBackdrop;
  String? _tmdbCertificate;
  bool _artworkReady = false;

  @override
  void initState() {
    super.initState();
    _info = _localInfo(widget.channel);
    // A preceding-card preload may already have resolved and decoded this
    // backdrop. Read that answer synchronously so the first expanded frame
    // uses it instead of briefly building the grey fallback first.
    final knownTmdb = widget.tmdb?.known(widget.channel);
    _tmdbBackdrop = knownTmdb?.backdropPath;
    _tmdbCertificate = knownTmdb?.certificate;
    final future = widget.infoFuture ?? _loadInfo();
    future?.catchError((Object _) => const MediaInfo()).then((info) {
      if (!mounted) return;
      setState(() => _info = info.withFallback(_localInfo(widget.channel)));
    });
    final tmdb = widget.tmdb;
    if (tmdb != null && TmdbDetails.supported(widget.channel)) {
      tmdb.load(widget.channel).then((details) {
        if (!mounted ||
            (details.backdropPath == _tmdbBackdrop &&
                details.certificate == _tmdbCertificate)) {
          return;
        }
        setState(() {
          _tmdbBackdrop = details.backdropPath;
          _tmdbCertificate = details.certificate;
        });
      });
    }
  }

  Future<MediaInfo>? _loadInfo() {
    final account = widget.library.account;
    final loader = widget.loader;
    if (account == null ||
        loader == null ||
        widget.channel.isEpisode ||
        widget.channel.kind == MediaKind.live ||
        widget.channel.kind == MediaKind.catchup) {
      return null;
    }
    return loader(account, widget.channel);
  }

  void _onArtworkFrame() {
    if (_artworkReady) return;
    _artworkReady = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) const HomePreviewArtworkReady().dispatch(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final info = _info;
    final colors = Theme.of(context).colorScheme;
    final certificate =
        info?.certificate ??
        channel.metadata['certificate'] ??
        _tmdbCertificate;
    final rating = info?.rating ?? channel.metadata['rating'];
    final status = widget.status;
    final facts = <String>[
      if (info?.genre != null && info!.genre != widget.summary) info.genre!,
    ];
    final subtitle = <String>[
      widget.summary,
      ...facts,
      if (status?.isNotEmpty ?? false) status!,
    ].join(' • ');
    final plot =
        _plotHidden(channel, widget.library, isEpisode: channel.isEpisode)
        ? null
        : info?.plot;
    // `backdrop_path` is a wide promotional still. A portrait is not zoomed
    // to impersonate one when a provider has no backdrop for this title.
    final backdrop = _tmdbBackdrop == null
        ? info?.backdrop
        : tmdbImageUrl(_tmdbBackdrop, size: 'w500');
    final artworkUrl = backdrop ?? info?.cover;
    final artworkChannel = artworkUrl == null
        ? channel
        : Channel(
            name: channel.name,
            url: channel.url,
            logo: artworkUrl,
            kind: channel.kind,
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final typeScale = widget.desktop ? 1.25 : 1.0;
        final titleSize = 15.0 * typeScale;
        final factSize = 8.5 * typeScale;
        final descriptionSize = 10.0 * typeScale;
        // The preview is deliberately compact enough to retain three lines at
        // every home-row size, rather than dropping the last line on a short
        // display.
        const descriptionLines = 3;
        final descriptionStyle = TextStyle(
          fontSize: descriptionSize,
          height: 1.25,
          color: Colors.white70,
        );
        final descriptionHeight = descriptionSize * 1.25 * descriptionLines;
        final hasPlot = plot != null && plot.trim().isNotEmpty;
        return ColoredBox(
          color: const Color(0xFF161D27),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ColorFiltered(
                  colorFilter: widget.greyedOut
                      ? const ColorFilter.matrix(<double>[
                          0.2126,
                          0.7152,
                          0.0722,
                          0,
                          0,
                          0.2126,
                          0.7152,
                          0.0722,
                          0,
                          0,
                          0.2126,
                          0.7152,
                          0.0722,
                          0,
                          0,
                          0,
                          0,
                          0,
                          0.62,
                          0,
                        ])
                      : const ColorFilter.mode(
                          Colors.transparent,
                          BlendMode.dst,
                        ),
                  child: ColoredBox(
                    color: const Color(0xFF202A36),
                    child: ChannelLogo(
                      channel: artworkChannel,
                      size: 64,
                      label: channel.episodeLabel,
                      fit: backdrop == null ? BoxFit.contain : BoxFit.cover,
                      cacheWidth: backdrop == null ? null : 780,
                      cacheHeight: backdrop == null ? null : 440,
                      onArtworkFrame: _onArtworkFrame,
                    ),
                  ),
                ),
              ),
              if (widget.progress > 0 && !widget.watched)
                LinearProgressIndicator(
                  value: widget.progress,
                  minHeight: 5,
                  backgroundColor: Colors.white24,
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  8,
                  12,
                  widget.desktop ? 18 : 14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: widget.desktop ? 25 : 20,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              channel.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: titleSize,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (certificate != null) ...[
                            const SizedBox(width: 5),
                            CertificateBadge(
                              certificate: certificate,
                              scale: widget.desktop ? .7 : .55,
                            ),
                          ],
                          if (rating != null && rating.trim().isNotEmpty) ...[
                            const SizedBox(width: 5),
                            Text(
                              '★ ${formatRatingText(rating)}',
                              style: TextStyle(
                                fontSize: 9 * typeScale,
                                color: Colors.white70,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 3),
                    SizedBox(
                      height: widget.desktop ? 18 : 14,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.primary,
                                fontSize: factSize,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (widget.watched) ...[
                            const SizedBox(width: 5),
                            Icon(
                              Icons.check_circle_rounded,
                              size: widget.desktop ? 15 : 12,
                              color: colors.primary,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 5),
                    SizedBox(
                      key: const Key('home-preview-description'),
                      height: descriptionHeight,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 120),
                        opacity: hasPlot ? 1 : 0,
                        child: Text(
                          plot ?? '',
                          maxLines: descriptionLines,
                          overflow: TextOverflow.ellipsis,
                          style: descriptionStyle,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Persistent details shown beside the catalogue while a film, series or
/// episode is highlighted.
class MediaInfoPanel extends StatefulWidget {
  const MediaInfoPanel({
    super.key,
    required this.channel,
    required this.library,
    this.loader,
    this.isEpisode = false,
    this.recommendation,
    this.actions,
    this.tmdb,
    this.onOpenTitle,
  });

  final Channel channel;
  final Library library;
  final InfoLoader? loader;
  final bool isEpisode;

  /// Who made the title and who is in it, as TMDB names them. Null where
  /// TMDB is not configured.
  final TmdbDetails? tmdb;

  /// Opens a title reached from a person's filmography.
  final OpenTitle? onOpenTitle;

  /// Why the Recommended category is offering this title, as the row's bar
  /// spells it out in words. Null everywhere else.
  final String? recommendation;

  /// What can be done with the title, under everything said about it: the
  /// Play button of the home screen's details view. Null where the panel only
  /// describes what is highlighted somewhere else.
  final Widget? actions;

  /// How long a title has to stay highlighted before TMDB is asked about it.
  /// Holding a direction button walks the whole catalogue a panel at a time,
  /// and none of those are titles the viewer stopped at.
  static const creditsDelay = Duration(milliseconds: 400);

  @override
  State<MediaInfoPanel> createState() => _MediaInfoPanelState();
}

class _MediaInfoPanelState extends State<MediaInfoPanel> {
  MediaInfo? _info;
  bool _loading = false;
  TmdbTitleDetails? _credits;
  Timer? _creditsDelay;

  @override
  void initState() {
    super.initState();
    _info = _localInfo(widget.channel);
    _loadCredits();
    final account = widget.library.account;
    final loader = widget.loader;
    if (account != null &&
        loader != null &&
        !widget.isEpisode &&
        widget.channel.metadata['episode'] != 'true') {
      _loading = true;
      loader(account, widget.channel)
          .catchError((Object _) => const MediaInfo())
          .then((info) {
            if (mounted) {
              setState(
                () => _info = info.withFallback(_localInfo(widget.channel)),
              );
            }
          })
          .whenComplete(() {
            if (mounted) setState(() => _loading = false);
          });
    }
  }

  /// TMDB's people and certificate. Anything already known shows at once;
  /// anything that has to be fetched waits for the highlight to settle.
  void _loadCredits() {
    final tmdb = widget.tmdb;
    if (tmdb == null || widget.isEpisode) return;
    _credits = tmdb.known(widget.channel);
    if (_credits != null) return;
    _creditsDelay = Timer(MediaInfoPanel.creditsDelay, () {
      unawaited(
        tmdb.load(widget.channel).then((details) {
          if (!mounted) return;
          setState(() => _credits = details);
        }),
      );
    });
  }

  @override
  void dispose() {
    _creditsDelay?.cancel();
    super.dispose();
  }

  /// The certificate to show: the provider's own, or TMDB's where the
  /// provider certified nothing.
  String? get _certificate =>
      _info?.certificate ??
      widget.channel.metadata['certificate'] ??
      _credits?.certificate;

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final info = _info;
    final credits = _credits;
    final certificate = _certificate;
    final facts = [
      if (info?.released != null) formatReleaseDate(info!.released!),
      if (info?.genre != null) info!.genre!,
      if (info?.duration != null) info!.duration!,
      if (info?.rating != null) '★ ${formatRatingText(info!.rating!)}',
    ];
    return ColoredBox(
      color: const Color(0xFF0C1017),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.isEpisode || channel.metadata['episode'] == 'true'
                      ? 'EPISODE INFO'
                      : channel.kind == MediaKind.series
                      ? 'SERIES INFO'
                      : 'MOVIE INFO',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    letterSpacing: 2,
                    color: Colors.white54,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  channel.name,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (widget.recommendation != null) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _RecommendationNote(label: widget.recommendation!),
                  ),
                ],
                // Directly under the name, rather than after everything said
                // about the title: a long description would otherwise push
                // the one thing there is to do here off the screen, and
                // reaching it would scroll the name away.
                if (widget.actions != null) ...[
                  const SizedBox(height: 14),
                  widget.actions!,
                ],
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: 180,
                        height: 260,
                        child: ColoredBox(
                          color: const Color(0xFF202A36),
                          child: ChannelLogo(
                            size: 56,
                            // Providers rarely illustrate an episode, so the
                            // poster names it instead of standing empty.
                            label: channel.episodeLabel,
                            channel: info?.cover == null
                                ? channel
                                : Channel(
                                    name: channel.name,
                                    url: channel.url,
                                    logo: info!.cover,
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (facts.isNotEmpty || certificate != null)
                            Row(
                              children: [
                                if (certificate != null) ...[
                                  CertificateBadge(certificate: certificate),
                                  const SizedBox(width: 10),
                                ],
                                Flexible(
                                  child: Text(
                                    facts.join('  •  '),
                                    style: const TextStyle(
                                      color: Colors.white70,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          if (_plotHidden(
                            channel,
                            widget.library,
                            isEpisode: widget.isEpisode,
                          ))
                            _hiddenPlotNote()
                          else if (info?.plot != null) ...[
                            const SizedBox(height: 18),
                            Text(
                              info!.plot!,
                              style: const TextStyle(
                                height: 1.55,
                                fontSize: 16,
                              ),
                            ),
                          ],
                          if ((credits, widget.tmdb)
                              case (final details?, final tmdb?)
                              when details.directors.isNotEmpty ||
                                  details.cast.isNotEmpty)
                            TmdbCreditsView(
                              details: details,
                              tmdb: tmdb,
                              series: channel.kind == MediaKind.series,
                              onOpen: widget.onOpenTitle,
                            ),
                          if (_loading) ...[
                            const SizedBox(height: 18),
                            const LinearProgressIndicator(),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The standing behind a recommended title, in the words the row's bar shows
/// as its tooltip.
class _RecommendationNote extends StatelessWidget {
  const _RecommendationNote({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const Key('recommendation-note'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.recommend_rounded, size: 16, color: colors.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
