import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'artwork.dart';
import 'channel.dart';

/// The logo for a channel, falling back to a generic icon when a playlist
/// supplies no artwork or the artwork fails to load.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({
    super.key,
    required this.channel,
    this.size = 34,
    this.label,
    this.fit = BoxFit.contain,
    this.cacheWidth,
    this.cacheHeight,
    this.onArtworkFrame,
  });
  final Channel channel;
  final double size;

  /// How the artwork meets the space it is given. Fitted inside it by
  /// default; a card that wants the picture edge to edge asks for
  /// [BoxFit.cover] and accepts the crop that comes with it.
  final BoxFit fit;
  final int? cacheWidth;
  final int? cacheHeight;
  final VoidCallback? onArtworkFrame;

  /// Written under the icon where there is no artwork — an episode's `S01E02`,
  /// which providers seldom illustrate — so the space says something.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(Icons.tv_rounded, size: size, color: Colors.white54);
    final fallback = label == null
        ? icon
        : Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon,
              SizedBox(height: size * 0.2),
              Text(
                label!,
                maxLines: 1,
                style: TextStyle(
                  fontSize: size * 0.5,
                  height: 1,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
            ],
          );
    if (channel.logo == null) {
      onArtworkFrame?.call();
      return fallback;
    }
    return Artwork(
      channel.logo!,
      fit: fit,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
      onFrame: onArtworkFrame,
      errorBuilder: (_, _, _) {
        onArtworkFrame?.call();
        return fallback;
      },
    );
  }
}

/// A favourite channel shown as a large icon-and-text tile.
///
/// Reordering is reachable from every input the app supports:
///
///  * TV remote and keyboard: with reorder mode on, OK/Enter picks the tile up,
///    the directional buttons move it, and OK/Enter or Back puts it down.
///  * Keyboard shortcut: Shift with an arrow key moves the focused tile
///    straight away, without turning reorder mode on first.
///  * Touch and mouse: long-press and drag onto another tile, or tap the arrow
///    buttons each tile shows in reorder mode.
class FavoriteTile extends StatefulWidget {
  const FavoriteTile({
    super.key,
    required this.channel,
    required this.index,
    required this.columns,
    required this.selected,
    required this.reordering,
    required this.moving,
    required this.onPlay,
    required this.onToggleFavorite,
    required this.onPickUp,
    required this.onDrop,
    required this.onMoveBy,
    required this.onMoveHere,
    this.onMenu,
    this.onLeftEdge,
    this.watchCount,
    this.autofocus = false,
    this.focusNode,
    this.scale = 1,
  });

  final Channel channel;

  /// Position in the favourites list, and the width of a grid row, so up and
  /// down can move the tile by a whole row.
  final int index;
  final int columns;
  final bool selected;

  /// Reorder mode is on for the whole grid.
  final bool reordering;

  /// This tile is the one currently picked up.
  final bool moving;
  final VoidCallback onPlay;
  final VoidCallback onToggleFavorite;
  final VoidCallback onPickUp;
  final VoidCallback onDrop;

  /// Moves this tile [delta] positions through the list.
  final ValueChanged<int> onMoveBy;

  /// Moves the tile at the given position into this tile's place.
  final ValueChanged<int> onMoveHere;

  /// Opens the tile's menu — reorder, remove, watched state. Reached with the
  /// remote's menu button, a long press, or a right-click.
  final VoidCallback? onMenu;

  /// Supplied only to the tiles in the first column: left from there leads out
  /// of the grid rather than nowhere, which is how the browser is reached.
  final VoidCallback? onLeftEdge;

  /// For a series, how many episodes are watched out of the total, shown as
  /// "5/6". Null when the series has never been opened, so its episodes are
  /// not known.
  final (int watched, int total)? watchCount;
  final bool autofocus;

  /// Supplied for the first tile, so crossing back from the channel list can
  /// land on the start of the grid rather than on the heading above it.
  final FocusNode? focusNode;

  /// How much narrower this tile is than a full-width one, from 0 to 1. The
  /// grid keeps the same number of columns when the browser opens beside it,
  /// so the tiles — and the text in them — shrink instead of the layout
  /// reflowing under the viewer.
  final double scale;

  @override
  State<FavoriteTile> createState() => _FavoriteTileState();
}

/// Half-size tiles cannot carry the app's usual 52 px icon buttons, so the
/// star and the reorder arrows shrink to fit inside one.
final _compactButton = IconButton.styleFrom(
  minimumSize: const Size(40, 40),
  padding: EdgeInsets.zero,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

class _FavoriteTileState extends State<FavoriteTile> {
  bool _focused = false;
  bool _hovering = false;

  @override
  void didUpdateWidget(covariant FavoriteTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep a tile that is being moved on screen as it travels between rows.
    if (widget.moving && widget.index != oldWidget.index) _reveal();
  }

  /// Brings the tile into view, moving each viewport above it only as far as
  /// it has to. In the home screen's favourites row the tile is tall enough
  /// that centring it would push the heading off the top of the screen.
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.findRenderObject()?.showOnScreen(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  void _onFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (focused) _reveal();
    // Dropping the tile when focus leaves avoids a picked-up tile the user can
    // no longer steer.
    if (!focused && widget.moving) widget.onDrop();
  }

  static bool _isActivate(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space;

  /// Up and down move a tile by a whole row. A single-row layout — the
  /// favourites row on the home screen — has no row above or below to move
  /// it to, so they mean nothing there rather than repeating left and right.
  int? _delta(LogicalKeyboardKey key) => switch (key) {
    LogicalKeyboardKey.arrowLeft => -1,
    LogicalKeyboardKey.arrowRight => 1,
    LogicalKeyboardKey.arrowUp => widget.columns > 1 ? -widget.columns : null,
    LogicalKeyboardKey.arrowDown => widget.columns > 1 ? widget.columns : null,
    _ => null,
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (widget.moving) {
      final delta = _delta(key);
      if (delta != null) {
        widget.onMoveBy(delta);
        return KeyEventResult.handled;
      }
      if (_isActivate(key) ||
          key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack) {
        widget.onDrop();
        return KeyEventResult.handled;
      }
      // Nothing else may act on the grid while a tile is in flight.
      return KeyEventResult.handled;
    }

    if (widget.reordering && _isActivate(key)) {
      widget.onPickUp();
      return KeyEventResult.handled;
    }

    if (widget.onMenu != null &&
        (key == LogicalKeyboardKey.contextMenu ||
            key == LogicalKeyboardKey.gameButtonY)) {
      widget.onMenu!();
      return KeyEventResult.handled;
    }

    if (HardwareKeyboard.instance.isShiftPressed) {
      final delta = _delta(key);
      if (delta != null) {
        widget.onMoveBy(delta);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.arrowLeft &&
        widget.onLeftEdge != null &&
        !widget.reordering) {
      widget.onLeftEdge!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(4),
      // Outside reorder mode a long press opens the tile's menu, so dragging
      // is only armed once reordering has been chosen from it.
      child: !widget.reordering
          ? _tile(colors, false)
          : DragTarget<int>(
              onWillAcceptWithDetails: (details) =>
                  details.data != widget.index,
              onAcceptWithDetails: (details) => widget.onMoveHere(details.data),
              builder: (context, candidate, _) => LongPressDraggable<int>(
                data: widget.index,
                delay: const Duration(milliseconds: 250),
                feedback: _DragFeedback(channel: widget.channel),
                childWhenDragging: Opacity(
                  opacity: 0.3,
                  child: _tile(colors, false),
                ),
                child: _tile(colors, candidate.isNotEmpty),
              ),
            ),
    );
  }

  Widget _tile(ColorScheme colors, bool dropTarget) {
    final highlighted = _focused || _hovering;
    final borderColor = widget.moving
        ? colors.secondary
        : _focused || dropTarget
        ? colors.primary
        : Colors.transparent;
    return AnimatedScale(
      scale: widget.moving ? 1.04 : 1,
      duration: const Duration(milliseconds: 140),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: widget.moving
              ? const Color(0xFF24413A)
              : widget.selected
              ? const Color(0xFF1B332F)
              : highlighted
              ? const Color(0xFF22352F)
              : const Color(0xFF161D27),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor, width: 2),
          boxShadow: _focused || widget.moving
              ? [
                  BoxShadow(
                    color: colors.primary.withValues(alpha: 0.22),
                    blurRadius: 20,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        // The key handler sits above the ink well's focus node so a picked-up
        // tile consumes the directional buttons before the traversal policy
        // moves focus off it.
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
              onTap: widget.moving
                  ? widget.onDrop
                  : widget.reordering
                  ? widget.onPickUp
                  : widget.onPlay,
              onLongPress: widget.reordering ? null : widget.onMenu,
              onSecondaryTap: widget.onMenu,
              child: _content(colors),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(ColorScheme colors) => Padding(
    key: ValueKey('favorite-${widget.channel.url}'),
    padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
    child: Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: ChannelLogo(
                    channel: widget.channel,
                    size: 28 * widget.scale,
                  ),
                ),
              ),
              // Touch and mouse keep a direct favourite action. Excluding it
              // from traversal keeps one predictable remote stop per tile.
              if (!widget.reordering)
                Positioned(
                  top: -8,
                  right: -8,
                  child: ExcludeFocus(
                    child: IconButton(
                      tooltip: 'Remove favourite',
                      onPressed: widget.onToggleFavorite,
                      style: _compactButton,
                      iconSize: 18,
                      icon: Icon(Icons.star_rounded, color: colors.primary),
                    ),
                  ),
                ),
              if (widget.moving)
                Positioned(
                  top: 0,
                  left: 0,
                  child: Icon(
                    Icons.open_with_rounded,
                    size: 14,
                    color: colors.secondary,
                  ),
                )
              // A series opens an episode list rather than playing, so the
              // grid says which kind of thing each tile is.
              else if (widget.channel.kind != MediaKind.live)
                Positioned(
                  bottom: 0,
                  left: 0,
                  child: Icon(
                    widget.channel.kind == MediaKind.series
                        ? Icons.video_library_rounded
                        : Icons.movie_rounded,
                    size: 12,
                    color: Colors.white54,
                  ),
                ),
            ],
          ),
        ),
        // Two lines so a longer channel name wraps rather than being cut off.
        Text(
          widget.channel.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12 * widget.scale,
            height: 1.15,
            fontWeight: _focused || widget.selected || widget.moving
                ? FontWeight.w700
                : FontWeight.w500,
          ),
        ),
        Text(
          switch (widget.watchCount) {
            (final watched, final total) => '$watched/$total watched',
            null => widget.channel.group,
          },
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 10 * widget.scale,
            height: 1.3,
            color: widget.watchCount == null ? Colors.white60 : colors.primary,
          ),
        ),
        if (widget.reordering)
          ExcludeFocus(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Move ${widget.channel.name} earlier',
                  onPressed: widget.index == 0
                      ? null
                      : () => widget.onMoveBy(-1),
                  style: _compactButton,
                  iconSize: 20,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                IconButton(
                  tooltip: 'Move ${widget.channel.name} later',
                  onPressed: () => widget.onMoveBy(1),
                  style: _compactButton,
                  iconSize: 20,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// The card that follows the pointer during a touch or mouse drag.
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.channel});
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: const Color(0xFF24413A),
      elevation: 12,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 150,
        height: 120,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colors.secondary, width: 3),
        ),
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Expanded(child: ChannelLogo(channel: channel, size: 28)),
            const SizedBox(height: 6),
            Text(
              channel.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}
