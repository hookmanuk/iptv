import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'channel.dart';
import 'favorite_tile.dart';
import 'media_info_dialog.dart';
import 'tmdb_details.dart';
import 'tmdb_people.dart';

/// One item in a home-screen row: artwork, a name and whatever the row has to
/// say about it — how far through it is, what it scored, whether it is
/// watched.
///
/// It is the row equivalent of [FavoriteTile], which the favourites row keeps
/// so that reordering still works from it; everything else on the home screen
/// is a card.
class MediaCard extends StatefulWidget {
  const MediaCard({
    super.key,
    required this.channel,
    required this.onPlay,
    this.favorite = false,
    this.onToggleFavorite,
    this.onMenu,
    this.onLeftEdge,
    this.onRightEdge,
    this.onArrowUp,
    this.onArrowDown,
    this.subtitle,
    this.watchLabel,
    this.watched = false,
    this.progress = 0,
    this.autofocus = false,
    this.focusNode,
    this.onMoveBy,
    this.icons = true,
    this.scale = 1,
    this.fontScale = 1,
    this.keyPrefix = 'card',
    this.details,
    this.greyedOut = false,
    this.expanded = false,
    this.expandedContent,
    this.preload = false,
    this.onPreload,
    this.rasterWarmup,
    this.onKeyboardNavigation,
    this.onFocused,
  });

  final Channel channel;
  final VoidCallback onPlay;

  /// The star, for a channel that can carry one. Films and series cannot, so
  /// their cards leave the corner of the icon line empty.
  final bool favorite;
  final VoidCallback? onToggleFavorite;

  /// Opens the card's menu — the remote's menu button, a long press, or a
  /// right-click — as a row in the browser does.
  final VoidCallback? onMenu;

  /// Supplied to the first card in a row: left from there leads out of the
  /// rows to the channel browser rather than nowhere.
  final VoidCallback? onLeftEdge;

  /// Supplied to the last card in a row: right from there has nothing further
  /// along to reach, so the row answers rather than handing the highlight
  /// down to the row below, which is not what right means.
  final VoidCallback? onRightEdge;

  /// Supplied to every card on the home screen: Up leaves this row for the
  /// row above rather than for whichever card happens to sit over this one.
  final VoidCallback? onArrowUp;

  /// The same for Down, and what stops the highlight escaping into the
  /// catalogue sidebar from the final row, where it is given an empty answer.
  final VoidCallback? onArrowDown;

  /// Written under the name in place of the category — the series an episode
  /// came out of, or what a title was recommended from.
  final String? subtitle;

  /// Series progress shown beside the rating in the card's status row. Kept
  /// out of [subtitle] so the genre/category beneath the title is not lost.
  final String? watchLabel;

  final bool watched;
  final double progress;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Where the card's certificate comes from. It asks as it is built and is
  /// told when the answer lands, so a row fills its certificates in as it
  /// settles rather than waiting on them. Null where TMDB is unconfigured.
  final TmdbDetails? details;

  /// A saved TMDB title which is not in the IPTV catalogue yet keeps its
  /// artwork visible, but drained of colour until a catalogue match appears.
  final bool greyedOut;

  /// Whether this is the row's leading, active title. On-demand home rows
  /// make that card wider and replace its compact caption with the same rich
  /// information the title's details view carries.
  final bool expanded;
  final Widget? expandedContent;

  /// Fetches metadata for the next card without building an invisible image
  /// tree while the carousel is animating.
  final bool preload;
  final ValueChanged<BuildContext>? onPreload;

  /// A nearly transparent image-only layer for a prefetched wide backdrop.
  /// It lets the GPU upload and raster the image while the row is idle, with
  /// far less layout work than an offstage copy of the complete card.
  final Widget? rasterWarmup;

  /// Lets desktop rows opt into their remote-style treatment only after a
  /// directional-key action, not after a mouse click or hover.
  final VoidCallback? onKeyboardNavigation;

  /// Tells the row that this card became active. The row uses the index to
  /// resize it and align its left edge with the start of the carousel.
  final VoidCallback? onFocused;

  /// Moves this card's channel [delta] places through the favourites, which
  /// Shift with an arrow key does without turning reorder mode on. Null for
  /// every row but the favourites, whose order is the only one to edit.
  final ValueChanged<int>? onMoveBy;

  /// Whether the caption carries its line of icons. The favourites row turns
  /// it off: every card there is a live channel, which has no score and no
  /// kind worth naming, and a star on one would only repeat the heading it
  /// sits under.
  final bool icons;

  /// How much of the full card size this one is drawn at. Everything written
  /// on a card scales with it, so a short window carries smaller cards rather
  /// than the same cards with the poster cropped out of them.
  final double scale;
  final double fontScale;

  /// What the card stands for, in the key its content carries: a favourite,
  /// or one more title from a list.
  final String keyPrefix;

  /// The size a card is drawn at where the screen has room for it. Cards are
  /// one fixed size within a screen, so the rows line up down it and a lazy
  /// list can scroll to a card it has not built yet.
  ///
  /// The height is the artwork's: a poster is two parts wide to three tall,
  /// so it fills the card's width edge to edge, and the name and the icons
  /// under it make up the rest.
  static const width = 320.0;
  static const posterRatio = 1.5;

  /// The caption under the artwork, sized from its parts rather than guessed
  /// at: two lines for the name whether it needs them or not, one for the
  /// category, and one for the icons. Reserving the second line is what lines
  /// the categories and the icons of a row of cards up with each other.
  static const titleLines = 2;
  static const titleSize = 19.0;
  static const titleLeading = 1.15;
  static const subtitleSize = 15.0;
  static const subtitleLeading = 1.3;
  static const iconRowHeight = 44.0;
  static const captionTop = 6.0;
  static const titleHeight = titleSize * titleLeading * titleLines;
  static const captionHeight =
      captionTop +
      titleHeight +
      subtitleSize * subtitleLeading +
      iconRowHeight +
      // The foot of the card is as clear as its head: the same margin the
      // artwork keeps from the card's edges.
      posterInset;

  /// The margin around the artwork — a twentieth of the card's width — so the
  /// picture sits on the card rather than running off its edges. The card is
  /// that much taller for it, which keeps the poster's own shape exact.
  static const posterInset = width * 0.05;

  /// The height of a card whose artwork is square rather than a poster, which
  /// is what the favourites row — live channels, badges and not posters — is
  /// built to. It carries no icon line either, so that comes off as well.
  static const squareHeight = width + captionHeight - iconRowHeight;
  static const _posterWidth = width - posterInset * 2;
  static const height =
      _posterWidth * posterRatio + posterInset * 2 + captionHeight;

  /// The card size a screen [viewport] pixels tall can carry: the full size
  /// where there is room for a row and the heading above it, and the same
  /// card in proportion where there is not — a card taller than the screen
  /// would push the heading off the top the moment it took the focus.
  static double extraCaptionHeight(double fontScale) =>
      (titleHeight + subtitleSize * subtitleLeading) * (fontScale - 1);

  static double squareHeightFor(double fontScale) =>
      squareHeight + extraCaptionHeight(fontScale);

  static ({double width, double height, double scale}) sizeFor(
    double viewport, {
    double fontScale = 1,
  }) {
    final scale = (viewport * 0.62 / height).clamp(0.45, 1.0) * 0.9;
    return (
      width: width * scale,
      height: (height + extraCaptionHeight(fontScale)) * scale,
      scale: scale,
    );
  }

  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> {
  /// A focused card asks the outer home-screen viewport to reveal this much
  /// above it as well. That space belongs to the row heading, so moving up a
  /// row never leaves its title just beyond the top of the screen.
  static const _rowHeadingRevealExtent = 36.0;

  bool _focused = false;
  bool _hovering = false;
  String? _certificate;
  bool _expandedArtworkReady = false;
  Timer? _preloadTimer;

  @override
  void initState() {
    super.initState();
    _certificate = widget.details?.certificateFor(
      widget.channel,
      request: true,
    );
    if (widget.preload) _preload();
    widget.details?.addListener(_onDetails);
  }

  @override
  void didUpdateWidget(MediaCard old) {
    super.didUpdateWidget(old);
    if (!old.expanded && widget.expanded) _expandedArtworkReady = false;
    if (old.details != widget.details ||
        old.channel.url != widget.channel.url) {
      old.details?.removeListener(_onDetails);
      widget.details?.addListener(_onDetails);
      _certificate = widget.details?.certificateFor(
        widget.channel,
        request: true,
      );
    }
    if (!old.preload && widget.preload) _preload();
  }

  @override
  void dispose() {
    _preloadTimer?.cancel();
    widget.details?.removeListener(_onDetails);
    super.dispose();
  }

  /// A lookup has answered somewhere. Only the card whose own certificate
  /// changed rebuilds; the rest of the row is left alone.
  void _onDetails() {
    final certificate = widget.details?.certificateFor(widget.channel);
    if (certificate == _certificate || !mounted) return;
    setState(() => _certificate = certificate);
  }

  void _preload() {
    // Let the current card finish its width transition before decoding the
    // next wide backdrop on a constrained TV device.
    _preloadTimer?.cancel();
    _preloadTimer = Timer(const Duration(milliseconds: 260), () {
      if (mounted && widget.preload) widget.onPreload?.call(context);
    });
  }

  void _onFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (!focused) return;
    widget.onFocused?.call();
    // Both the row and the page scroll, and showOnScreen walks every viewport
    // above the card, moving each only as far as it has to. A card as tall as
    // this one is centred instead would push the heading off the top of the
    // screen the moment it took the focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focused) return;
      // A leading carousel card is positioned by MediaRow's exact horizontal
      // scroll target. showOnScreen also scrolls horizontally, but derives its
      // amount from the desktop window bounds, so the two animations disagree
      // by a different amount at each window size.
      if (widget.expanded) return;
      final renderObject = context.findRenderObject();
      final bounds = renderObject?.paintBounds;
      renderObject?.showOnScreen(
        rect: bounds == null
            ? null
            : Rect.fromLTRB(
                bounds.left,
                bounds.top - _rowHeadingRevealExtent,
                bounds.right,
                bounds.bottom,
              ),
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      widget.onKeyboardNavigation?.call();
    }
    if (widget.onMenu != null &&
        (key == LogicalKeyboardKey.contextMenu ||
            key == LogicalKeyboardKey.gameButtonY)) {
      widget.onMenu!();
      return KeyEventResult.handled;
    }
    // Shift with an arrow key moves a favourite along its row there and then,
    // without reorder mode. Up and down have no second row to move it to.
    final move = widget.onMoveBy;
    if (move != null && HardwareKeyboard.instance.isShiftPressed) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        move(-1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        move(1);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft && widget.onLeftEdge != null) {
      widget.onLeftEdge!();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight && widget.onRightEdge != null) {
      widget.onRightEdge!();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && widget.onArrowUp != null) {
      widget.onArrowUp!();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && widget.onArrowDown != null) {
      widget.onArrowDown!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final highlighted = _focused || _hovering;
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Container(
        decoration: BoxDecoration(
          color: highlighted
              ? const Color(0xFF22352F)
              : const Color(0xFF161D27),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _focused ? colors.primary : Colors.transparent,
            width: 2,
          ),
        ),
        // The key handler sits above the ink well's own focus node so the
        // menu button and the left edge are seen before traversal moves off.
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              autofocus: widget.autofocus,
              focusNode: widget.focusNode,
              onFocusChange: _onFocusChange,
              onHover: (hovering) => setState(() => _hovering = hovering),
              onTap: widget.onPlay,
              onLongPress: widget.onMenu,
              onSecondaryTap: widget.onMenu,
              child: Stack(
                // Named once here, around both the compact and the expanded
                // content, so an expanded card still showing its compact
                // underlay is still one card.
                key: ValueKey('${widget.keyPrefix}-${widget.channel.url}'),
                fit: StackFit.expand,
                children: [
                  // The parent row already animates this card's width. Cross-
                  // fading a compact poster and wide backdrop here as well
                  // means compositing two full image trees for every move.
                  if (widget.expanded && widget.expandedContent != null) ...[
                    // Keep the already-painted compact card visible until
                    // the first expanded artwork frame arrives. This avoids a
                    // grey placeholder when a backdrop is cold.
                    Align(
                      alignment: Alignment.center,
                      child: SizedBox(
                        // The parent is widening, but this underlay is the
                        // original poster card. Keep its native width so a
                        // portrait is never zoomed while it waits to fade.
                        width: MediaCard.width * widget.scale,
                        child: KeyedSubtree(
                          key: const ValueKey('compact-underlay'),
                          child: _content(colors),
                        ),
                      ),
                    ),
                    NotificationListener<HomePreviewArtworkReady>(
                      onNotification: (_) {
                        if (!_expandedArtworkReady) {
                          setState(() => _expandedArtworkReady = true);
                        }
                        return true;
                      },
                      child: AnimatedOpacity(
                        opacity: _expandedArtworkReady ? 1 : 0,
                        duration: const Duration(milliseconds: 100),
                        child: KeyedSubtree(
                          key: const ValueKey('expanded'),
                          child: widget.expandedContent!,
                        ),
                      ),
                    ),
                  ] else
                    KeyedSubtree(
                      key: const ValueKey('compact'),
                      child: _content(colors),
                    ),
                  if (!widget.expanded && widget.rasterWarmup != null)
                    IgnorePointer(
                      child: Opacity(
                        // An alpha of one still causes a GPU paint, while
                        // remaining invisible to a viewer.
                        opacity: 1 / 255,
                        child: widget.rasterWarmup!,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(ColorScheme colors) {
    final channel = widget.channel;
    final rating = channel.rating;
    final live = channel.kind == MediaKind.live;
    final inset = MediaCard.posterInset * widget.scale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The artwork, inset from the card's edges: a portrait poster fills
        // what is left of them exactly.
        Expanded(
          child: Padding(
            padding: EdgeInsets.all(inset),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10 * widget.scale),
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
                    : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
                child: ColoredBox(
                  color: const Color(0xFF202A36),
                  child: live
                      // A live channel's logo is a square badge rather than a
                      // poster, so it is fitted in the middle of the space with
                      // the same margin around it that a poster has around it.
                      ? Padding(
                          padding: EdgeInsets.all(inset),
                          child: ChannelLogo(
                            channel: channel,
                            size: 52 * widget.scale,
                            label: channel.episodeLabel,
                          ),
                        )
                      // Everything else fills the space, cropped where its own
                      // shape does not match.
                      : ChannelLogo(
                          channel: channel,
                          size: 52 * widget.scale,
                          label: channel.episodeLabel,
                          fit: BoxFit.cover,
                        ),
                ),
              ),
            ),
          ),
        ),
        if (widget.progress > 0 && !widget.watched)
          Padding(
            // Lined up with the artwork above it rather than with the card.
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: LinearProgressIndicator(
              value: widget.progress,
              minHeight: 5 * widget.scale,
              backgroundColor: Colors.white24,
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            10 * widget.scale,
            MediaCard.captionTop * widget.scale,
            10 * widget.scale,
            inset,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Always two lines of room, so that a one-line name does not
              // pull the category and the icons up the card while the card
              // beside it holds them lower. A shorter name sits in the middle
              // of the space rather than at the top of it.
              SizedBox(
                height: MediaCard.titleHeight * widget.scale * widget.fontScale,
                child: Center(
                  child: Text(
                    channel.name,
                    maxLines: MediaCard.titleLines,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize:
                          MediaCard.titleSize * widget.scale * widget.fontScale,
                      height: MediaCard.titleLeading,
                      fontWeight: _focused ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
              Text(
                widget.subtitle ?? channel.group,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize:
                      MediaCard.subtitleSize * widget.scale * widget.fontScale,
                  height: MediaCard.subtitleLeading,
                  color: Colors.white60,
                ),
              ),
              // What used to sit over the artwork has a line of its own under
              // the name, so nothing is written across the picture. They read
              // as one group rather than as corners, so they sit together in
              // the middle of it. The line is as tall whether or not there is
              // a star on it, so that the card's foot stays where it is.
              if (widget.icons)
                SizedBox(
                  height: MediaCard.iconRowHeight * widget.scale,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_certificate case final certificate?) ...[
                        CertificateBadge(
                          certificate: certificate,
                          scale: widget.scale * widget.fontScale,
                        ),
                        SizedBox(width: 8 * widget.scale),
                      ],
                      if (rating != null) ...[
                        Icon(
                          Icons.star_rounded,
                          size: 18 * widget.scale,
                          color: colors.primary,
                        ),
                        SizedBox(width: 3 * widget.scale),
                        Text(
                          formatRating(rating),
                          style: TextStyle(
                            fontSize: 16 * widget.scale * widget.fontScale,
                            fontWeight: FontWeight.w600,
                            color: colors.primary,
                          ),
                        ),
                      ],
                      if (widget.watchLabel case final label?) ...[
                        if (rating != null) SizedBox(width: 12 * widget.scale),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16 * widget.scale * widget.fontScale,
                              color: Colors.white60,
                            ),
                          ),
                        ),
                      ],
                      if (widget.watched) ...[
                        if (rating != null ||
                            widget.watchLabel != null ||
                            _certificate != null)
                          SizedBox(width: 12 * widget.scale),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 18 * widget.scale,
                          color: colors.primary,
                        ),
                      ],
                      SizedBox(width: 4 * widget.scale),
                      // Touch and mouse keep a direct favourite action; a remote
                      // gets one stop per card and reaches the star from the menu.
                      if (widget.onToggleFavorite case final toggle?)
                        ExcludeFocus(
                          child: IconButton(
                            tooltip: widget.favorite
                                ? 'Remove favourite'
                                : 'Add favourite',
                            onPressed: toggle,
                            style: IconButton.styleFrom(
                              minimumSize: Size.square(
                                MediaCard.iconRowHeight * widget.scale,
                              ),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            iconSize: 24 * widget.scale,
                            icon: Icon(
                              widget.favorite
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              color: widget.favorite
                                  ? colors.primary
                                  : Colors.white38,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Asks a row to bounce, which is what the end of it answers with: there is
/// nothing further along to move to, so the row gives and comes back rather
/// than handing the highlight to the row below.
class RowBounce extends ChangeNotifier {
  void bounce() => notifyListeners();
}

/// Builds one card in a home row. For on-demand rows [active] marks the card
/// occupying the expanded leading position and [onFocused] promotes another
/// card into that position when the remote reaches it.
typedef MediaRowItemBuilder =
    Widget Function(
      BuildContext context,
      int index,
      bool active,
      bool preload,
      VoidCallback onFocused,
    );

/// One horizontally scrolling row of the home screen: a heading and the cards
/// under it, or a line of text where the row has nothing to show yet.
///
/// The list is built lazily, so a row drawn from a catalogue of thousands
/// costs only the cards on screen.
class MediaRow extends StatefulWidget {
  const MediaRow({
    super.key,
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.titleTrailing,
    this.trailing,
    this.message,
    this.child,
    this.loading = false,
    this.onRetry,
    this.height = MediaCard.height,
    this.controller,
    this.bounce,
    this.leadingActive = false,
    this.itemExtent = MediaCard.width,
    this.activeExtent = MediaCard.width,
  });

  final String title;
  final int itemCount;
  final MediaRowItemBuilder itemBuilder;

  /// A control shown immediately after this row's title.
  final Widget? titleTrailing;

  /// A control that belongs to this row's heading, such as the Done button
  /// that leaves reorder mode.
  final Widget? trailing;

  /// Shown in place of the cards: why the row is empty, or what went wrong.
  final String? message;

  /// Shown in place of the cards where a row has more to say than a line of
  /// text — the invitation to star something, in an empty favourites row.
  final Widget? child;
  final bool loading;

  /// Offered under [message] where the row failed and asking again may work.
  final VoidCallback? onRetry;
  final double height;

  /// Where the row is scrolled to, kept outside it so that leaving the home
  /// screen and coming back can put it where it was.
  final ScrollController? controller;

  /// Rung when the highlight has run out of row. Answered with the same give
  /// and rebound a touchscreen shows at the end of a list.
  final RowBounce? bounce;

  /// On-demand rows keep the focused card expanded at the leading edge, like
  /// a TV carousel. Live rows leave this false and retain ordinary scrolling.
  final bool leadingActive;
  final double itemExtent;
  final double activeExtent;

  @override
  State<MediaRow> createState() => _MediaRowState();
}

class _MediaRowState extends State<MediaRow>
    with SingleTickerProviderStateMixin {
  /// How far the row gives at its end, and for how long. Short enough to be
  /// over before a held button's next repeat lands, so running along a row
  /// does not queue bounces up behind itself.
  static const _bounceDistance = 26.0;
  static const _bounceDuration = Duration(milliseconds: 260);

  /// Out and back: away quickly, as if the row were being pulled, then
  /// settling back over rather more of the time than it left in.
  static final _bounceCurve = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 0.0,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 38,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 0.0,
      ).chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 62,
    ),
  ]);

  /// Made here rather than where it is declared: a lazy field would only be
  /// made when something first reached for it, which for a row that was never
  /// bounced is its own dispose, by which time there is no ticker to be had.
  late final AnimationController _bounceController;
  int _activeIndex = 0;
  bool _rowFocused = false;

  @override
  void initState() {
    super.initState();
    _bounceController = AnimationController(
      vsync: this,
      duration: _bounceDuration,
    );
    widget.bounce?.addListener(_bounce);
  }

  @override
  void didUpdateWidget(MediaRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bounce != widget.bounce) {
      oldWidget.bounce?.removeListener(_bounce);
      widget.bounce?.addListener(_bounce);
    }
    if (_activeIndex >= widget.itemCount) {
      _activeIndex = widget.itemCount == 0 ? 0 : widget.itemCount - 1;
    }
  }

  @override
  void dispose() {
    widget.bounce?.removeListener(_bounce);
    _bounceController.dispose();
    super.dispose();
  }

  void _bounce() => _bounceController.forward(from: 0);

  void _onRowFocus(bool focused) {
    if (_rowFocused == focused) return;
    setState(() {
      _rowFocused = focused;
      // Vertical navigation enters a row at its leading card. Resetting the
      // active carousel index here makes that card the expanded one as well,
      // rather than restoring a previously active card farther along it.
      if (focused && widget.leadingActive) _activeIndex = 0;
    });
  }

  void _activate(int index) {
    if (!widget.leadingActive || index == _activeIndex) return;
    setState(() => _activeIndex = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // MediaCard also reveals the row heading after this frame. Align on the
      // following one so that its generic showOnScreen request cannot replace
      // the carousel's stronger promise that the active card starts the row.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final controller = widget.controller;
        if (controller == null || !controller.hasClients) return;
        controller.animateTo(
          (index * widget.itemExtent).clamp(
            controller.position.minScrollExtent,
            controller.position.maxScrollExtent,
          ),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      });
    });
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: _onRowFocus,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.title,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          letterSpacing: 2,
                          color: Colors.white54,
                        ),
                      ),
                    ),
                    if (widget.titleTrailing != null) ...[
                      const SizedBox(width: 6),
                      widget.titleTrailing!,
                    ],
                  ],
                ),
              ),
              ?widget.trailing,
            ],
          ),
        ),
        if (widget.loading)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (widget.child != null)
          widget.child!
        else if (widget.message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 24, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.message!,
                  style: const TextStyle(color: Colors.white54, height: 1.5),
                ),
                if (widget.onRetry != null)
                  TextButton.icon(
                    onPressed: widget.onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Try again'),
                  ),
              ],
            ),
          )
        else
          SizedBox(
            height: widget.height,
            // The row itself is what gives at its end, cards and all, so the
            // whole of it is moved rather than the list scrolled: a list that
            // is already at its end has nowhere to scroll to.
            child: AnimatedBuilder(
              animation: _bounceController,
              builder: (context, child) => Transform.translate(
                offset: Offset(
                  -_bounceDistance * _bounceCurve.evaluate(_bounceController),
                  0,
                ),
                child: child,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) => ListView.builder(
                  controller: widget.controller,
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.only(
                    left: 12,
                    right: widget.leadingActive && _rowFocused
                        ? (constraints.maxWidth - widget.activeExtent - 12)
                              .clamp(12.0, double.infinity)
                        : 12,
                  ),
                  // A remote moves the focus along the row, which only reaches
                  // One compact card beyond the viewport is enough for remote
                  // navigation. Keeping more alive makes a Fire Stick decode
                  // artwork it cannot show yet.
                  cacheExtent: 180,
                  itemCount: widget.itemCount,
                  itemBuilder: (context, index) => widget.itemBuilder(
                    context,
                    index,
                    widget.leadingActive &&
                        _rowFocused &&
                        index == _activeIndex,
                    widget.leadingActive &&
                        ((!_rowFocused && index < 3) ||
                            (_rowFocused &&
                                index > _activeIndex &&
                                index <= _activeIndex + 3)),
                    () => _activate(index),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
