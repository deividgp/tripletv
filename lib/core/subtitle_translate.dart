// Translating a subtitle file cue by cue, timings untouched.

class _Cue {
  final String header; // index + timing line(s), kept as they are
  final String text;
  _Cue(this.header, this.text);
}

/// The blocks of an SRT or WebVTT file. Null when it is neither (ASS…).
List<_Cue>? _parse(String content) {
  final text = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final blocks = text.split(RegExp(r'\n{2,}'));
  final cues = <_Cue>[];
  for (final b in blocks) {
    final lines = b.split('\n');
    final t = lines.indexWhere((l) => l.contains('-->'));
    if (t < 0) continue; // WEBVTT header, notes…
    cues.add(_Cue(lines.sublist(0, t + 1).join('\n'), lines.sublist(t + 1).join('\n').trim()));
  }
  return cues.isEmpty ? null : cues;
}

/// [content] (SRT or VTT) with its text translated by [translate], which gets
/// every cue's text (lines joined with `<br>`) and returns them in order.
/// Null when the format cannot be translated cue by cue.
Future<String?> translateSubtitle(String content, Future<List<String>> Function(List<String>) translate) async {
  final cues = _parse(content);
  if (cues == null) return null;
  final vtt = content.trimLeft().startsWith('WEBVTT');
  final texts = [for (final c in cues) c.text.replaceAll('\n', '<br>')];
  final out = await translate(texts);
  final b = StringBuffer(vtt ? 'WEBVTT\n\n' : '');
  for (var i = 0; i < cues.length; i++) {
    final t = (i < out.length ? out[i] : cues[i].text).replaceAll(RegExp(r'<br\s*/?>'), '\n');
    b.write('${cues[i].header}\n$t\n\n');
  }
  return b.toString();
}
