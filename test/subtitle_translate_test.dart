import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/core/subtitle_translate.dart';

void main() {
  test('SRT: timings and numbering kept, lines and italics round-trip', () async {
    const srt = '1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>Hello there.</i>\r\n\r\n'
        '2\r\n00:00:03,000 --> 00:00:05,000\r\nFirst line\r\nsecond line\r\n';
    List<String>? sent;
    final out = await translateSubtitle(srt, (texts) async {
      sent = texts;
      return texts.map((t) => t.toUpperCase().replaceAll('<BR>', '<br>').replaceAll('<I>', '<i>').replaceAll('</I>', '</i>')).toList();
    });
    expect(sent, ['<i>Hello there.</i>', 'First line<br>second line']);
    expect(out, contains('00:00:01,000 --> 00:00:02,500\n<i>HELLO THERE.</i>'));
    expect(out, contains('2\n00:00:03,000 --> 00:00:05,000\nFIRST LINE\nSECOND LINE'));
  });

  test('VTT keeps its header; ASS is not translatable', () async {
    const vtt = 'WEBVTT\n\n00:01.000 --> 00:02.000\nHi\n';
    final out = await translateSubtitle(vtt, (t) async => ['Hola']);
    expect(out, startsWith('WEBVTT\n\n00:01.000 --> 00:02.000\nHola'));
    expect(await translateSubtitle('[Script Info]\nTitle: x\n', (t) async => t), isNull);
  });
}
