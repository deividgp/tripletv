import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/core/tv_home.dart';
import 'package:tripletv/core/vpn.dart';
import 'package:tripletv/main.dart';
import 'package:tripletv/state/app_state.dart';
import 'package:tripletv/state/progress_sync.dart';
import 'package:tripletv/state/watch_history.dart';
import 'package:tripletv/ui/screens/settings_screen.dart';

void main() {
  testWidgets(
    'App language defaults to Spanish and persists after switching to English',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({
        'settings': '{"audioLangs":["fr"],"background":"none"}',
      });
      final prefs = await SharedPreferences.getInstance();
      final app = AppState(prefs)..load();
      final history = WatchHistory();
      final sync = ProgressSync(prefs, history, () => app.settings.userAgent);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: app),
            ChangeNotifierProvider.value(value: Vpn.instance),
            ChangeNotifierProvider.value(value: sync),
          ],
          child: const TripleTvApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Elige una lista Xtream'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Español'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.text('English'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Choose an Xtream playlist'), findsOneWidget);

      await tester.tap(find.text('Receive from another device'));
      await tester.pumpAndSettle();
      expect(find.text('Backup and sync'), findsOneWidget);
      expect(find.text('Code'), findsOneWidget);
      final receive = find.widgetWithText(FilledButton, 'Receive');
      await tester.ensureVisible(receive);
      await tester.pumpAndSettle();
      await tester.tap(receive);
      await tester.pumpAndSettle();
      expect(find.text('The code must be 10 characters long'), findsOneWidget);
      TvHome.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();

      final reloaded = AppState(prefs)..load();
      expect(reloaded.settings.uiLanguage, 'en');
      expect(reloaded.settings.audioLangs, ['fr']);
      reloaded.dispose();

      TvHome.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('App language'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.text('Español'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Idioma de la aplicación'), findsOneWidget);

      TvHome.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Elige una lista Xtream'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      sync.dispose();
      history.dispose();
      app.dispose();
    },
  );
}
