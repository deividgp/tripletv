import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/player/play_item.dart';
import 'package:tripletv/state/progress_sync.dart';
import 'package:tripletv/state/watch_history.dart';

/// ntfy.sh in memory: POST /topic stores, GET /topic/json?poll=1&since= lists.
MockClient fakeNtfy() {
  final topics = <String, List<Map<String, Object>>>{};
  var n = 0;
  return MockClient((req) async {
    final parts = req.url.pathSegments;
    if (req.method == 'POST') {
      (topics[parts[0]] ??= []).add({'id': 'm${++n}', 'event': 'message', 'message': req.body});
      return http.Response('{}', 200);
    }
    final since = req.url.queryParameters['since'];
    final all = topics[parts[0]] ?? [];
    final start = since == null || !since.startsWith('m') ? 0 : all.indexWhere((m) => m['id'] == since) + 1;
    return http.Response(all.skip(start).map(jsonEncode).join('\n'), 200);
  });
}

PlayItem episode() => PlayItem(
  id: 'e:42',
  url: 'http://x/42.mkv',
  title: 'Serie - S01E02',
  content: ContentInfo(kind: ContentKind.episode, title: 'Serie', streamUrl: 'http://x/42.mkv'),
);

void main() {
  test('progress saved on one device is resumed on the other', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final net = fakeNtfy();
    final tv = WatchHistory()..setProfile('p');
    final pc = WatchHistory()..setProfile('p');
    final a = ProgressSync(prefs, tv, () => 'test', client: net, device: 'tv');
    await a.setEnabled(true); // the key is in the (shared) settings, as after passing the data
    final b = ProgressSync(prefs, pc, () => 'test', client: net, device: 'pc');

    tv.record(episode(), const Duration(minutes: 27), const Duration(minutes: 41));
    await a.flushNow();
    await b.pull();
    expect(pc.resumePoint('e:42'), const Duration(minutes: 27));

    // Its own messages are not taken back; an older one does not win.
    await a.pull();
    expect(tv.resumePoint('e:42'), const Duration(minutes: 27));
    pc.record(episode(), const Duration(minutes: 35), const Duration(minutes: 41));
    await b.flushNow();
    await a.pull();
    expect(tv.resumePoint('e:42'), const Duration(minutes: 35));
    a.dispose();
    b.dispose();
  });
}
