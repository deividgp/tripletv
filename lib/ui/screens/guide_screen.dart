import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/device.dart';
import '../../state/channel_numbers.dart';
import '../../state/epg_service.dart';
import '../../state/reminders.dart';
import '../../xtream/epg.dart';
import '../../xtream/models.dart';
import '../catalog.dart' show channelMenu;
import '../widgets/focusable.dart';

const _rowHeight = 70.0;

/// Hours shown at once: four, or two on a phone held upright (four left
/// each programme a sliver with no room for its name).
Duration guideSpanOf(BuildContext context) =>
    Device.compact(context) ? const Duration(hours: 2) : const Duration(hours: 4);

/// The channel column: logo and name only on a phone.
double _channelWidthOf(BuildContext context) => Device.compact(context) ? 124 : 230;

/// Start of the guide window: half an hour before now, on a :00/:30 mark.
DateTime guideStart() {
  final n = DateTime.now();
  final half = DateTime(n.year, n.month, n.day, n.hour, n.minute >= 30 ? 30 : 0);
  return half.subtract(const Duration(minutes: 30));
}

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The time ruler above the rows.
class GuideHeader extends StatelessWidget {
  final DateTime from;
  const GuideHeader({super.key, required this.from});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 24, 0),
    child: SizedBox(
      height: 32,
      child: Row(
        children: [
          SizedBox(width: _channelWidthOf(context) + 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                final total = guideSpanOf(context).inMinutes;
                final now = DateTime.now().difference(from).inMinutes;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var m = 0; m < total; m += 30)
                      Positioned(
                        left: c.maxWidth * m / total,
                        child: Text(
                          _hm(from.add(Duration(minutes: m))),
                          style: const TextStyle(color: Colors.white70, fontSize: 15),
                        ),
                      ),
                    if (now >= 0 && now <= total)
                      Positioned(
                        left: c.maxWidth * now / total - 1,
                        top: 22,
                        child: Container(width: 2, height: 10, color: Theme.of(context).colorScheme.primary),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

/// A thin "now" line over the programmes; it moves by itself every minute
/// (only this widget repaints, not the row).
class _NowMarker extends StatefulWidget {
  final DateTime from;
  final double width;
  const _NowMarker({required this.from, required this.width});

  @override
  State<_NowMarker> createState() => _NowMarkerState();
}

class _NowMarkerState extends State<_NowMarker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final at = DateTime.now().difference(widget.from).inSeconds / guideSpanOf(context).inSeconds;
    if (at < 0 || at > 1) return const SizedBox.shrink();
    return Positioned(
      left: widget.width * at - 1,
      top: 0,
      bottom: 0,
      width: 2,
      // Over the cells but faint: it marks the time without hiding the titles.
      child: IgnorePointer(child: ColoredBox(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5))),
    );
  }
}

/// One channel of the guide: number, logo and name, then its programmes laid
/// out in time, with the current one highlighted and its progress shown.
class GuideRow extends StatelessWidget {
  final LiveChannel channel;
  final DateTime from;
  final VoidCallback onPlay;
  const GuideRow({super.key, required this.channel, required this.from, required this.onPlay});

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();
    final reminders = context.watch<Reminders>();
    final myNumber = context.watch<ChannelNumbers>().numberOf(channel);
    final to = from.add(guideSpanOf(context));
    final compact = Device.compact(context);
    // Its own guide or a twin's; channels with neither are not asked.
    final programs = epg.range(channel.id, from, to);
    final now = DateTime.now();
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
      height: _rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _channelWidthOf(context),
              child: FocusableCard(
                focusScale: 1.0,
                radius: 6,
                onTap: onPlay,
                onLongPress: () => channelMenu(context, channel, onPlay),
                child: Row(
                  children: [
                    if (compact) const SizedBox(width: 6),
                    if (!compact)
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${myNumber ?? channel.number ?? ''}',
                          textAlign: TextAlign.center,
                          style: myNumber != null
                              ? TextStyle(color: scheme.primary, fontSize: 15, fontWeight: FontWeight.w800)
                              : const TextStyle(color: Colors.white54, fontSize: 14),
                        ),
                      ),
                    SizedBox(
                      width: compact ? 36 : 48,
                      height: 32,
                      child: NetImage(channel.logo, fit: BoxFit.contain, cacheWidth: 96),
                    ),
                    SizedBox(width: compact ? 6 : 8),
                    Expanded(
                      child: Text(
                        channel.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: compact ? 12 : 15, height: 1.2),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  if (programs == null || programs.isEmpty) {
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          programs == null ? 'Cargando guía…' : 'Sin guía para este canal',
                          style: const TextStyle(color: Colors.white38, fontSize: 14),
                        ),
                      ),
                    );
                  }
                  final total = guideSpanOf(context).inSeconds;
                  return Stack(
                    children: [
                      for (final p in programs)
                        () {
                          final s = p.start.isBefore(from) ? from : p.start;
                          final e = p.end.isAfter(to) ? to : p.end;
                          final left = c.maxWidth * s.difference(from).inSeconds / total;
                          final width = c.maxWidth * e.difference(s).inSeconds / total - 3;
                          if (width < 6) return const SizedBox.shrink();
                          final isNow = p.isOnAt(now);
                          final past = p.end.isBefore(now);
                          // Too narrow to read: a plain block (OK still shows its info).
                          final label = width >= 56;
                          return Positioned(
                            left: left,
                            top: 0,
                            bottom: 0,
                            width: width,
                            child: FocusableCard(
                              focusScale: 1.0,
                              radius: 6,
                              onTap: isNow ? onPlay : () => showProgramInfo(context, channel, p, onPlay),
                              child: Container(
                                color: isNow ? scheme.primary.withValues(alpha: 0.2) : null,
                                padding: EdgeInsets.symmetric(horizontal: label ? 10 : 0),
                                child: Stack(
                                  children: [
                                    if (label)
                                      Opacity(
                                        opacity: past ? 0.5 : 1,
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              p.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: isNow ? FontWeight.w600 : FontWeight.w500,
                                              ),
                                            ),
                                            if (width > 96)
                                              Text(
                                                '${_hm(p.start)}–${_hm(p.end)}',
                                                maxLines: 1,
                                                style: const TextStyle(fontSize: 13, color: Colors.white60),
                                              ),
                                          ],
                                        ),
                                      ),
                                    if (reminders.has(channel, p))
                                      Positioned(
                                        top: 4,
                                        right: label ? -6 : 0,
                                        child: Icon(Icons.notifications_active, size: 14, color: scheme.primary),
                                      ),
                                    if (isNow)
                                      Positioned(
                                        left: label ? -10 : 0,
                                        right: label ? -10 : 0,
                                        bottom: 0,
                                        height: 3,
                                        child: LinearProgressIndicator(
                                          value: p.progressAt(now),
                                          backgroundColor: Colors.transparent,
                                          color: scheme.primary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }(),
                      _NowMarker(from: from, width: c.maxWidth),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showProgramInfo(BuildContext context, LiveChannel channel, EpgProgram p, VoidCallback onPlay) {
  final days = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  final day = p.start.day == DateTime.now().day ? 'Hoy' : '${days[p.start.weekday - 1]} ${p.start.day}';
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(p.title),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${channel.name} · $day ${_hm(p.start)}–${_hm(p.end)}', style: const TextStyle(color: Colors.white70)),
            if (p.description != null) ...[
              const SizedBox(height: 12),
              Text(p.description!, style: const TextStyle(height: 1.4)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar')),
        // Still to come: a notice when it starts (TripleTV open).
        if (p.start.isAfter(DateTime.now()))
          Builder(
            builder: (context) {
              final reminders = context.watch<Reminders>();
              final on = reminders.has(channel, p);
              return OutlinedButton.icon(
                autofocus: true,
                onPressed: () => reminders.toggle(channel, p),
                icon: Icon(on ? Icons.notifications_off_outlined : Icons.notifications_active_outlined),
                label: Text(on ? 'Quitar el aviso' : 'Recordármelo'),
              );
            },
          ),
        FilledButton.icon(
          autofocus: !p.start.isAfter(DateTime.now()),
          onPressed: () {
            Navigator.pop(context);
            onPlay();
          },
          icon: const Icon(Icons.live_tv),
          label: const Text('Ver el canal'),
        ),
      ],
    ),
  );
}
