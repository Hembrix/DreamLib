part of 'manga_catalog.dart';

/// Site-specific wire formats. A new source must implement the entire
/// contract. No unknown site can inherit the URLs of a different catalog.
abstract class _MangaProvider {
  const _MangaProvider();
  static const fields = ['types', 'status', 'genres'];
  Uri get facets;
  Uri url(CatalogQuery query, int page, String? seed);
  CatalogOptions options(Map data);
  CatalogTitle? title(Map row);
  CatalogPage readPage(int page, Map body);

  CatalogOptions readOptions(Object? raw, {int? siteId}) {
    if (raw is! Map) throw _invalid;
    List<CatalogOption> read(String field) {
      final items = raw[field];
      if (items is! List || items.length > 600) throw _invalid;
      final options = <int, CatalogOption>{};
      for (final item in items.whereType<Map>()) {
        final id = item['id'], sites = item['site_ids'];
        final label = _name(item);
        if (id is! int ||
            id < 1 ||
            label.isEmpty ||
            item['is_hidden'] == true ||
            (siteId != null && sites is List && !sites.contains(siteId))) {
          continue;
        }
        options[id] = (id: id, label: label);
      }
      if (options.isEmpty) throw _invalid;
      return options.values.toList()
        ..sort((a, b) => a.label.compareTo(b.label));
    }

    return CatalogOptions(read('types'), read('status'), read('genres'));
  }

  CatalogTitle? readTitle(
    MangaSite site,
    Map row, {
    required Object? slug,
    required List<Object?> names,
    required List<String> sizes,
    Object? date,
    Object? score,
    bool relativeCover = false,
  }) {
    if (row['is_forbidden'] == true) return null;
    if (slug is! String ||
        slug.isEmpty ||
        slug.length > 218 ||
        slug.contains(RegExp(r'[/\\%?#]'))) {
      return null;
    }

    final source = TitleSource.match(site.titlePage(slug));
    if (source == null || source.slug != slug || source.provider != site) {
      return null;
    }
    final title = names
        .map((v) => _string(v, max: 480))
        .where((v) => v.isNotEmpty)
        .firstOrNull;
    if (title == null) return null;
    final cover = row['cover'];
    Uri? image;
    if (cover is Map) {
      for (final size in sizes) {
        final url = cover[size];
        if (url is! String || url.length > 2048 || url.isEmpty) continue;
        final img = Uri.tryParse(url);
        if (img == null) continue;
        final full =
            relativeCover &&
                !img.hasScheme &&
                !img.hasAuthority &&
                img.path.startsWith('/media/titles/')
            ? img.replace(scheme: 'https', host: site.host)
            : img;
        if (source.allowsCover(full)) {
          image = full;
          break;
        }
      }
    }

    final rating = double.tryParse('$score');
    final genres = row['genres'];
    return CatalogTitle(
      source,
      title,
      type: _name(row['type']),
      status: _name(row['status']),
      year: _year.firstMatch('$date')?.group(0) ?? '',
      rating: rating != null && rating > 0 && rating <= 10 ? rating : null,
      cover: image,
      genres: genres is List
          ? genres.map(_name).where((g) => g.isNotEmpty).take(32).toList()
          : const [],
    );
  }

  CatalogPage readRows(
    Object? rows, {
    required bool more,
    bool limited = false,
    String? seed,
  }) {
    if (rows is! List || rows.length > 150) throw _invalid;
    final items = <String, CatalogTitle>{};
    var denied = 0;
    for (final row in rows.whereType<Map>()) {
      if (row['is_forbidden'] == true) {
        denied++;
        continue;
      }
      final entry = title(row);
      if (entry != null) items[entry.key] = entry;
    }
    if (items.isEmpty && rows.length > denied) throw _invalid;
    return CatalogPage(
      items.values.toList(),
      more: more && rows.isNotEmpty,
      limited: limited,
      seed: seed,
    );
  }
}

class _ReManga extends _MangaProvider {
  const _ReManga();
  @override
  Uri get facets => Uri.https('api.remanga.org', '/api/forms/titles/', {
    'get': _MangaProvider.fields,
  });

  @override
  Uri url(CatalogQuery query, int page, String? seed) {
    final term = query.text.trim();
    final f = query.filter;
    final genres = f.genres.map((g) => '${g.id}').toSet().toList();
    return Uri.https('api.remanga.org', '/api/v2/search/catalog/', {
      'count': '30',
      'page': '$page',
      'ordering': switch (query.order) {
        MangaOrder.popular => '-score',
        MangaOrder.updates => '-chapter_date',
        MangaOrder.recent => '-id',
        MangaOrder.rating => '-avg_rating',
      },
      if (term.isNotEmpty) 'search': term,
      if (f.type != null) 'types': '${f.type!.id}',
      if (f.status != null) 'status': '${f.status!.id}',
      if (genres.isNotEmpty) 'genres': genres,
      if (f.fromYear != null) 'issue_year_gte': '${f.fromYear}',
      if (f.toYear != null) 'issue_year_lte': '${f.toYear}',
    });
  }

  @override
  CatalogOptions options(Map data) => readOptions(data['content']);

  @override
  CatalogTitle? title(Map row) => readTitle(
    MangaSite.remanga,
    row,
    slug: row['dir'],
    names: [row['main_name'], row['name'], row['secondary_name']],
    sizes: const ['mid', 'low', 'high'],
    relativeCover: true,
    date: row['issue_year'],
    score: row['avg_rating'],
  );

  @override
  CatalogPage readPage(int page, Map body) {
    // Pagination URLs are metadata only. Never fetch a server-provided URL.
    final next = body['next'];
    if (next != null) {
      final link = next is String ? Uri.tryParse(next) : null;
      if (link == null ||
          link.path != '/api/v2/search/catalog/' ||
          link.queryParameters['page'] != '${page + 1}') {
        throw _invalid;
      }
    }
    return readRows(body['results'], more: next != null);
  }
}

class _MangaLib extends _MangaProvider {
  const _MangaLib();
  @override
  Uri get facets => Uri.https('api.cdnlibs.org', '/api/constants', {
    'fields[]': _MangaProvider.fields,
  });

  @override
  Uri url(CatalogQuery query, int page, String? seed) {
    final term = query.text.trim();
    final f = query.filter;
    final genres = f.genres.map((g) => '${g.id}').toSet().toList();
    return Uri.https('api.cdnlibs.org', '/api/manga', {
      'site_id[]': '1',
      'page': '$page',
      'sort_by': switch (query.order) {
        MangaOrder.popular => 'rating_score',
        MangaOrder.updates => 'last_chapter_at',
        MangaOrder.recent => 'created_at',
        MangaOrder.rating => 'rate_avg',
      },
      'sort_type': 'desc',
      if (query.order == MangaOrder.rating) 'rate_min': '50',
      'fields[]': ['rate_avg', 'rate', 'releaseDate'],
      if (term.isNotEmpty) 'q': term,
      if (f.type != null) 'types[]': '${f.type!.id}',
      if (f.status != null) 'status[]': '${f.status!.id}',
      if (genres.isNotEmpty) 'genres[]': genres,
      if (f.fromYear != null) 'year_min': '${f.fromYear}',
      if (f.toYear != null) 'year_max': '${f.toYear}',
      if (page > 1 && seed != null && _validSeed.hasMatch(seed)) 'seed': seed,
    });
  }

  @override
  CatalogOptions options(Map data) => readOptions(data['data'], siteId: 1);

  @override
  CatalogTitle? title(Map row) {
    final slug = row['slug_url'];
    if ((row['site'] != null && row['site'] != 1) ||
        (row['model'] != null && row['model'] != 'manga') ||
        slug is! String ||
        (row['id'] != null && slug.split('--').first != row['id'].toString())) {
      return null;
    }
    return readTitle(
      MangaSite.mangalib,
      row,
      slug: slug,
      names: [row['rus_name'], row['name'], row['eng_name']],
      sizes: const ['md', 'default', 'thumbnail'],
      date: row['releaseDateString'],
      score: row['rating'] is Map ? row['rating']['average'] : null,
    );
  }

  @override
  CatalogPage readPage(int page, Map body) {
    final meta = body['meta'];
    if (meta is! Map || (meta['current_page'] ?? meta['page']) != page) {
      throw _invalid;
    }
    final limited = meta['catalog_limited'] == true;
    final next = body['links'];
    final more =
        !limited &&
        (meta['has_next_page'] ?? (next is Map && next['next'] != null)) ==
            true;
    final value = meta['seed'];
    final seed = value is String && _validSeed.hasMatch(value) ? value : null;
    return readRows(body['data'], more: more, limited: limited, seed: seed);
  }
}
