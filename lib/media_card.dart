import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'channel.dart';
import 'favorite_tile.dart';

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
    required this.favorite,
    required this.onPlay,
    required this.onToggleFavorite,
    this.onMenu,
    this.onLeftEdge,
    this.subtitle,
    this.favoriteTooltip,
    this.watched = false,
    this.progress = 0,
    this.autofocus = false,
    this.focusNode,
    this.onMoveBy,
    this.scale = 1,
    this.keyPrefix = 'card',
  });

  final Channel channel;
  final bool favorite;
  final VoidCallback onPlay;
  final VoidCallback onToggleFavorite;

  /// Opens the card's menu — the remote's menu button, a long press, or a
  /// right-click — as a row in the browser does.
  final VoidCallback? onMenu;

  /// Supplied to the first card in a row: left from there leads out of the
  /// rows to the channel browser rather than nowhere.
  final VoidCallback? onLeftEdge;

  /// Written under the name in place of the category — the series an episode
  /// came out of, or what a title was recommended from.
  final String? subtitle;

  /// Overrides the star's wording, so an episode can say that the star acts
  /// on the whole series.
  final String? favoriteTooltip;
  final bool watched;
  final double progress;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Moves this card's channel [delta] places through the favourites, which
  /// Shift with an arrow key does without turning reorder mode on. Null for
  /// every row but the favourites, whose order is the only one to edit.
  final ValueChanged<int>? onMoveBy;

  /// How much of the full card size this one is drawn at. Everything written
  /// on a card scales with it, so a short window carries smaller cards rather
  /// than the same cards with the poster cropped out of them.
  final double scale;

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
      captionTop + titleHeight + subtitleSize * subtitleLeading + iconRowHeight;

  /// The margin around the artwork — a twentieth of the card's width — so the
  /// picture sits on the card rather than running off its edges. The card is
  /// that much taller for it, which keeps the poster's own shape exact.
  static const posterInset = width * 0.05;
  static const _posterWidth = width - posterInset * 2;
  static const height =
      _posterWidth * posterRatio + posterInset * 2 + captionHeight;

  /// The card size a screen [viewport] pixels tall can carry: the full size
  /// where there is room for a row and the heading above it, and the same
  /// card in proportion where there is not — a card taller than the screen
  /// would push the heading off the top the moment it took the focus.
  static ({double width, double height, double scale}) sizeFor(
    double viewport,
  ) {
    final scale = (viewport * 0.62 / height).clamp(0.45, 1.0);
    return (width: width * scale, height: height * scale, scale: scale);
  }

  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> {
  bool _focused = false;
  bool _hovering = false;

  void _onFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (!focused) return;
    // Both the row and the page scroll, and showOnScreen walks every viewport
    // above the card, moving each only as far as it has to. A card as tall as
    // this one is centred instead would push the heading off the top of the
    // screen the moment it took the focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.findRenderObject()?.showOnScreen(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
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
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final highlighted = _focused || _hovering;
    return Padding(
      padding: const EdgeInsets.all(4),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: highlighted
              ? const Color(0xFF22352F)
              : const Color(0xFF161D27),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _focused ? colors.primary : Colors.transparent,
            width: 2,
          ),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: colors.primary.withValues(alpha: 0.22),
                    blurRadius: 20,
                    spreadRadius: 1,
                  ),
                ]
              : null,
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
              child: _content(colors),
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
      key: ValueKey('${widget.keyPrefix}-${channel.url}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The artwork, inset from the card's edges: a portrait poster fills
        // what is left of them exactly.
        Expanded(
          child: Padding(
            padding: EdgeInsets.all(inset),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10 * widget.scale),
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
            6 * widget.scale,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Always two lines of room, so that a one-line name does not
              // pull the category and the icons up the card while the card
              // beside it holds them lower. A shorter name sits in the middle
              // of the space rather than at the top of it.
              SizedBox(
                height: MediaCard.titleHeight * widget.scale,
                child: Center(
                  child: Text(
                    channel.name,
                    maxLines: MediaCard.titleLines,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: MediaCard.titleSize * widget.scale,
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
                  fontSize: MediaCard.subtitleSize * widget.scale,
                  height: MediaCard.subtitleLeading,
                  color: Colors.white60,
                ),
              ),
              // What used to sit over the artwork has a line of its own under
              // the name, so nothing is written across the picture. They read
              // as one group rather than as corners, so they sit together in
              // the middle of it.
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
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
                        fontSize: 16 * widget.scale,
                        fontWeight: FontWeight.w600,
                        color: colors.primary,
                      ),
                    ),
                    SizedBox(width: 12 * widget.scale),
                  ],
                  // A series opens an episode list rather than playing, so
                  // the card says which kind of thing it is.
                  if (channel.kind != MediaKind.live)
                    Icon(
                      channel.kind == MediaKind.series
                          ? Icons.video_library_rounded
                          : Icons.movie_rounded,
                      size: 18 * widget.scale,
                      color: Colors.white54,
                    ),
                  if (widget.watched) ...[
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
                  ExcludeFocus(
                    child: IconButton(
                      tooltip:
                          widget.favoriteTooltip ??
                          (widget.favorite
                              ? 'Remove favourite'
                              : 'Add favourite'),
                      onPressed: widget.onToggleFavorite,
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
            ],
          ),
        ),
      ],
    );
  }
}

/// One horizontally scrolling row of the home screen: a heading and the cards
/// under it, or a line of text where the row has nothing to show yet.
///
/// The list is built lazily, so a row drawn from a catalogue of thousands
/// costs only the cards on screen.
class MediaRow extends StatelessWidget {
  const MediaRow({
    super.key,
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.trailing,
    this.message,
    this.child,
    this.loading = false,
    this.onRetry,
    this.height = MediaCard.height,
  });

  final String title;
  final int itemCount;
  final NullableIndexedWidgetBuilder itemBuilder;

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

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  letterSpacing: 2,
                  color: Colors.white54,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
      if (loading)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        )
      else if (child != null)
        child!
      else if (message != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message!,
                style: const TextStyle(color: Colors.white54, height: 1.5),
              ),
              if (onRetry != null)
                TextButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Try again'),
                ),
            ],
          ),
        )
      else
        SizedBox(
          height: height,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            // A remote moves the focus along the row, which only reaches
            // cards that have been built; a screenful either side of the
            // viewport keeps the next one there to move on to.
            cacheExtent: 1200,
            itemCount: itemCount,
            itemBuilder: itemBuilder,
          ),
        ),
    ],
  );
}
