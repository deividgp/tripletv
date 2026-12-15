import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/addons/addon_manager.dart';
import 'package:tripletv/core/lang.dart';
import 'package:tripletv/player/play_item.dart';
import 'package:tripletv/stremio/sources_dialog.dart';
import 'package:tripletv/stremio/stremio.dart';

/// A tiny Stremio addon: a torrent-only source, a 1080p link and a 4K link
/// with headers, for tt0111161 and episodes of tt0903747.
Future<HttpServer> _fakeAddon() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = req.uri.path;
    Object? body;
    if (path == '/manifest.json') {
      body = {
        'id': 'test.sources',
        'name': 'Fuentes de prueba',
        'version': '1.0.0',
        'resources': ['stream'],
        'types': ['movie', 'series'],
        'idPrefixes': ['tt'],
      };
    } else if (path.startsWith('/stream/')) {
      body = {
        'streams': [
          {'name': 'Torrent\n1080p', 'infoHash': 'abcdef0123456789', 'title': 'Peli.1080p.mkv 💾 2.1 GB'},
          {'name': 'Directo 1080p', 'title': 'Peli.1080p.WEB.mkv\n💾 2.3 GB', 'url': 'https://cdn.example/p1080.mkv'},
          {
            'name': 'Directo 4K',
            'title': 'Peli.2160p.HDR.mkv',
            'url': 'https://cdn.example/p2160.mkv',
            'behaviorHints': {
              'videoSize': 16106127360,
              'filename': 'Peli.2160p.HDR.mkv',
              'proxyHeaders': {
                'request': {'Referer': 'https://example'},
              },
            },
          },
          {'name': 'Página', 'externalUrl': 'https://example/watch'},
        ],
      };
      // The id the app asked for, for the test to check.
      req.response.headers.set('x-asked', path);
    }
    if (body == null) {
      req.response.statusCode = 404;
    } else {
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(body));
    }
    await req.response.close();
  });
  return server;
}

void main() {
  test('resourceOf reads both resource forms', () {
    expect(resourceOf({'resources': ['stream'], 'types': ['movie']}, 'stream')!.types, ['movie']);
    final r = resourceOf({
      'types': ['movie'],
      'resources': [
        {'name': 'catalog', 'types': ['series'], 'idPrefixes': ['tt']},
      ],
    }, 'catalog')!;
    expect(r.types, ['series']);
    expect(r.accepts('series', 'tt1'), isTrue);
    expect(r.accepts('series', 'kitsu:1'), isFalse);
    expect(resourceOf({'resources': ['subtitles']}, 'stream'), isNull);
  });

  test('only direct links are sources: torrents and pages are dropped', () {
    final list = parseStreams('X', {
      'streams': [
        {'infoHash': 'aa'},
        {'url': 'magnet:?xt=urn:btih:aa'},
        {'externalUrl': 'https://x'},
        {'name': 'Ok 720p', 'url': 'http://x/v.mp4', 'title': '700 MB'},
      ],
    });
    expect(list, hasLength(1));
    expect(list.single.quality, 720);
    expect(list.single.sizeLabel, '700 MB');
  });

  test('sources from an addon: best quality first, headers kept, ids right', () async {
    final server = await _fakeAddon();
    addTearDown(() => server.close(force: true));
    SharedPreferences.setMockInitialValues({});
    final mgr = AddonManager(await SharedPreferences.getInstance(), () => 'test');
    await mgr.installRemote('http://127.0.0.1:${server.port}/manifest.json');
    expect(mgr.hasStreamAddons, isTrue);

    const movie = ContentInfo(kind: ContentKind.movie, title: 'Cadena perpetua', imdbId: 'tt0111161', streamUrl: '');
    final r = await mgr.findSources(movie);
    expect(r.errors, isEmpty);
    expect(r.sources.map((s) => s.qualityLabel), ['4K', '1080p']);
    expect(r.sources.first.headers, {'Referer': 'https://example'});
    expect(r.sources.first.sizeLabel, '15.0 GB');

    // The switch turns it all off.
    await mgr.setStremioEnabled(false);
    expect(mgr.hasStreamAddons, isFalse);
    expect((await mgr.findSources(movie)).sources, isEmpty);
  });

  test('the history keeps the list link of a title played from a source', () {
    const content = ContentInfo(kind: ContentKind.movie, title: 'X', streamUrl: 'http://list/movie/1.mkv');
    const item = PlayItem(id: 'm:1', url: 'http://list/movie/1.mkv', title: 'X', content: content);
    const src = StreamSource(addonName: 'A', name: 'A', details: '', url: 'https://debrid/x.mkv');
    final played = withSource(item, src);
    expect(played.url, 'https://debrid/x.mkv');
    expect(played.forHistory().url, 'http://list/movie/1.mkv');
    expect(played.forHistory().fromSource, isFalse);

    // Only in Stremio (no list link): stays marked, to look for sources again.
    const lone = PlayItem(id: 'tt1', url: '', title: 'Y', content: content, fromSource: true);
    expect(withSource(lone, src).forHistory().fromSource, isTrue);
  });

  test('the history remembers which source was used, and it can be played again', () {
    const content = ContentInfo(kind: ContentKind.movie, title: 'X', streamUrl: 'http://list/movie/1.mkv');
    const item = PlayItem(id: 'm:1', url: 'http://list/movie/1.mkv', title: 'X', content: content);
    const src = StreamSource(
      addonName: 'Torrentio',
      name: '[RD+] Torrentio\n4k HDR',
      details: '',
      url: 'https://debrid/x.mkv',
      headers: {'Referer': 'r'},
    );
    final saved = PlayItem.fromJson(jsonDecode(jsonEncode(withSource(item, src).forHistory().toJson())));
    expect(saved.url, 'http://list/movie/1.mkv', reason: 'the list stays the default');
    expect(saved.source?.label, 'Torrentio 4k HDR');
    expect(saved.source?.headers, {'Referer': 'r'});

    final again = withSaved(saved, saved.source!);
    expect(again.url, 'https://debrid/x.mkv');
    expect(again.listUrl, 'http://list/movie/1.mkv');
    expect(again.headers, {'Referer': 'r'});

    // Played from the list afterwards: the source is forgotten.
    expect(item.forHistory().source, isNull);
  });

  test('stremio ids for movies and episodes', () {
    const ep = ContentInfo(kind: ContentKind.episode, title: 'Breaking Bad', season: 2, episode: 5, streamUrl: '');
    expect(stremioIdFor(ep, 'tt0903747'), (type: 'series', id: 'tt0903747:2:5'));
  });

  test('OpenSubtitles Spanish codes count as Spanish', () {
    for (final c in ['spa', 'spl', 'spn', 'es', 'es-419']) {
      expect(langMatches(c, 'es'), isTrue, reason: c);
    }
    expect(langMatches('pob', 'es'), isFalse);
  });

  test('no Spanish subtitles but English ones: translations offered with DeepL set up', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode(
          req.uri.path == '/manifest.json'
              ? {'id': 't.subs', 'name': 'Subs', 'version': '1', 'resources': ['subtitles'], 'types': ['series'], 'idPrefixes': ['tt']}
              : {
                  'subtitles': [
                    {'id': '1', 'url': 'http://x/en.srt', 'lang': 'eng'},
                  ],
                },
        ),
      );
      await req.response.close();
    });
    SharedPreferences.setMockInitialValues({});
    final mgr = AddonManager(await SharedPreferences.getInstance(), () => 'test');
    await mgr.load();
    // Only the fake addon and DeepL take part.
    for (final a in mgr.addons) {
      await mgr.setEnabled(a, a.id == 'builtin.deepl');
    }
    await mgr.installRemote('http://127.0.0.1:${server.port}/manifest.json');
    const ep = ContentInfo(kind: ContentKind.episode, title: 'X', imdbId: 'tt1', season: 1, episode: 1, streamUrl: '');

    var out = await mgr.search(const SubtitleQuery(ep, ['es']));
    expect(out.results, isEmpty, reason: 'no key: only Spanish is asked for, and there is none');

    await mgr.setSetting('builtin.deepl', 'apiKey', 'test:fx');
    out = await mgr.search(const SubtitleQuery(ep, ['es']));
    final tr = out.results.where((r) => r.addonName == 'DeepL').toList();
    expect(tr, hasLength(1));
    expect(tr.single.language, 'es');
    expect(tr.single.name, contains('traducido del inglés'));
    expect(out.results.map((r) => r.addonName), ['DeepL', 'Subs'], reason: 'translation first, original after');
  });
}
