import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/device.dart';

import 'tv_actions.dart';

/// Card that reacts to D-pad focus (border + slight zoom) as well as to mouse
/// and touch. Select / Enter / A activate it.
class FocusableCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool autofocus;
  final FocusNode? focusNode;
  final double radius;
  final double focusScale;
  final ValueChanged<bool>? onFocusChange;

  /// Long press of the remote's OK (also right click / touch long press).
  final VoidCallback? onLongPress;

  const FocusableCard({
    super.key,
    required this.child,
    this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.radius = 10,
    this.focusScale = 1.05,
    this.onFocusChange,
    this.onLongPress,
  });

  @override
  State<FocusableCard> createState() => _FocusableCardState();
}

class _FocusableCardState extends State<FocusableCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final card = _card(context);
    return widget.onLongPress == null
        ? card
        : TvActions(onTap: widget.onTap, onLongPress: widget.onLongPress, child: card);
  }

  Widget _card(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedScale(
      scale: _focused ? widget.focusScale : 1,
      duration: const Duration(milliseconds: 120),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(widget.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          onTap: widget.onTap,
          onFocusChange: (f) {
            // Touch: the card is opened, not highlighted (no ring, no scroll).
            final shown = f && Device.focusVisible;
            setState(() => _focused = shown);
            widget.onFocusChange?.call(f);
            if (shown) WidgetsBinding.instance.addPostFrameCallback((_) => revealWithMargin(context));
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(color: _focused ? scheme.primary : Colors.transparent, width: 3),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Scrolls the enclosing scrollables (a carousel, then the page) so [context]
/// is fully visible with [margin] around it. Flutter's focus traversal only
/// scrolls until the item touches the edge: with the focus zoom and border
/// the card ended up cut off at the side of the screen.
void revealWithMargin(BuildContext context, {double margin = 32}) {
  if (!context.mounted) return;
  final ro = context.findRenderObject();
  if (ro == null || !ro.attached) return;
  var ctx = context;
  RenderObject anchor = ro; // finds the viewport of the current level
  for (var depth = 0; depth < 2; depth++) {
    final state = Scrollable.maybeOf(ctx);
    if (state == null) return;
    final pos = state.position;
    final viewport = RenderAbstractViewport.maybeOf(anchor);
    if (viewport == null) return;
    final lead = viewport.getOffsetToReveal(ro, 0).offset; // item at the start
    final trail = viewport.getOffsetToReveal(ro, 1).offset; // item at the end
    double? target;
    if (pos.pixels > lead - margin) {
      target = lead - margin;
    } else if (pos.pixels < trail + margin) {
      target = trail + margin;
    }
    if (target != null) {
      target = target.clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if ((target - pos.pixels).abs() > 1) {
        pos.animateTo(target, duration: const Duration(milliseconds: 160), curve: Curves.easeOutCubic);
      }
    }
    ctx = state.context;
    final next = ctx.findRenderObject();
    if (next == null) return;
    anchor = next;
  }
}

/// Network image with a placeholder icon, decoded at a small size to keep
/// memory low on TV boxes.
class NetImage extends StatelessWidget {
  final String? url;
  final IconData fallback;
  final BoxFit fit;
  final int cacheWidth;

  const NetImage(this.url, {super.key, this.fallback = Icons.tv, this.fit = BoxFit.cover, this.cacheWidth = 300});

  @override
  Widget build(BuildContext context) {
    final ph = Center(child: Icon(fallback, size: 36, color: Colors.white24));
    final u = url;
    if (u == null || !u.startsWith('http')) return ph;
    return Image.network(
      u,
      fit: fit,
      cacheWidth: cacheWidth,
      errorBuilder: (_, _, _) => ph,
      loadingBuilder: (_, child, p) => p == null ? child : ph,
    );
  }
}

class ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const ErrorView(this.message, {super.key, this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.error_outline, size: 48, color: Theme.of(context).colorScheme.error),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
        if (onRetry != null) ...[
          const SizedBox(height: 12),
          FilledButton(autofocus: true, onPressed: onRetry, child: const Text('Reintentar')),
        ],
      ],
    ),
  );
}

/// Where the remote starts in [scope] when nothing there has the focus yet:
/// the row or card closest to the top left (the side menu's side). The first one in the tree
/// could be a button on the far right (Historial's "Vaciar historial",
/// one OK away from wiping it).
FocusNode? startFocusIn(FocusScopeNode scope) {
  final screen = scope.rect;
  FocusNode? best;
  (int, double)? bestKey;
  // Rows and cards first (what is inside a list or grid), buttons only
  // when there is nothing else.
  final all = scope.traversalDescendants.where((n) => n.canRequestFocus && !n.skipTraversal && n.context != null);
  final inLists = all.where((n) => Scrollable.maybeOf(n.context!) != null).toList();
  for (final n in inLists.isEmpty ? all : inLists) {
    final r = n.rect;
    if (r.isEmpty || !r.overlaps(screen)) continue;
    // Columns of 120 px: anything in the leftmost column wins, then the highest.
    final key = ((r.left - screen.left) ~/ 120, r.top);
    if (bestKey == null || key.$1 < bestKey.$1 || (key.$1 == bestKey.$1 && key.$2 < bestKey.$2)) {
      best = n;
      bestKey = key;
    }
  }
  return best ?? scope.traversalDescendants.where((n) => n.canRequestFocus).firstOrNull;
}
