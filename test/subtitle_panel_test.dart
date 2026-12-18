import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/addons/addon_manager.dart';
import 'package:tripletv/player/subtitle_search_panel.dart';
import 'package:tripletv/player/subtitle_style.dart';

class _FakeAddons extends AddonManager {
  _FakeAddons(super.prefs, super.ua);
  int results = 3;
  int calls = 0;

  @override
  Future<SearchOutcome> search(SubtitleQuery q) async {
    calls++;
    return SearchOutcome([
      for (var i = 0; i < results; i++)
        SubtitleResult(addonId: 'x', addonName: 'Fake', ref: 'r$i', language: 'es', name: 'Resultado $i'),
    ], const {});
  }
}

void main() {
  testWidgets('the focus goes to the first result after a search, or to Buscar when there is none', (t) async {
    SharedPreferences.setMockInitialValues({});
    final addons = _FakeAddons(await SharedPreferences.getInstance(), () => 'x');
    const content = ContentInfo(kind: ContentKind.movie, title: 'Dune', streamUrl: 'http://x/1.mkv');
    await t.pumpWidget(
      ChangeNotifierProvider<AddonManager>.value(
        value: addons,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 460,
              child: SubtitleSearchPanel(
                content: content,
                languages: const ['es'],
                enrich: () async => content,
                onPick: (_) async {},
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    String focused() {
      final w = FocusManager.instance.primaryFocus?.context?.widget;
      final tile = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<ListTile>();
      final title = tile?.title;
      if (title is Text) return title.data!;
      if (FocusManager.instance.primaryFocus?.debugLabel == 'subtitle-search') return 'button';
      return '$w';
    }

    expect(focused(), 'Resultado 0');

    // No results: the remote lands on Buscar, not on nothing.
    addons.results = 0;
    await t.tap(find.text('Buscar'));
    await t.pumpAndSettle();
    expect(find.text('Sin resultados'), findsOneWidget);
    expect(focused(), 'button');

    // Buscar again with results: back to the first one.
    addons.results = 2;
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(addons.calls, 3);
    expect(focused(), 'Resultado 0');
  });

  test('subtitle style survives a round trip and ignores unknown values', () {
    const s = SubtitleStyle(
      font: 'atkinson',
      size: 1.3,
      color: 'yellow',
      outline: 'thick',
      outlineColor: 'navy',
      shadow: 'strong',
      background: 'block',
      backgroundColor: 'darkgrey',
      backgroundOpacity: 0.75,
      position: 'high',
      bold: true,
    );
    expect(SubtitleStyle.fromJson(s.toJson()), s);
    final bad = SubtitleStyle.fromJson({
      'font': 'comic',
      'size': 9.0,
      'color': 'purple',
      'background': 1,
      'position': null,
      'backgroundOpacity': 0.33,
    });
    expect(bad, const SubtitleStyle());
    expect(SubtitleStyle.fromJson(null), const SubtitleStyle());
  });
}
