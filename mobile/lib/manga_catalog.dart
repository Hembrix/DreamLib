import 'dart:convert';

import 'package:http/http.dart' as http;

import 'online.dart';
import 'title_source.dart';
import 'media_sources.dart';
export 'media_sources.dart' show MangaSite;

part 'manga_providers.dart';

extension MangaCatalogEndpoint on MangaSite {
  _MangaProvider get _provider => switch (this) {
    MangaSite.remanga => const _ReManga(),
    MangaSite.mangalib => const _MangaLib(),
  };
  Uri get facets => _provider.facets;
}

enum MangaOrder {
  popular('Популярное'),
  updates('Обновления'),
  recent('Новинки'),
  rating('По рейтингу');

  final String label;
  const MangaOrder(this.label);
}

typedef CatalogOption = ({int id, String label});

class CatalogFilter {
  final List<CatalogOption> genres;
  final CatalogOption? type, status;
  final int? fromYear, toYear;

  const CatalogFilter({
    this.genres = const [],
    this.type,
    this.status,
    this.fromYear,
    this.toYear,
  });

  int get count =>
      genres.length +
      (type == null ? 0 : 1) +
      (status == null ? 0 : 1) +
      (fromYear == null && toYear == null ? 0 : 1);

  // An index can briefly disagree with a returned title's current metadata.
  // Drop explicit contradictions. A missing field is not a negative match.
  bool accepts(CatalogTitle title) {
    bool differs(CatalogOption? selected, String value) =>
        selected != null &&
        value.isNotEmpty &&
        selected.label.trim().toLowerCase() != value.trim().toLowerCase();
    if (differs(type, title.type) || differs(status, title.status)) {
      return false;
    }
    final year = int.tryParse(title.year);
    if (year != null &&
        (fromYear != null && year < fromYear! ||
            toYear != null && year > toYear!)) {
      return false;
    }
    return true;
  }

  Iterable<String> get labels sync* {
    if (type != null) yield type!.label;
    if (status != null) yield status!.label;
    if (fromYear != null && toYear != null) {
      yield fromYear == toYear ? '$fromYear' : '$fromYear–$toYear';
    } else if (fromYear != null) {
      yield 'С $fromYear';
    } else if (toYear != null) {
      yield 'До $toYear';
    }
    for (final g in genres) {
      yield g.label;
    }
  }
}

class CatalogQuery {
  final MangaSite site;
  final String text;
  final MangaOrder order;
  final CatalogFilter filter;
  const CatalogQuery(
    this.site, {
    this.text = '',
    this.order = MangaOrder.popular,
    this.filter = const CatalogFilter(),
  });

  Uri url(int page, {String? seed}) {
    if (page <= 0) throw ArgumentError.value(page);
    return site._provider.url(this, page, seed);
  }
}

const _invalid = FormatException('Не удалось прочитать каталог');
final _validSeed = RegExp(r'^[a-zA-Z0-9_-]{1,96}$');
final _year = RegExp(r'\b[12]\d{3}\b');
String _string(Object? value, {int max = 240}) {
  if (value is! String || value.length > max) return '';
  return value.trim().replaceAll(RegExp(r'\s+'), ' ');
}

String _name(Object? option) =>
    option is Map ? _string(option['name'] ?? option['label'], max: 80) : '';

class CatalogOptions {
  final List<CatalogOption> types, statuses, genres;
  const CatalogOptions(this.types, this.statuses, this.genres);

  factory CatalogOptions.parse(MangaSite site, Object? data) {
    if (data is! Map) throw _invalid;
    return site._provider.options(data);
  }
}

class CatalogTitle {
  final TitleSource source;
  final String title, type, status, year;
  final double? rating;
  final Uri? cover;
  final List<String> genres;
  const CatalogTitle(
    this.source,
    this.title, {
    this.type = '',
    this.status = '',
    this.year = '',
    this.rating,
    this.cover,
    this.genres = const [],
  });

  String get key => source.key;
  String get caption => [type, year].where((s) => s.isNotEmpty).join(' · ');
  String get summary => [
    type,
    year,
    status,
    if (rating != null) '★ ${rating!.toStringAsFixed(1)}',
  ].where((s) => s.isNotEmpty).join(' · ');

  static CatalogTitle? parse(MangaSite site, Map row) =>
      site._provider.title(row);
}

class CatalogPage {
  final List<CatalogTitle> titles;
  final bool more, limited;
  final String? seed;
  const CatalogPage(
    this.titles, {
    this.more = false,
    this.limited = false,
    this.seed,
  });

  factory CatalogPage.parse(MangaSite site, int page, Object? body) {
    if (body is! Map) throw _invalid;
    return site._provider.readPage(page, body);
  }

  CatalogPage filtered(CatalogFilter filter) {
    if (filter.count == 0) return this;
    return CatalogPage(
      titles.where(filter.accepts).toList(),
      more: more,
      limited: limited,
      seed: seed,
    );
  }
}

class MangaApi {
  const MangaApi();
  Future<TitleInfo> details(CatalogTitle book) => book.source.fetch();
  Future<Object?> _load(MangaSite site, Uri url) async {
    final client = http.Client();
    try {
      final bytes = await readPublic(
        client,
        url,
        site.page.origin,
        limit: 3 * 1024 * 1024,
      );
      return jsonDecode(utf8.decode(bytes));
    } finally {
      client.close();
    }
  }

  Future<CatalogOptions> options(MangaSite site) async =>
      CatalogOptions.parse(site, await _load(site, site.facets));

  Future<CatalogPage> fetch(
    CatalogQuery query,
    int page, {
    String? seed,
  }) async => CatalogPage.parse(
    query.site,
    page,
    await _load(query.site, query.url(page, seed: seed)),
  ).filtered(query.filter);
}
