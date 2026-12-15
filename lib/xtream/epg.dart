import 'dart:convert';

import '../core/json_utils.dart';

/// One programme of the electronic programme guide.
class EpgProgram {
  final String title;
  final String? description;
  final DateTime start;
  final DateTime end;

  const EpgProgram({required this.title, required this.start, required this.end, this.description});

  bool isOnAt(DateTime t) => !t.isBefore(start) && t.isBefore(end);
  bool get isNow => isOnAt(DateTime.now());

  double progressAt(DateTime t) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (t.difference(start).inSeconds / total).clamp(0.0, 1.0);
  }

  /// Xtream sends listings with base64 titles/descriptions, "yyyy-MM-dd
  /// HH:mm:ss" strings in the server's time zone and unix timestamps. With
  /// the server's UTC offset known the strings win: some panels compute the
  /// timestamps as if the strings were UTC (the guide is then an hour or two
  /// off).
  static List<EpgProgram> listFrom(dynamic listings, {Duration? serverOffset}) {
    final out = <EpgProgram>[];
    DateTime? server(String? s) {
      if (serverOffset == null || s == null) return null;
      final t = DateTime.tryParse('${s.replaceFirst(' ', 'T')}Z');
      return t?.subtract(serverOffset).toLocal();
    }

    for (final e in asList(listings)) {
      final m = asMap(e);
      final start = server(asStr(m['start'])) ?? _time(m['start_timestamp']) ?? _parseDate(asStr(m['start']));
      final end =
          server(asStr(m['end'] ?? m['stop'])) ??
          _time(m['stop_timestamp']) ??
          _time(m['end_timestamp']) ??
          _parseDate(asStr(m['end'] ?? m['stop']));
      final title = decodeEpgText(asStr(m['title']));
      if (start == null || end == null || title == null || !end.isAfter(start)) continue;
      out.add(EpgProgram(title: title, description: decodeEpgText(asStr(m['description'])), start: start, end: end));
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    // Panels sometimes repeat entries: drop exact duplicates.
    final seen = <String>{};
    return out.where((p) => seen.add('${p.start.millisecondsSinceEpoch}|${p.title}')).toList();
  }

  static DateTime? _time(dynamic v) {
    final n = asInt(v);
    return n == null || n <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(n * 1000);
  }

  static DateTime? _parseDate(String? s) => s == null ? null : DateTime.tryParse(s.replaceFirst(' ', 'T'));
}

final _b64 = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

/// Base64 text from the panel, or the text itself when it is not base64.
String? decodeEpgText(String? s) {
  if (s == null || s.isEmpty) return null;
  final t = s.trim();
  if (t.length % 4 == 0 && _b64.hasMatch(t)) {
    try {
      final decoded = utf8.decode(base64.decode(t)).trim();
      // A plain word can look like base64 ("News"): keep it unless the
      // decoded text is mostly printable.
      final printable = decoded.runes.where((r) => r >= 32 || r == 10).length;
      if (decoded.isNotEmpty && printable >= decoded.runes.length * 0.95) return decoded;
    } catch (_) {}
  }
  return t;
}
