import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/localizations.dart';
import '../../state/app_state.dart';
import 'settings_kit.dart';

const _languages = [Choice('es', 'Español'), Choice('en', 'English')];

String appLanguageName(String code) =>
    _languages.firstWhere((language) => language.value == code, orElse: () => _languages.first).label;

Future<void> pickAppLanguage(BuildContext context) async {
  final app = context.read<AppState>();
  final language = await showChoiceDialog(context, context.l10n.appLanguage, _languages, app.settings.uiLanguage);
  if (language != null) {
    await app.updateSettings(app.settings.copyWith(uiLanguage: language));
  }
}
