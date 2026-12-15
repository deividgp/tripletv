import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/player/play_item.dart';
import 'package:tripletv/ui/catalog.dart';

void main() {
  const content = ContentInfo(kind: ContentKind.movie, title: 'X', streamUrl: 'http://list/1.mkv');
  const item = PlayItem(id: 'm:1', url: 'http://list/1.mkv', title: 'X', content: content);
  const last = SavedSource('Torrentio 4k HDR', 'https://debrid/x.mkv');

  Future<(PlayItem, Duration?)?> ask(WidgetTester t, PlayItem item, String button) async {
    late BuildContext ctx;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final f = resumeFromSource(ctx, item, const Duration(minutes: 12), last);
    await t.pumpAndSettle();
    expect(find.textContaining('desde otra fuente'), findsOneWidget);
    expect(find.textContaining('Torrentio 4k HDR'), findsOneWidget);
    await t.tap(find.textContaining(button));
    await t.pumpAndSettle();
    return f;
  }

  testWidgets('resume with the same source', (t) async {
    final r = await ask(t, item, 'misma fuente');
    expect(r!.$1.url, 'https://debrid/x.mkv');
    expect(r.$1.listUrl, 'http://list/1.mkv');
    expect(r.$2, const Duration(minutes: 12));
  });

  testWidgets('resume in the IPTV list', (t) async {
    final r = await ask(t, item, 'Reanudar en la lista');
    expect(r!.$1.url, 'http://list/1.mkv');
    expect(r.$2, const Duration(minutes: 12));
  });

  testWidgets('from the start: the list', (t) async {
    final r = await ask(t, item, 'principio');
    expect(r!.$1.url, 'http://list/1.mkv');
    expect(r.$2, isNull);
  });

  testWidgets('a title only in Stremio offers no list', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    const lone = PlayItem(id: 's:tt1', url: '', title: 'Y', content: content, fromSource: true);
    resumeFromSource(ctx, lone, const Duration(minutes: 3), last);
    await t.pumpAndSettle();
    expect(find.textContaining('Reanudar en la lista'), findsNothing);
    expect(find.textContaining('misma fuente'), findsOneWidget);
  });
}
