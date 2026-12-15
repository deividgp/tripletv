import '../addons/addon.dart';

/// The Stremio source a title was last played from (kept in the history so
/// resuming can say so and offer it again).
class SavedSource {
  final String label;
  final String url;
  final Map<String, String>? headers;
  const SavedSource(this.label, this.url, [this.headers]);

  Map<String, dynamic> toJson() => {'label': label, 'url': url, if (headers != null) 'headers': headers};

  static SavedSource? fromJson(Object? j) {
    if (j is! Map || j['url'] is! String) return null;
    final h = j['headers'];
    return SavedSource(
      j['label'] as String? ?? '',
      j['url'] as String,
      h is Map ? {for (final e in h.entries) '${e.key}': '${e.value}'} : null,
    );
  }
}

class PlayItem {
  /// Stable id within a list: `m:<streamId>`, `e:<episodeId>` or `l:<streamId>`.
  final String id;
  final String url;
  final String title;
  final String? logo;
  final ContentInfo content;

  /// For episodes: the series they belong to (history marks it "in progress").
  final int? seriesId;

  /// Played from a Stremio source (lib/stremio): its links expire. [listUrl]
  /// is the IPTV list's own link for the same title, kept for the history.
  final bool fromSource;
  final String? listUrl;

  /// HTTP headers the source asks for (Stremio's proxyHeaders).
  final Map<String, String>? headers;

  /// When played from a source: which one.
  final SavedSource? source;

  const PlayItem({
    required this.id,
    required this.url,
    required this.title,
    required this.content,
    this.logo,
    this.seriesId,
    this.fromSource = false,
    this.listUrl,
    this.headers,
    this.source,
  });

  /// What the history keeps: the list's link when there is one (a source's
  /// link would be expired by the next "Seguir viendo"); otherwise it stays
  /// marked [fromSource] so resuming looks for sources again.
  PlayItem forHistory() => !fromSource
      ? this
      : listUrl != null
      ? PlayItem(
          id: id,
          url: listUrl!,
          title: title,
          content: content.copyWith(streamUrl: listUrl),
          logo: logo,
          seriesId: seriesId,
          source: source ?? SavedSource('', url, headers),
        )
      : PlayItem(
          id: id,
          url: url,
          title: title,
          content: content,
          logo: logo,
          seriesId: seriesId,
          fromSource: true,
          source: source ?? SavedSource('', url, headers),
        );

  bool get isLive => content.kind == ContentKind.live;

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'title': title,
    'logo': logo,
    'seriesId': seriesId,
    if (fromSource) 'fromSource': true,
    if (source != null) 'source': source!.toJson(),
    'content': content.toJson(),
  };

  factory PlayItem.fromJson(Map<String, dynamic> j) => PlayItem(
    id: j['id'] as String,
    url: j['url'] as String,
    title: j['title'] as String,
    logo: j['logo'] as String?,
    seriesId: j['seriesId'] as int?,
    fromSource: j['fromSource'] == true,
    source: SavedSource.fromJson(j['source']),
    content: ContentInfo.fromJson(Map<String, dynamic>.from(j['content'] as Map)),
  );
}
