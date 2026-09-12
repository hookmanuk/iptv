import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'artwork.dart';
import 'channel.dart';

/// How strongly a row was recommended, drawn as a bar: longer the nearer TMDB
/// placed it to #1, and outlined more heavily the more watched titles led to
/// it. [label] describes the same thing for screen readers and tooltips.
class RecommendationPriority {
  const RecommendationPriority({
    required this.rank,
    required this.matches,
    required this.label,
  });

  final int rank;
  final int matches;
  final String label;

  /// A single recommendation page holds twenty titles, so that is the span the
  /// bar is drawn across. A stub is always left so the lowest rank still reads
  /// as a bar rather than as nothing.
  double get fill => (1 - (rank - 1) / 20).clamp(0.12, 1.0);

  /// Two matches are already unusual, so the outline reaches its heaviest
  /// quickly rather than saving its range for counts nothing will hit.
  double get outline => (1 + (matches - 1) * 0.9).clamp(1.0, 3.0);

  /// The bar itself brightens with every watched title that led here, which
  /// carries further across a room than the width of an outline does.
  double get brightness => (0.5 + (matches - 1) * 0.25).clamp(0.5, 1.0);
}

/// A large touch target with an explicit focus ring for keyboard and TV remotes.
class ChannelTile extends StatefulWidget {
  const ChannelTile({
    super.key,
    required this.channel,
    required this.selected,
    required this.onPlay,
    this.favorite = false,
    this.onToggleFavorite,
    this.autofocus = false,
    this.focusNode,
    this.onMenu,
    this.onHighlighted,
    this.onHover,
    this.onArrowUp,
    this.onArrowDown,
    this.onArrowRight,
    this.progress = 0,
    this.watched = false,
    this.badge,
    this.subtitle,
    this.priority,
  });

  final Channel channel;
  final bool selected;
  final VoidCallback onPlay;

  /// The star, for a channel that can carry one. Films, series and episodes
  /// cannot, and their rows show none.
  final bool favorite;
  final VoidCallback? onToggleFavorite;
  final bool autofocus;

  /// Supplied for the first row so the browser can be given focus when it is
  /// shown, without waiting for an autofocus that only fires once.
  final FocusNode? focusNode;

  /// Opens the row's menu: the remote's menu button, a long press, or a
  /// right-click.
  final VoidCallback? onMenu;
  final ValueChanged<bool>? onHighlighted;
  final ValueChanged<bool>? onHover;
  final VoidCallback? onArrowUp;
  final VoidCallback? onArrowDown;

  /// Right from a row leads out of the list. Supplied only where there is
  /// something to the right of it to reach.
  final VoidCallback? onArrowRight;

  /// How far through this item the viewer got, 0 when unstarted.
  final double progress;
  final bool watched;

  /// A short label such as 'Resume' or 'Next up'.
  final String? badge;

  /// Replaces the normal provider category beneath the title when a filtered
  /// view has more useful context to show.
  final String? subtitle;

  /// Drawn in place of the subtitle for a recommended row.
  final RecommendationPriority? priority;

  @override
  State<ChannelTile> createState() => _ChannelTileState();
}

class _ChannelTileState extends State<ChannelTile> {
  bool _focused = false;

  /// A remote or a keyboard highlights a row by focusing it, and a tap has to
  /// do the same: without this, the row a finger just opened the details of
  /// was left looking untouched.
  FocusNode? _ownFocus;

  FocusNode get _focusNode => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void dispose() {
    _ownFocus?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ChannelTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The list reuses its rows as its contents change, so a focused row can
    // become a different channel without any focus change to report — which
    // is what switching between Live, Movies and Series does.
    if (_focused && widget.channel.url != oldWidget.channel.url) {
      widget.onHighlighted?.call(true);
    }
  }

  void _onFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    widget.onHighlighted?.call(focused);
    if (focused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focused) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        widget.onArrowUp != null) {
      widget.onArrowUp!();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
        widget.onArrowDown != null) {
      widget.onArrowDown!();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
        widget.onArrowRight != null) {
      widget.onArrowRight!();
      return KeyEventResult.handled;
    }
    if (widget.onMenu == null) return KeyEventResult.ignored;
    // The menu button on a TV remote, and the context-menu key on a keyboard.
    if (event.logicalKey == LogicalKeyboardKey.contextMenu ||
        event.logicalKey == LogicalKeyboardKey.gameButtonY) {
      widget.onMenu!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rating = widget.channel.rating;
    final toggle = widget.onToggleFavorite;
    final star = toggle == null
        ? null
        : IconButton(
            tooltip: widget.favorite ? 'Remove favourite' : 'Add favourite',
            onPressed: toggle,
            icon: Icon(
              widget.favorite ? Icons.star_rounded : Icons.star_outline_rounded,
              color: widget.favorite ? colors.primary : Colors.white38,
            ),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: widget.selected
              ? const Color(0xFF1B332F)
              : _focused
              ? const Color(0xFF22352F)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _focused ? colors.primary : Colors.transparent,
            width: 3,
          ),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: colors.primary.withValues(alpha: 0.18),
                    blurRadius: 16,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            clipBehavior: Clip.antiAlias,
            child: CallbackShortcuts(
              bindings: widget.onArrowUp == null
                  ? const {}
                  : {
                      const SingleActivator(LogicalKeyboardKey.arrowUp):
                          widget.onArrowUp!,
                    },
              child: InkWell(
                autofocus: widget.autofocus,
                focusNode: _focusNode,
                onFocusChange: _onFocusChange,
                onHover: widget.onHover,
                onTap: () {
                  _focusNode.requestFocus();
                  widget.onPlay();
                },
                onLongPress: widget.onMenu,
                onSecondaryTap: widget.onMenu,
                borderRadius: BorderRadius.circular(11),
                child: ConstrainedBox(
                  key: ValueKey('channel-${widget.channel.url}'),
                  constraints: const BoxConstraints(minHeight: 74),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 48,
                            height: 48,
                            child: widget.channel.logo == null
                                ? const _ChannelIcon()
                                : Artwork(
                                    widget.channel.logo!,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, _, _) =>
                                        const _ChannelIcon(),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      widget.channel.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: _focused || widget.selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  if (widget.badge != null) ...[
                                    const SizedBox(width: 8),
                                    _Badge(label: widget.badge!),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  if (widget.watched) ...[
                                    Icon(
                                      Icons.check_circle_rounded,
                                      size: 14,
                                      color: colors.primary,
                                    ),
                                    const SizedBox(width: 5),
                                  ],
                                  if (widget.priority != null)
                                    _PriorityBar(
                                      priority: widget.priority!,
                                      color: colors.primary,
                                    )
                                  else
                                    Flexible(
                                      child: Text(
                                        widget.subtitle ?? widget.channel.group,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white60,
                                        ),
                                      ),
                                    ),
                                  // The provider's score, where the catalogue
                                  // carried one, beside the category it is a
                                  // judgement of.
                                  if (rating != null) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.star_rounded,
                                      size: 14,
                                      color: colors.primary,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      formatRating(rating),
                                      style: TextStyle(
                                        color: colors.primary,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (widget.progress > 0 && !widget.watched)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 6,
                                    right: 8,
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(2),
                                    child: LinearProgressIndicator(
                                      value: widget.progress,
                                      minHeight: 3,
                                      backgroundColor: Colors.white24,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        // Touch users retain a direct favourite shortcut, but a
                        // remote gets one predictable stop per row and opens
                        // these actions with long press/menu.
                        if (star != null) ExcludeFocus(child: star),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The recommendation bar. Its length is the standing TMDB gave the title and
/// its outline is how many watched titles pointed at it, so both facts are
/// legible from across a room without a line of text to read.
class _PriorityBar extends StatelessWidget {
  const _PriorityBar({required this.priority, required this.color});

  final RecommendationPriority priority;
  final Color color;

  static const _width = 72.0;
  static const _height = 8.0;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: priority.label,
    child: Semantics(
      label: priority.label,
      child: Container(
        key: const Key('recommendation-priority'),
        width: _width,
        height: _height,
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(_height / 2),
          border: Border.all(
            color: color.withValues(alpha: 0.45),
            width: priority.outline,
          ),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: priority.fill,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.withValues(alpha: priority.brightness),
                borderRadius: BorderRadius.circular(_height / 2),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: colors.primary,
        ),
      ),
    );
  }
}

class _ChannelIcon extends StatelessWidget {
  const _ChannelIcon();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Color(0xFF202A36),
    child: Icon(Icons.tv_rounded, size: 24, color: Colors.white54),
  );
}
