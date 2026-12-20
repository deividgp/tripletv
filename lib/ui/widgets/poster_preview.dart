import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/device.dart';
import '../../state/genre_index.dart' show formatRuntime;
import 'focusable.dart';

/// Shows a bigger version of a poster card, with its synopsis, when the
/// remote's focus rests on it for [focusDelay] or the mouse for [hoverDelay].
/// Any key, moving away or opening it hides it. One at a time.
class DwellPreview extends StatefulWidget {
  /// The card; call the given function with its focus changes.
  final Widget Function(ValueChanged<bool> onFocusChange) builder;
  final WidgetBuilder preview;
  final Duration focusDelay;
  final Duration hoverDelay;

  const DwellPreview({
    super.key,
    required this.builder,
    required this.preview,
    this.focusDelay = const Duration(milliseconds: 2500),
    this.hoverDelay = const Duration(milliseconds: 1200),
  });

  static _DwellPreviewState? _shown;

  /// Hides the preview on screen, if any (before opening a title).
  static void dismiss() => _shown?._hide();

  @override
  State<DwellPreview> createState() => _DwellPreviewState();
}

class _DwellPreviewState extends State<DwellPreview> {
  Timer? _timer;
  OverlayEntry? _entry;
  bool _focused = false;

  void _arm(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, _show);
  }

  void _onFocus(bool f) {
    _focused = f;
    if (f && Device.focusVisible) {
      _arm(widget.focusDelay);
    } else {
      _hide();
    }
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyDownEvent) _hide();
    return false; // the key still does its job
  }

  void _show() {
    if (!mounted || _entry != null) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final box = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.maybeOf(context);
    if (box == null || !box.hasSize || overlay == null) return;
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (overlayBox == null) return;
    DwellPreview._shown?._hide();
    final rect = box.localToGlobal(Offset.zero, ancestor: overlayBox) & box.size;
    final screen = overlayBox.size;
    final preview = widget.preview(context);
    _entry = OverlayEntry(
      builder: (_) => _PreviewLayer(anchor: rect, screen: screen, child: preview),
    );
    overlay.insert(_entry!);
    DwellPreview._shown = this;
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _hide() {
    _timer?.cancel();
    _timer = null;
    final e = _entry;
    if (e == null) return;
    _entry = null;
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (identical(DwellPreview._shown, this)) DwellPreview._shown = null;
    e.remove();
  }

  @override
  void dispose() {
    _hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _arm(widget.hoverDelay),
    onExit: (_) {
      if (!_focused) _hide();
    },
    child: widget.builder(_onFocus),
  );
}

/// The enlarged card, centred on the small one and kept on screen; it grows
/// in with a short animation.
class _PreviewLayer extends StatefulWidget {
  final Rect anchor;
  final Size screen;
  final Widget child;
  const _PreviewLayer({required this.anchor, required this.screen, required this.child});

  @override
  State<_PreviewLayer> createState() => _PreviewLayerState();
}

class _PreviewLayerState extends State<_PreviewLayer> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const margin = 16.0;
    final w = (widget.screen.width * 0.5).clamp(420.0, 640.0);
    final h = w * 0.6;
    var left = widget.anchor.center.dx - w / 2;
    var top = widget.anchor.center.dy - h / 2;
    left = left.clamp(margin, widget.screen.width - w - margin);
    top = top.clamp(margin, widget.screen.height - h - margin);
    final curve = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
    return Positioned(
      left: left,
      top: top,
      width: w,
      height: h,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: curve,
          child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(curve), child: widget.child),
        ),
      ),
    );
  }
}

/// What the enlarged card shows: the poster big, the title, year and genres,
/// the rating and the synopsis (loaded when needed).
class PosterPreviewCard extends StatelessWidget {
  final String title;
  final String? image;
  final String? subtitle;
  final Widget? rating;
  final Future<String?> Function()? plot;
  final String? plotNow;

  /// Running time, added to [subtitle] ("2024 · Drama · 1 h 52 min"): known
  /// or loaded.
  final int? minutes;
  final Future<int?> Function()? loadMinutes;

  const PosterPreviewCard({
    super.key,
    required this.title,
    this.image,
    this.subtitle,
    this.rating,
    this.plot,
    this.plotNow,
    this.minutes,
    this.loadMinutes,
  });

  String _line(int? min) => [
    if (subtitle != null && subtitle!.isNotEmpty) subtitle!,
    if (min != null && min > 0) formatRuntime(min),
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: const Color(0xF2181A22),
      elevation: 24,
      shadowColor: Colors.black,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: NetImage(image, fallback: Icons.movie),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  if (minutes == null && loadMinutes != null)
                    FutureBuilder<int?>(
                      future: loadMinutes!(),
                      builder: (context, snap) => _subtitleText(theme, _line(snap.data)),
                    )
                  else
                    _subtitleText(theme, _line(minutes)),
                  if (rating != null) ...[const SizedBox(height: 10), rating!],
                  const SizedBox(height: 12),
                  Expanded(
                    child: plotNow != null
                        ? _plotText(plotNow)
                        : plot == null
                        ? const SizedBox.shrink()
                        : FutureBuilder<String?>(
                            future: plot!(),
                            builder: (context, snap) => snap.connectionState != ConnectionState.done
                                ? const Align(
                                    alignment: Alignment.topLeft,
                                    child: SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    ),
                                  )
                                : _plotText(snap.data),
                          ),
                  ),
                  const SizedBox(height: 8),
                  const Text('OK para abrir la ficha', style: TextStyle(color: Colors.white38, fontSize: 13)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _subtitleText(ThemeData theme, String s) =>
      s.isEmpty ? const SizedBox.shrink() : Text(s, style: TextStyle(color: theme.colorScheme.primary, fontSize: 15));

  Widget _plotText(String? p) => Text(
    (p == null || p.trim().isEmpty) ? 'Sin sinopsis' : p.trim(),
    overflow: TextOverflow.fade,
    style: const TextStyle(fontSize: 15, height: 1.4, color: Colors.white70),
  );
}
