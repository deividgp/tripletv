import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../addons/ratings_service.dart';
import '../../state/app_state.dart';
import '../../state/category_pins.dart';
import '../../state/content_filter.dart';
import '../../state/genre_index.dart';
import '../../xtream/models.dart';
import '../catalog.dart';
import '../widgets/browse_pane.dart';
import 'content_filter_screen.dart';

/// The Películas browser (categories and posters). [initialCategory] and
/// [focusId] open it on a title (from a detail screen).
Widget moviesBrowser(BuildContext context, {Key? key, String? initialCategory, int? focusId}) {
  final client = context.read<AppState>().client!;
  final ratings = context.read<RatingsService>();
  final genres = context.read<GenreIndex>();
  final filter = context.read<ContentFilter>();
  final pins = context.read<CategoryPins>();
  return BrowsePane<VodItem>(
    key: key,
    loadCategories: () async => filter.categories(CatalogKind.movies, await client.vodCategories()),
    loadItems: (id) async =>
        await filter.itemsAsync(CatalogKind.movies, await client.vodItems(id), (m) => m.name, (m) => m.categoryId),
    onManageCategories: () => manageCategories(context, CatalogKind.movies, client.vodCategories),
    pins: pins,
    kind: CatalogKind.movies,
    onHideCategory: (c) => filter.toggleCategory(CatalogKind.movies, c.id, true),
    ratingFilter: RatingFilter(
      ratingOf: (m) => ratings.cached(vodRatingRequest(m)),
      prefetch: (items) => ratings.prefetch(items.take(400).map(vodRatingRequest)),
      pending: () => ratings.pending,
      listenable: ratings,
    ),
    nameOf: (v) => v.name,
    genres: GenreSupport(
      of: genres.movie,
      want: genres.want,
      pending: (items) => genres.pending == 0 ? 0 : genres.pendingOf(items.take(600)),
      listenable: genres,
    ),
    sortListenable: ratings,
    sorts: catalogSorts<VodItem>(
      ratings: ratings,
      request: vodRatingRequest,
      name: (v) => v.name,
      added: (v) => v.added,
      year: (v) => v.year,
      panelRating: (v) => v.rating,
    ),
    initialCategory: initialCategory,
    initialItem: focusId == null ? null : (m) => m.id == focusId,
    itemBuilder: (context, v, _, _) => MoviePoster(v, autofocus: v.id == focusId),
  );
}

/// The Series browser; see [moviesBrowser].
Widget seriesBrowser(BuildContext context, {Key? key, String? initialCategory, int? focusId}) {
  final client = context.read<AppState>().client!;
  final ratings = context.read<RatingsService>();
  final genres = context.read<GenreIndex>();
  final filter = context.read<ContentFilter>();
  final pins = context.read<CategoryPins>();
  return BrowsePane<SeriesItem>(
    key: key,
    loadCategories: () async => filter.categories(CatalogKind.series, await client.seriesCategories()),
    loadItems: (id) async =>
        await filter.itemsAsync(CatalogKind.series, await client.seriesItems(id), (s) => s.name, (s) => s.categoryId),
    onManageCategories: () => manageCategories(context, CatalogKind.series, client.seriesCategories),
    pins: pins,
    kind: CatalogKind.series,
    onHideCategory: (c) => filter.toggleCategory(CatalogKind.series, c.id, true),
    ratingFilter: RatingFilter(
      ratingOf: (s) => ratings.cached(seriesRatingRequest(s)),
      prefetch: (items) => ratings.prefetch(items.take(400).map(seriesRatingRequest)),
      pending: () => ratings.pending,
      listenable: ratings,
    ),
    nameOf: (s) => s.name,
    genres: GenreSupport(of: genres.series, want: (_) {}, pending: (_) => 0, listenable: genres),
    sortListenable: ratings,
    sorts: catalogSorts<SeriesItem>(
      ratings: ratings,
      request: seriesRatingRequest,
      name: (s) => s.name,
      added: (s) => s.added,
      year: (s) => s.year,
      panelRating: (s) => s.rating,
    ),
    initialCategory: initialCategory,
    initialItem: focusId == null ? null : (x) => x.id == focusId,
    itemBuilder: (context, s, _, _) => SeriesPoster(s, autofocus: s.id == focusId),
  );
}

/// Opens Películas or Series on [categoryId] with [focusId] focused.
Future<void> openCategory(
  BuildContext context, {
  required bool series,
  required String categoryId,
  required String categoryName,
  required int focusId,
}) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (context) => Scaffold(
      appBar: AppBar(title: Text('${series ? 'Series' : 'Películas'} · $categoryName')),
      body: series
          ? seriesBrowser(context, initialCategory: categoryId, focusId: focusId)
          : moviesBrowser(context, initialCategory: categoryId, focusId: focusId),
    ),
  ),
);
