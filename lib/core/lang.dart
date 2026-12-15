// Language code helpers. The app stores ISO 639-1 codes ("es", "en", "pt-BR");
// streams and some addons use ISO 639-2 ("spa", "eng", "pob").

class Lang {
  final String code1; // ISO 639-1 (or 639-1 + region)
  final List<String> code2; // ISO 639-2 variants (B and T)
  final String name;
  const Lang(this.code1, this.code2, this.name);
}

const List<Lang> kLanguages = [
  // OpenSubtitles also uses spl (Latin American), spn and ea for Spanish.
  Lang('es', ['spa', 'spl', 'spn', 'ea'], 'Español'),
  Lang('en', ['eng'], 'Inglés'),
  Lang('ca', ['cat'], 'Catalán'),
  Lang('eu', ['baq', 'eus'], 'Euskera'),
  Lang('gl', ['glg'], 'Gallego'),
  Lang('pt-PT', ['por'], 'Portugués'),
  Lang('pt-BR', ['pob'], 'Portugués (Brasil)'),
  Lang('fr', ['fre', 'fra'], 'Francés'),
  Lang('de', ['ger', 'deu'], 'Alemán'),
  Lang('it', ['ita'], 'Italiano'),
  Lang('nl', ['dut', 'nld'], 'Neerlandés'),
  Lang('ru', ['rus'], 'Ruso'),
  Lang('pl', ['pol'], 'Polaco'),
  Lang('ro', ['rum', 'ron'], 'Rumano'),
  Lang('tr', ['tur'], 'Turco'),
  Lang('ar', ['ara'], 'Árabe'),
  Lang('zh-CN', ['chi', 'zho'], 'Chino'),
  Lang('ja', ['jpn'], 'Japonés'),
  Lang('ko', ['kor'], 'Coreano'),
  Lang('sv', ['swe'], 'Sueco'),
  Lang('no', ['nor', 'nob', 'nno'], 'Noruego'),
  Lang('da', ['dan'], 'Danés'),
  Lang('fi', ['fin'], 'Finés'),
  Lang('el', ['gre', 'ell'], 'Griego'),
  Lang('he', ['heb'], 'Hebreo'),
  Lang('hu', ['hun'], 'Húngaro'),
  Lang('cs', ['cze', 'ces'], 'Checo'),
  Lang('sk', ['slo', 'slk'], 'Eslovaco'),
  Lang('uk', ['ukr'], 'Ucraniano'),
  Lang('bg', ['bul'], 'Búlgaro'),
  Lang('hr', ['hrv', 'scr'], 'Croata'),
  Lang('sr', ['srp', 'scc'], 'Serbio'),
  Lang('sl', ['slv'], 'Esloveno'),
  Lang('fa', ['per', 'fas'], 'Persa'),
  Lang('hi', ['hin'], 'Hindi'),
  Lang('th', ['tha'], 'Tailandés'),
  Lang('vi', ['vie'], 'Vietnamita'),
  Lang('id', ['ind'], 'Indonesio'),
  Lang('ms', ['may', 'msa'], 'Malayo'),
  Lang('et', ['est'], 'Estonio'),
  Lang('lv', ['lav'], 'Letón'),
  Lang('lt', ['lit'], 'Lituano'),
  Lang('is', ['ice', 'isl'], 'Islandés'),
  Lang('sq', ['alb', 'sqi'], 'Albanés'),
];

Lang? findLang(String? code) {
  if (code == null || code.isEmpty) return null;
  final c = code.toLowerCase();
  for (final l in kLanguages) {
    if (l.code1.toLowerCase() == c) return l;
  }
  for (final l in kLanguages) {
    if (l.code2.contains(c)) return l;
  }
  // "pt" alone, "es-419", "en-US"...
  final base = c.split(RegExp('[-_]')).first;
  for (final l in kLanguages) {
    if (l.code1.toLowerCase().split('-').first == base) return l;
  }
  return null;
}

String langName(String? code) => findLang(code)?.name ?? (code ?? '?');

/// Whether a track/subtitle language [code] matches the preferred language [pref].
bool langMatches(String? code, String pref) {
  final a = findLang(code);
  final b = findLang(pref);
  return a != null && b != null && a.code1 == b.code1;
}

/// mpv `alang`/`slang` value: every code variant of the given languages.
String mpvLangList(List<String> prefs) {
  final out = <String>[];
  for (final p in prefs) {
    final l = findLang(p);
    if (l == null) {
      out.add(p);
      continue;
    }
    out.add(l.code1.split('-').first.toLowerCase());
    out.addAll(l.code2);
  }
  return out.toSet().join(',');
}
