import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Draws the app's focus outline around a control that does not show one
/// clearly by itself, so a TV remote can always see where it is.
class FocusRing extends StatefulWidget {
  const FocusRing({super.key, required this.child});
  final Widget child;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _focused ? colors.primary : Colors.transparent,
            width: 3,
          ),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: colors.primary.withValues(alpha: 0.18),
                    blurRadius: 14,
                  ),
                ]
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}

/// A search box a TV remote can move across without summoning the on-screen
/// keyboard.
///
/// Directional focus stops on the box itself. OK/Enter — or a tap — starts
/// editing and only then opens the keyboard. Finishing, with Done, Back or
/// Escape, closes the keyboard and leaves focus on the box the user stepped
/// onto, rather than letting it jump to the next control.
class RemoteSearchField extends StatefulWidget {
  const RemoteSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;

  @override
  State<RemoteSearchField> createState() => _RemoteSearchFieldState();
}

class _RemoteSearchFieldState extends State<RemoteSearchField> {
  /// The traversal stop. Focus rests here while the user is only passing by.
  final _stop = FocusNode(debugLabel: 'search');

  /// The text field's own node, kept out of traversal so that focus can never
  /// land on the editor — and open the keyboard — by accident.
  final _editor = FocusNode(debugLabel: 'search editor', skipTraversal: true)
    ..canRequestFocus = false;
  bool _editing = false;
  bool _focused = false;

  @override
  void dispose() {
    _stop.dispose();
    _editor.dispose();
    super.dispose();
  }

  void _startEditing() {
    if (_editing) return;
    setState(() => _editing = true);
    _editor.canRequestFocus = true;
    _editor.requestFocus();
  }

  void _stopEditing() {
    if (!_editing) return;
    setState(() => _editing = false);
    _editor.unfocus();
    _editor.canRequestFocus = false;
    _stop.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (!_editing) {
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.space) {
        _startEditing();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // While editing, only the keys that finish editing are intercepted; the
    // rest belong to the text field.
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack) {
      _stopEditing();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Focus(
      focusNode: _stop,
      onKeyEvent: _onKey,
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
        // Focus pulled away by traversal or a tap elsewhere ends editing.
        if (!focused && _editing) _stopEditing();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _startEditing,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _focused ? colors.primary : Colors.transparent,
              width: 3,
            ),
          ),
          // The field is inert until the user chooses to edit, so a tap or OK
          // reaches the gesture detector above instead of the editor.
          child: IgnorePointer(
            ignoring: !_editing,
            child: TextField(
              controller: widget.controller,
              focusNode: _editor,
              readOnly: !_editing,
              onChanged: widget.onChanged,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _stopEditing(),
              onTapOutside: (_) => _stopEditing(),
              decoration: InputDecoration(
                hintText: widget.hintText,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: widget.controller.text.isEmpty
                    ? null
                    : ExcludeFocus(
                        child: IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            widget.controller.clear();
                            widget.onChanged('');
                          },
                          icon: const Icon(Icons.close_rounded),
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
