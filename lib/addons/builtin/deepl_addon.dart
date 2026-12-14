import 'dart:convert';

import '../../core/json_utils.dart';
import '../addon.dart';

/// Capability: translate subtitle lines (when none exist in the user's
/// language, those in another one are offered translated).
abstract interface class SubtitleTranslator {
  /// [texts] in [source] (ISO 639-1) translated to [target], same order.
  Future<List<String>> translate(List<String> texts, {required String source, required String target});
}

/// Subtitles translated by DeepL (deepl.com). The free API plan gives 500,000
/// characters a month: an episode is about 25,000–40,000.
class DeepLAddon extends Addon implements SubtitleTranslator {
  @override
  String get id => 'builtin.deepl';
  @override
  String get name => 'Traducción automática (DeepL)';
  @override
  String get description =>
      'Si no hay subtítulos en tu idioma, ofrece los de otro idioma traducidos (marcados como traducción)';
  @override
  String get version => '1.0.0';
  @override
  bool get builtin => true;

  @override
  List<AddonSettingDef> get settingDefs => const [
    AddonSettingDef(
      'apiKey',
      'API key de DeepL',
      help: 'Gratis en deepl.com/pro-api (plan "DeepL API Free": 500.000 caracteres al mes, unos 15 capítulos)',
    ),
  ];

  static String _lang(String code, {required bool target}) {
    final c = code.toLowerCase();
    return switch (c) {
      'pt-br' => target ? 'PT-BR' : 'PT',
      'pt-pt' || 'pt' => target ? 'PT-PT' : 'PT',
      'en' => target ? 'EN-GB' : 'EN',
      'zh-cn' || 'zh' => 'ZH',
      _ => c.split('-').first.toUpperCase(),
    };
  }

  @override
  Future<List<String>> translate(List<String> texts, {required String source, required String target}) async {
    final key = setting('apiKey').trim();
    if (key.isEmpty) throw AddonException('DeepL: falta la API key');
    // Free keys end in ":fx" and use their own host.
    final apiHost = key.endsWith(':fx') ? 'api-free.deepl.com' : 'api.deepl.com';
    final out = <String>[];
    // DeepL takes up to 50 texts per request and 128 KiB per body.
    var i = 0;
    while (i < texts.length) {
      final batch = <String>[];
      var size = 0;
      while (i < texts.length && batch.length < 50 && size + texts[i].length < 60000) {
        size += texts[i].length;
        batch.add(texts[i++]);
      }
      final res = await host.http
          .post(
            Uri.https(apiHost, '/v2/translate'),
            headers: {
              'Authorization': 'DeepL-Auth-Key $key',
              'Content-Type': 'application/json',
              'User-Agent': host.userAgent,
            },
            body: jsonEncode({
              'text': batch,
              'source_lang': _lang(source, target: false),
              'target_lang': _lang(target, target: true),
              'tag_handling': 'html', // keeps <i>, <b> and the <br> line breaks
              'preserve_formatting': true,
            }),
          )
          .timeout(const Duration(seconds: 40));
      if (res.statusCode == 403) throw AddonException('DeepL: la API key no es válida');
      if (res.statusCode == 456) throw AddonException('DeepL: se ha agotado el cupo de caracteres del mes');
      if (res.statusCode != 200) throw AddonException('DeepL: error ${res.statusCode}');
      final list = asList(asMap(jsonDecode(utf8.decode(res.bodyBytes)))['translations']);
      out.addAll(list.map((t) => asStr(asMap(t)['text']) ?? ''));
    }
    return out;
  }
}
