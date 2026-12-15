import 'package:flutter/material.dart';

/// One button of an [ActionBar].
class BarAction {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Highlights a state that is on (in "Ver luego", favourite…).
  final Color? color;
  const BarAction(this.icon, this.label, this.onTap, {this.color});
}

/// A detail screen's buttons: the main one with its text, the rest round
/// icons. On a TV a tooltip never shows (it needs a mouse), so the line under
/// the row names whichever button has the focus; with a mouse, the tooltip.
class ActionBar extends StatefulWidget {
  /// The main action ("Reproducir"), with text; autofocused.
  final BarAction? primary;
  final List<BarAction> actions;
  final bool autofocus;
  const ActionBar({super.key, this.primary, required this.actions, this.autofocus = true});

  @override
  State<ActionBar> createState() => _ActionBarState();
}

class _ActionBarState extends State<ActionBar> {
  /// Which button has the focus: -1 the main one, null none. By position,
  /// so the text follows a button whose label changes ("Ver luego" →
  /// "Quitar de "Ver luego"").
  int? _focused;

  Widget _track(int i, Widget child) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (f) => setState(() => _focused = f ? i : (_focused == i ? null : _focused)),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = widget.primary;
    final f = _focused;
    final caption = f == null
        ? ''
        : f < 0
        ? p?.label ?? ''
        : f < widget.actions.length
        ? widget.actions[f].label
        : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (p != null)
              _track(
                -1,
                FilledButton.icon(
                  autofocus: widget.autofocus,
                  onPressed: p.onTap,
                  icon: Icon(p.icon),
                  label: Text(p.label),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ),
            for (final (i, a) in widget.actions.indexed)
              _track(
                i,
                Tooltip(
                  message: a.label,
                  child: IconButton.outlined(
                    autofocus: p == null && i == 0 && widget.autofocus,
                    onPressed: a.onTap,
                    icon: Icon(a.icon, color: a.color),
                    style:
                        IconButton.styleFrom(
                          fixedSize: const Size(48, 48),
                          side: BorderSide(color: scheme.outlineVariant),
                        ).copyWith(
                          backgroundColor: WidgetStateProperty.resolveWith(
                            (s) => s.contains(WidgetState.focused) ? scheme.primary.withValues(alpha: 0.35) : null,
                          ),
                        ),
                  ),
                ),
              ),
          ],
        ),
        // Always the same height: the screen does not jump as focus moves.
        SizedBox(
          height: 28,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            ),
          ),
        ),
      ],
    );
  }
}
