import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/addons/addon_manager.dart';
import 'package:tripletv/core/lang.dart';
import 'package:tripletv/core/title_utils.dart';
import 'package:tripletv/xtream/models.dart';

void main() {
  group('cleanTitle', () {
    test('strips country prefix, quality tags and year', () {
      final t = cleanTitle('ES - Matrix (1999) [4K]');
      expect(t.title, 'Matrix');
      expect(t.year, 1999);
    });
    test('pipe prefix', () {
      expect(cleanTitle('|ES| El Padrino HD').title, 'El Padrino');
    });
    test('does not eat short real words', () {
      expect(cleanTitle('Saw - Juego macabro').title, 'Saw - Juego macabro');
    });
    test('keeps plain titles', () {
      final t = cleanTitle('Blade Runner 2049');
      expect(t.title, 'Blade Runner 2049');
      expect(t.year, isNull);
    });
  });

  group('lang', () {
    test('matches 639-1 and 639-2', () {
      expect(langMatches('spa', 'es'), isTrue);
      expect(langMatches('ger', 'de'), isTrue);
      expect(langMatches('eng', 'es'), isFalse);
      expect(langMatches('pob', 'pt-BR'), isTrue);
    });
    test('mpv list', () {
      expect(mpvLangList(['es', 'en']), 'es,spa,spl,spn,ea,en,eng');
    });
  });

  group('xtream models', () {
    test('profile base url normalisation', () {
      const p = XtreamProfile(id: '1', name: 'x', server: 'host.com:8080/', username: 'u', password: 'p');
      expect(p.base, 'http://host.com:8080');
    });
    test('series info with episodes as map and string numbers', () {
      final info = SeriesInfo.fromJson({
        'info': {'name': 'Serie', 'tmdb': '1399', 'releaseDate': '2011-04-17'},
        'episodes': {
          '1': [
            {'id': '20', 'episode_num': '2', 'title': 'B', 'container_extension': 'mkv'},
            {'id': '10', 'episode_num': 1, 'title': 'A', 'container_extension': 'mp4', 'info': []},
          ],
        },
      }, const SeriesItem(id: 5, name: 'Serie'));
      expect(info.tmdbId, '1399');
      expect(info.year, 2011);
      expect(info.seasons[1]!.map((e) => e.id), ['10', '20']);
    });
  });

  test('subtitle ranking: language order, then hash match, then downloads', () {
    SubtitleResult r(String lang, {bool hash = false, int dl = 0}) => SubtitleResult(
        addonId: 'a', addonName: 'a', ref: '$lang$hash$dl', language: lang, name: '', hashMatch: hash, downloads: dl);
    final list = [r('en', hash: true), r('es', dl: 10), r('es', dl: 500), r('es', hash: true)];
    AddonManager.rank(list, ['es', 'en']);
    expect(list.map((e) => e.ref), ['estrue0', 'esfalse500', 'esfalse10', 'entrue0']);
  });
}
