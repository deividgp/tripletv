import 'package:flutter/material.dart';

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
            setState(() => _focused = f);
            widget.onFocusChange?.call(f);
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
