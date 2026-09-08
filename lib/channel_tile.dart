import 'package:flutter/material.dart';
import 'channel.dart';

/// A large touch target with an explicit focus ring for keyboard and TV remotes.
class ChannelTile extends StatefulWidget {
  const ChannelTile({
    super.key,
    required this.channel,
    required this.selected,
    required this.favorite,
    required this.onPlay,
    required this.onToggleFavorite,
    this.autofocus = false,
  });

  final Channel channel;
  final bool selected;
  final bool favorite;
  final VoidCallback onPlay;
  final VoidCallback onToggleFavorite;
  final bool autofocus;

  @override
  State<ChannelTile> createState() => _ChannelTileState();
}

class _ChannelTileState extends State<ChannelTile> {
  bool _focused = false;

  void _onFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (focused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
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
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            autofocus: widget.autofocus,
            onFocusChange: _onFocusChange,
            onTap: widget.onPlay,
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
                            : Image.network(
                                widget.channel.logo!,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => const _ChannelIcon(),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.channel.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: _focused || widget.selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.channel.group,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white60),
                          ),
                        ],
                      ),
                    ),
                    // Touch users retain a direct favourite action. Excluding it
                    // from traversal keeps one predictable remote stop per row.
                    ExcludeFocus(
                      child: IconButton(
                        tooltip: widget.favorite
                            ? 'Remove favourite'
                            : 'Add favourite',
                        onPressed: widget.onToggleFavorite,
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
            ),
          ),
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
