import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/state/epg_service.dart';
import 'package:tripletv/xtream/epg.dart';

void main() {
  DateTime at(int h, int m) => DateTime(2026, 12, 15, h, m);
  EpgProgram p(String t, int h1, int m1, int h2, int m2) => EpgProgram(title: t, start: at(h1, m1), end: at(h2, m2));

  test('plain listing', () {
    final l = [p('A', 15, 0, 16, 0), p('B', 16, 0, 17, 0), p('C', 17, 0, 18, 0)];
    final r = pickNowNext(l, at(16, 20));
    expect((r.now?.title, r.next?.title), ('B', 'C'));
  });

  test('overlap: the slot inside the news is what is on', () {
    final l = [p('Noticias', 16, 0, 16, 45), p('Deportes', 16, 30, 16, 50), p('Cine', 17, 0, 18, 45)];
    expect(pickNowNext(l, at(16, 20)).now?.title, 'Noticias');
    expect(pickNowNext(l, at(16, 20)).next?.title, 'Deportes');
    final r = pickNowNext(l, at(16, 38));
    expect((r.now?.title, r.next?.title), ('Deportes', 'Cine'));
  });

  test('gap: nothing now, next is the upcoming one', () {
    final l = [p('A', 15, 0, 16, 0), p('B', 17, 0, 18, 0)];
    final r = pickNowNext(l, at(16, 30));
    expect((r.now, r.next?.title), (null, 'B'));
  });
}
