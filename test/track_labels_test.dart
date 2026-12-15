import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:tripletv/player/track_probe.dart';

void main() {
  List<String> subs(List<(String?, String?)> l) => TrackProbe.labels([
    for (final (i, (lang, t)) in l.indexed) TrackProbe.subtitleParts(SubtitleTrack('$i', t, lang)),
  ]);

  test('titles that only repeat the language are dropped', () {
    expect(subs([('dan', 'Danish (Denmark)'), ('ger', 'German (Germany)')]), ['Danés', 'Alemán']);
  });

  test('the region shows when a language appears twice', () {
    expect(subs([('spa', 'Spanish (Spain)'), ('spa', 'Spanish (Latin America)'), ('fre', 'French (Canada)')]), [
      'Español (España)',
      'Español (Latinoamérica)',
      'Francés',
    ]);
  });

  test('forced, SDH and unknown languages', () {
    expect(subs([('eng', 'English (forced)'), ('eng', 'English SDH'), (null, 'Klingon'), ('und', null)]), [
      'Inglés (forzados)',
      'Inglés (para sordos)',
      'Klingon',
      'Sin idioma indicado',
    ]);
  });

  test('audio: channels and codec', () {
    final l = TrackProbe.labels([
      TrackProbe.audioParts(const AudioTrack('1', 'Castellano', 'spa', codec: 'eac3', channelscount: 6)),
      TrackProbe.audioParts(const AudioTrack('2', 'Latino', 'spa', codec: 'aac', channelscount: 2)),
      TrackProbe.audioParts(const AudioTrack('3', null, 'eng', codec: 'truehd', channelscount: 8)),
    ]);
    expect(l, [
      'Español (España, 5.1, Dolby Digital Plus)',
      'Español (Latinoamérica, estéreo, AAC)',
      'Inglés (7.1, Dolby TrueHD)',
    ]);
  });
}
