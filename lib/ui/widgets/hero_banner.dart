import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'browse_pane.dart' show RatingBadge;
import 'brand.dart';

/// What the banner at the top of Inicio shows: the title focused below.
class HeroData {
  /// Same key: same title (no cross-fade when it is shown again).
  final String key;
  final String title;

  /// "2026 · Drama, Crimen", "Quedan 25 min"…
  final String? meta;
  final double? imdb;
  final double? panelRating;
  final String? plot;
  final Future<String?> Function()? loadPlot;

  /// A wide image; while it loads (or without one) the poster, blurred.
  final String? backdrop;
  final Future<String?> Function()? loadBackdrop;
  final String? poster;

  const HeroData({
    required this.key,
    required this.title,
    this.meta,
    this.imdb,
    this.panelRating,
    this.plot,
    this.loadPlot,
    this.backdrop,
    this.loadBackdrop,
    this.poster,
  });
}

/// The top of Inicio: the focused title's image across the screen, fading
/// into the background, with its title, year, genres, rating and synopsis.
class HeroBanner extends StatelessWidget {
  final ValueListenable<HeroData?> data;
  final double height;
  final Widget? trailing;
  const HeroBanner({super.key, required this.data, this.height = 270, this.trailing});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: ValueListenableBuilder<HeroData?>(
      valueListenable: data,
      builder: (context, d, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        child: d == null ? _empty() : _HeroContent(key: ValueKey(d.key), data: d, trailing: trailing),
      ),
    ),
  );

  Widget _empty() => Padding(
    padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
    child: Align(
      alignment: Alignment.topLeft,
      child: Row(children: [const Wordmark(height: 40), const Spacer(), ?trailing]),
    ),
  );
}

class _HeroContent extends StatefulWidget {
  final HeroData data;
  final Widget? trailing;
  const _HeroContent({super.key, required this.data, this.trailing});

  @override
  State<_HeroContent> createState() => _HeroContentState();
}

class _HeroContentState extends State<_HeroContent> {
  late final Future<String?>? _backdrop = widget.data.backdrop != null
      ? Future.value(widget.data.backdrop)
      : widget.data.loadBackdrop?.call();
  late final Future<String?>? _plot = widget.data.plot != null
      ? Future.value(widget.data.plot)
      : widget.data.loadPlot?.call();

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, c) {
        final narrow = c.maxWidth < 600;
        return Stack(
          fit: StackFit.expand,
          children: [
            // The image on the right two thirds, fading to the left and the bottom.
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: c.maxWidth * 0.68,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Colors.transparent, Colors.black, Colors.black],
                  stops: [0, 0.35, 1],
                ).createShader(r),
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black, Colors.black, Colors.transparent],
                    stops: [0, 0.6, 1],
                  ).createShader(r),
                  child: FutureBuilder<String?>(
                    future: _backdrop,
                    builder: (context, snap) {
                      final wide = snap.data;
                      if (wide != null) {
                        // Nothing (not the placeholder icon) when it does not load.
                        return Image.network(
                          wide,
                          fit: BoxFit.cover,
                          cacheWidth: 1280,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          frameBuilder: (_, child, frame, sync) => AnimatedOpacity(
                            opacity: sync || frame != null ? 1 : 0,
                            duration: const Duration(milliseconds: 300),
                            child: child,
                          ),
                        );
                      }
                      if (d.poster == null) return const SizedBox.shrink();
                      // No wide image (yet): the poster, enlarged and blurred.
                      return ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: Opacity(
                          opacity: 0.6,
                          child: Image.network(
                            d.poster!,
                            fit: BoxFit.cover,
                            cacheWidth: 300,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            Padding(
              padding: narrow ? const EdgeInsets.fromLTRB(16, 12, 16, 8) : const EdgeInsets.fromLTRB(28, 20, 28, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Wordmark(height: narrow ? 24 : 30),
                      const Spacer(),
                      ?widget.trailing,
                    ],
                  ),
                  const Spacer(),
                  SizedBox(
                    width: c.maxWidth * (narrow ? 0.92 : 0.55),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          d.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: (narrow ? theme.textTheme.titleLarge : theme.textTheme.headlineMedium)?.copyWith(
                            fontWeight: FontWeight.w800,
                            shadows: const [Shadow(blurRadius: 12)],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            if (d.imdb != null || d.panelRating != null) ...[
                              RatingBadge(imdb: d.imdb, panel: d.panelRating, scale: 1.1),
                              const SizedBox(width: 10),
                            ],
                            if (d.meta != null)
                              Flexible(
                                child: Text(
                                  d.meta!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: theme.colorScheme.primary, fontSize: 16),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        FutureBuilder<String?>(
                          future: _plot,
                          builder: (context, snap) => Text(
                            snap.data?.trim() ?? '',
                            maxLines: narrow ? 2 : 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: narrow ? 13 : 15, height: 1.4, color: Colors.white70),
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
      },
    );
  }
}
