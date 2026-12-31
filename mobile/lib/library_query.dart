import 'media_sources.dart';

/// Local matching is deliberately different from a site's own search. Every
/// word must be present somewhere in the saved metadata, in any order.
class LibraryQuery {
  static final _separators = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);
  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(_separators, ' ')
      .trim();

  final List<String> _words;
  LibraryQuery(String text)
    : _words = _normalize(text)
          .split(' ')
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList();

  bool get empty => _words.isEmpty;
  bool matches(Iterable<String> fields) {
    if (empty) return true;
    final metadata = _normalize(fields.join(' '));
    return _words.every(metadata.contains);
  }
}

extension SourceTerms on MediaSource {
  Iterable<String> get searchTerms sync* {
    yield label;
    yield host;
    if (label.contains(' ')) yield label.replaceAll(' ', '');
    switch (this) {
      case MangaSite site:
        yield switch (site) {
          MangaSite.remanga => 'Реманга',
          MangaSite.mangalib => 'Мангалиб',
        };
      case AnimeSource site:
        yield* site.aliases;
        yield switch (site) {
          AnimeSource.libria => 'Анилибрия Анилиберти',
          AnimeSource.dreamCast => 'Дримкаст',
        };
    }
  }
}
