import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon.dart';
import '../addons/addon_manager.dart';
import '../core/lang.dart';
import '../ui/widgets/tv_text_field.dart';

/// Searches every enabled subtitle addon and lets the user pick a result.
class SubtitleSearchPanel extends StatefulWidget {
  final ContentInfo content;
  final List<String> languages;
  final Future<ContentInfo> Function() enrich;
  final Future<void> Function(SubtitleResult) onPick;

  const SubtitleSearchPanel({
    super.key,
    required this.content,
    required this.languages,
    required this.enrich,
    required this.onPick,
  });

  @override
  State<SubtitleSearchPanel> createState() => _SubtitleSearchPanelState();
}

class _SubtitleSearchPanelState extends State<SubtitleSearchPanel> {
  late final _title = TextEditingController(text: widget.content.title);
  late final _season = TextEditingController(text: widget.content.season?.toString() ?? '');
  late final _episode = TextEditingController(text: widget.content.episode?.toString() ?? '');
  bool _allLanguages = false;
  bool _loading = false;
  String? _downloading;
  SearchOutcome? _outcome;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _outcome = null;
    });
    var c = await widget.enrich();
    final edited = _title.text.trim();
    final s = int.tryParse(_season.text);
    final e = int.tryParse(_episode.text);
    if (edited.isNotEmpty && edited != widget.content.title) {
      // The user corrected the title: ignore the panel ids, they were probably wrong.
      c = ContentInfo(
        kind: c.kind,
        title: edited,
        year: c.year,
        season: s,
        episode: e,
        streamUrl: c.streamUrl,
        fileHash: c.fileHash,
        fileSize: c.fileSize,
        fileName: c.fileName,
      );
    } else {
      c = c.copyWith(season: s, episode: e);
    }
    if (!mounted) return;
    final langs = _allLanguages ? kLanguages.map((l) => l.code1).toList() : widget.languages;
    final out = await context.read<AddonManager>().search(SubtitleQuery(c, langs));
    if (mounted) {
      setState(() {
        _outcome = out;
        _loading = false;
      });
    }
  }

  Future<void> _pick(SubtitleResult r) async {
    setState(() => _downloading = r.ref);
    try {
      await widget.onPick(r);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _downloading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEpisode = widget.content.kind == ContentKind.episode;
    final out = _outcome;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TvTextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Título', isDense: true),
          onSubmitted: (_) => _search(),
        ),
        if (isEpisode)
          Row(
            children: [
              Expanded(
                child: TvTextField(
                  controller: _season,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Temporada', isDense: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TvTextField(
                  controller: _episode,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Episodio', isDense: true),
                ),
              ),
            ],
          ),
        SwitchListTile(
          visualDensity: VisualDensity.compact,
          contentPadding: EdgeInsets.zero,
          title: Text(_allLanguages ? 'Todos los idiomas' : 'Idiomas: ${widget.languages.map(langName).join(', ')}'),
          value: _allLanguages,
          onChanged: (v) {
            setState(() => _allLanguages = v);
            _search();
          },
        ),
        FilledButton.icon(
          onPressed: _loading ? null : _search,
          icon: const Icon(Icons.search),
          label: const Text('Buscar'),
        ),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (out != null)
          for (final e in out.errors.entries)
            Text('${e.key}: ${e.value}', style: const TextStyle(color: Colors.orangeAccent, fontSize: 14)),
        if (out != null && out.results.isEmpty && !_loading)
          const Padding(padding: EdgeInsets.all(16), child: Text('Sin resultados')),
        if (out != null)
          Expanded(
            child: ListView.builder(
              itemCount: out.results.length,
              itemBuilder: (context, i) {
                final r = out.results[i];
                return ListTile(
                  autofocus: i == 0,
                  visualDensity: VisualDensity.compact,
                  leading: _downloading == r.ref
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(r.language.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold)),
                  title: Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [
                      r.addonName,
                      if (r.hashMatch) 'sincronizado con este archivo',
                      if (r.downloads != null) '${r.downloads} descargas',
                      if (r.hearingImpaired) 'SDH',
                    ].join(' · '),
                  ),
                  onTap: () => _downloading == null ? _pick(r) : null,
                );
              },
            ),
          )
        else
          const Spacer(),
      ],
    );
  }
}
