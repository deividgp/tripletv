import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/state/epg_service.dart';
import 'package:tripletv/xtream/epg.dart';
import 'package:tripletv/xtream/xtream_client.dart';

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

  test("server time zone: strings win over timestamps computed as if they were UTC", () {
    // Real panel data (Europe/Amsterdam, UTC+1): "16:50" is 15:50 UTC, but
    // its timestamp says 16:50 UTC.
    final offset = XtreamClient.utcOffsetOf({'time_now': '2026-12-15 17:02:14', 'timestamp_now': 1797350534});
    expect(offset, const Duration(hours: 1));
    final listing = [
      {
        'title': 'VmlkYSBiYWpvIGNlcm8=',
        'start': '2026-12-15 16:50:00',
        'end': '2026-12-15 17:50:00',
        'start_timestamp': '1797353400',
        'stop_timestamp': '1797357000',
      },
    ];
    final p = EpgProgram.listFrom(listing, serverOffset: offset).single;
    expect(p.title, 'Vida bajo cero');
    expect(p.start.toUtc(), DateTime.utc(2026, 12, 15, 15, 50));
    expect(p.end.toUtc(), DateTime.utc(2026, 12, 15, 16, 50));
    // Without the offset: the timestamps, as before.
    expect(EpgProgram.listFrom(listing).single.start.toUtc(), DateTime.utc(2026, 12, 15, 16, 50));
  });
}
