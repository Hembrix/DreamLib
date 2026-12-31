import 'anime_library.dart';
import 'anime_models.dart';
import 'manga_catalog.dart';
import 'library_query.dart';
import 'shelf.dart';

/// Lookup only through canonical source keys. Offline matches never become
/// catalog pages, so a retry can replace them without changing any saved data.
List<CatalogTitle> savedBooks(
  Iterable<Item> items,
  MangaSite site,
  String term,
) {
  final result = <CatalogTitle>[];
  final query = LibraryQuery(term);
  for (final item in items) {
    final source = item.source;
    if (source == null || source.provider != site) continue;
    if (!item.matchesQuery(query)) continue;
    result.add(
      CatalogTitle(source, item.title, genres: item.info?.genres ?? const []),
    );
  }
  return result;
}

bool matchesAnime(AnimeRelease data, LibraryQuery query) {
  final info = data.info;
  if (query.empty) return true;
  return query.matches([
    info.title,
    info.english,
    info.alias,
    ...info.source.searchTerms,
    info.format,
    info.year,
    data.studio,
    data.dubbers,
    ...data.genres,
  ]);
}

List<AnimeSummary> savedAnime(
  AnimeLibrary library,
  AnimeSource site,
  String term,
) {
  final query = LibraryQuery(term);
  return [
    for (final item in library.items.values)
      if (item.release.info.source == site && matchesAnime(item.release, query))
        item.release.info,
  ];
}
