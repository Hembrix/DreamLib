import 'dart:convert';

import 'package:http/http.dart' as http;

import 'online.dart';
import 'title_source.dart';

enum MangaSite {
  remanga('ReManga', 'remanga.org'),
  mangalib('MangaLib', 'mangalib.me');

  final String label, host;
  const MangaSite(this.label, this.host);
  Uri get page => Uri.https(host, this == remanga ? '/catalog' : '/ru/catalog');
  Uri get facets => this == remanga
      ? Uri.https('api.remanga.org', '/api/forms/titles/', {'get': _fields})
      : Uri.https('api.cdnlibs.org', '/api/constants', {'fields[]': _fields});
  static const _fields = ['types', 'status', 'genres'];
}

enum MangaOrder {
  popular('Популярное', '-score', 'rating_score'),
  updates('Обновления', '-chapter_date', 'last_chapter_at'),
  recent('Новинки', '-id', 'created_at'),
  rating('По рейтингу', '-avg_rating', 'rate_avg');

  final String label, remanga, mangalib;
  const MangaOrder(this.label, this.remanga, this.mangalib);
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
    final term = text.trim();
    final f = filter;
    final genres = f.genres.map((g) => '${g.id}').toSet().toList();
    if (site == MangaSite.remanga) {
      return Uri.https('api.remanga.org', '/api/v2/search/catalog/', {
        'count': '30',
        'page': '$page',
        'ordering': order.remanga,
        if (term.isNotEmpty) 'search': term,
        if (f.type != null) 'types': '${f.type!.id}',
        if (f.status != null) 'status': '${f.status!.id}',
        if (genres.isNotEmpty) 'genres': genres,
        if (f.fromYear != null) 'issue_year_gte': '${f.fromYear}',
        if (f.toYear != null) 'issue_year_lte': '${f.toYear}',
      });
    }
    return Uri.https('api.cdnlibs.org', '/api/manga', {
      'site_id[]': '1',
      'page': '$page',
      'sort_by': order.mangalib,
      'sort_type': 'desc',
      if (order == MangaOrder.rating) 'rate_min': '50',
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
    final raw = data[site == MangaSite.remanga ? 'content' : 'data'];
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
            (site == MangaSite.mangalib &&
                sites is List &&
                !sites.contains(1))) {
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

  static CatalogTitle? parse(MangaSite site, Map row) {
    final rem = site == MangaSite.remanga;
    if (row['is_forbidden'] == true) return null;
    if (!rem &&
        ((row['site'] != null && row['site'] != 1) ||
            (row['model'] != null && row['model'] != 'manga'))) {
      return null;
    }
    final slug = row[rem ? 'dir' : 'slug_url'];
    if (slug is! String ||
        slug.isEmpty ||
        slug.length > 218 ||
        slug.contains(RegExp(r'[/\\%?#]'))) {
      return null;
    }
    if (!rem &&
        row['id'] != null &&
        slug.split('--').first != row['id'].toString()) {
      return null;
    }
    final path = rem ? '/manga/$slug/main' : '/ru/manga/$slug';
    final source = TitleSource.match(Uri.https(site.host, path));
    if (source == null || source.slug != slug) return null;
    final title = [
      if (rem) row['main_name'] else row['rus_name'],
      row['name'],
      row[rem ? 'secondary_name' : 'eng_name'],
    ].map((v) => _string(v, max: 480)).where((v) => v.isNotEmpty).firstOrNull;
    if (title == null) return null;
    final cover = row['cover'];
    Uri? image;
    if (cover is Map) {
      for (final size
          in rem ? ['mid', 'low', 'high'] : ['md', 'default', 'thumbnail']) {
        final url = cover[size];
        if (url is! String || url.length > 2048 || url.isEmpty) continue;
        final img = Uri.tryParse(url);
        if (img == null) continue;
        final full =
            rem &&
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
    final date = rem ? row['issue_year'] : row['releaseDateString'];
    final score = rem
        ? row['avg_rating']
        : row['rating'] is Map
        ? row['rating']['average']
        : null;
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
    final rem = site == MangaSite.remanga;
    final rows = body[rem ? 'results' : 'data'];
    if (rows is! List || rows.length > 150) throw _invalid;
    bool more = false, limited = false;
    String? seed;
    // Never follow pagination URLs from the response. Each request is built
    // locally with the same search term, sort order and filters.
    if (rem) {
      final next = body['next'];
      if (next != null) {
        final link = next is String ? Uri.tryParse(next) : null;
        if (link == null ||
            link.path != '/api/v2/search/catalog/' ||
            link.queryParameters['page'] != '${page + 1}') {
          throw _invalid;
        }
        more = true;
      }
    } else {
      final meta = body['meta'];
      if (meta is! Map || (meta['current_page'] ?? meta['page']) != page) {
        throw _invalid;
      }
      limited = meta['catalog_limited'] == true;
      final next = body['links'];
      more =
          !limited &&
          (meta['has_next_page'] ?? (next is Map && next['next'] != null)) ==
              true;
      final value = meta['seed'];
      if (value is String && _validSeed.hasMatch(value)) seed = value;
    }
    final items = <String, CatalogTitle>{};
    var denied = 0;
    for (final row in rows.whereType<Map>()) {
      if (row['is_forbidden'] == true) {
        denied++;
        continue;
      }
      final title = CatalogTitle.parse(site, row);
      if (title != null) items[title.key] = title;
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
  );
}
