part of 'online.dart';

extension _ChapterSource on TitleSource {
  _ChapterProvider get reader => switch (provider) {
    MangaSite.remanga => const _ReMangaChapters(),
    MangaSite.mangalib => const _MangaLibChapters(),
  };
}

abstract class _ChapterProvider {
  const _ChapterProvider();

  Uri link(TitleSource source, EpisodeRef chapter);
  Future<List<EpisodeRef>> chapters(Online api, String branch);
  List<EpisodeRef> parseList(String data, String branch, int page);
  Uri pagesUrl(TitleSource source, EpisodeRef entry);
  List<PageSpec> parsePages(TitleSource source, String data, EpisodeRef entry);

  List<Map> rowsOf(Object? rows, int page) {
    if (rows is! List ||
        (page == 1 && rows.isEmpty) ||
        rows.any((row) => row is! Map)) {
      throw invalidChapter;
    }
    return rows.cast<Map>();
  }

  /// Validate identities and normalize publisher names after the site-specific
  /// access rules and translation IDs have been read.
  EpisodeRef entry({
    required Object? id,
    required String branch,
    required Object? volume,
    required Object? number,
    required Object? teams,
    required Object? name,
    required bool locked,
  }) {
    if (id is! int || id <= 0 || !_branch.hasMatch(branch)) {
      throw invalidChapter;
    }
    final team = teams is List
        ? teams
              .whereType<Map>()
              .map((t) => t['name'])
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .join(', ')
        : '';
    return EpisodeRef(
      id,
      _chapterNumber(volume),
      _chapterNumber(number),
      branch,
      team,
      (name ?? '').toString().trim(),
      locked,
    );
  }
}

class _ReMangaChapters extends _ChapterProvider {
  const _ReMangaChapters();

  @override
  Uri link(TitleSource source, EpisodeRef chapter) =>
      Uri.https(source.provider.host, '/manga/${source.slug}/${chapter.id}');

  @override
  Future<List<EpisodeRef>> chapters(Online api, String branch) async {
    if (!_branch.hasMatch(branch)) throw invalidChapter;
    final items = <int, EpisodeRef>{};
    int? expectedIndex;
    for (int page = 1; page <= 50; page++) {
      final uri = Uri.https('api.remanga.org', '/api/titles/chapters/', {
        'branch_id': branch,
        'page': '$page',
        'count': '100',
      });
      final rows = _rows(await api.get(uri), branch, page);
      // ReManga numbers rows from newest to oldest. A short response is
      // not necessarily the last one if the server limits the page size.
      for (final row in rows) {
        final index = int.tryParse(row['index'].toString());
        if (expectedIndex != null && index != expectedIndex) {
          throw invalidChapter;
        }
        if (index != null && index > 0) expectedIndex = index - 1;
      }
      for (final row in episodes(rows, branch)) {
        if (items.containsKey(row.id)) throw invalidChapter;
        items[row.id] = row;
      }
      if (expectedIndex == 0 || (expectedIndex == null && rows.length < 100)) {
        return items.values.toList().reversed.toList();
      }
      if (rows.isEmpty) throw invalidChapter;
    }
    throw invalidChapter;
  }

  @override
  List<EpisodeRef> parseList(String data, String branch, int page) =>
      episodes(_rows(data, branch, page), branch);

  List<Map> _rows(String data, String branch, int page) {
    final root = jsonDecode(data);
    if (root is! Map ||
        root['props'] is! Map ||
        root['props']['branch_id'].toString() != branch ||
        root['props']['page'].toString() != '$page') {
      throw invalidChapter;
    }
    return rowsOf(root['content'], page);
  }

  List<EpisodeRef> episodes(List<Map> rows, String branch) {
    final out = <int, EpisodeRef>{};
    for (final row in rows) {
      if (row['branch_id'] != null && row['branch_id'].toString() != branch) {
        throw invalidChapter;
      }
      final item = entry(
        id: row['id'],
        branch: branch,
        volume: row['tome'],
        number: row['chapter'],
        teams: row['publishers'],
        name: row['name'],
        locked: row['is_paid'] != false || row['is_published'] == false,
      );
      if (out.containsKey(item.id)) throw invalidChapter;
      out[item.id] = item;
    }
    return out.values.toList();
  }

  @override
  Uri pagesUrl(TitleSource source, EpisodeRef entry) => link(source, entry);

  @override
  List<PageSpec> parsePages(TitleSource source, String data, EpisodeRef entry) {
    final out = <PageSpec>[];
    final doc = html.parse(data);
    final row = doc
        .querySelectorAll('script')
        .expand((s) => publicRows(s.text.trim()))
        .where(
          (r) =>
              r['id'] == entry.id &&
              r['branch_id'].toString() == entry.branch &&
              r['is_paid'] == false &&
              r['pages'] is List,
        )
        .firstOrNull;
    if (row == null ||
        row['title_id'] is! int ||
        row['title_id'] <= 0 ||
        row['is_published'] == false) {
      throw invalidChapter;
    }
    for (final group in row['pages']) {
      if (group is! List || group.isEmpty) throw invalidChapter;
      for (final part in group) {
        if (part is! Map || part['link'] is! String || out.length >= 600) {
          throw invalidChapter;
        }
        final url = Uri.parse(part['link']);
        if (!RegExp(r'^img\d+\.reimg2\.org$').hasMatch(url.host) ||
            !url.path.startsWith('/images/${row['title_id']}/')) {
          throw invalidChapter;
        }
        out.add(PageSpec.checked(url, part));
      }
    }

    return out;
  }
}

class _MangaLibChapters extends _ChapterProvider {
  const _MangaLibChapters();

  @override
  Uri link(TitleSource source, EpisodeRef chapter) => Uri.https(
    source.provider.host,
    '/ru/${source.slug}/read/v${chapter.volume}/c${chapter.number}',
    chapter.branch == '0' ? null : {'bid': chapter.branch},
  );

  @override
  Future<List<EpisodeRef>> chapters(Online api, String branch) async {
    final uri = Uri.https(
      'api.cdnlibs.org',
      '/api/manga/${api.source.slug}/chapters',
    );
    return parseList(await api.get(uri), '0', 1);
  }

  @override
  List<EpisodeRef> parseList(String data, String branch, int page) {
    final root = jsonDecode(data);
    if (root is! Map) throw invalidChapter;
    final rows = rowsOf(root['data'], page);
    final out = <int, EpisodeRef>{};
    for (final row in rows) {
      final variants = row['branches'];
      if (variants is! List ||
          variants.isEmpty ||
          (row['branches_count'] is int &&
              row['branches_count'] > variants.length)) {
        throw invalidChapter;
      }
      for (final v in variants) {
        if (v is! Map) throw invalidChapter;
        final item = entry(
          id: v['id'],
          branch: (v['branch_id'] ?? 0).toString(),
          volume: row['volume'],
          number: row['number'],
          teams: v['teams'],
          name: row['name'],
          locked:
              v['expired_type'] != 0 ||
              v['is_paid'] == true ||
              row['is_paid'] == true ||
              v['is_published'] == false ||
              row['is_published'] == false,
        );
        if (out.containsKey(item.id)) throw invalidChapter;
        out[item.id] = item;
      }
    }
    return out.values.toList();
  }

  @override
  Uri pagesUrl(TitleSource source, EpisodeRef entry) =>
      Uri.https('api.cdnlibs.org', '/api/manga/${source.slug}/chapter', {
        'number': entry.number,
        'volume': entry.volume,
        if (entry.branch != '0') 'branch_id': entry.branch,
      });

  @override
  List<PageSpec> parsePages(TitleSource source, String data, EpisodeRef entry) {
    final out = <PageSpec>[];
    final root = jsonDecode(data);
    if (root is! Map) throw invalidChapter;
    final r = root['data'];
    if (r is! Map ||
        r['id'] != entry.id ||
        r['manga_id'].toString() != source.slug.split('--').first ||
        r['expired_type'] != 0 ||
        r['is_paid'] == true ||
        r['is_published'] == false ||
        (r['branch_id'] ?? 0).toString() != entry.branch ||
        _chapterNumber(r['volume']) != entry.volume ||
        _chapterNumber(r['number']) != entry.number ||
        r['pages'] is! List) {
      throw invalidChapter;
    }
    for (final part in r['pages']) {
      if (part is! Map || part['url'] is! String || out.length >= 600) {
        throw invalidChapter;
      }
      final path = part['url'].toString().replaceFirst(RegExp(r'^/+'), '/');
      if (part['chapter_id'] != entry.id ||
          part['external'] != 0 ||
          // The compressed server returns a full page even for a source
          // that also declares a tiled representation.
          part['chunks'] is! int ||
          part['chunks'] < 0 ||
          !path.startsWith('/manga/') ||
          path.contains('\\') ||
          path.contains('?') ||
          path.contains('#') ||
          _invalidPath(path)) {
        throw invalidChapter;
      }
      final uri = Uri.parse('https://img3.cdnlibs.org$path');
      final parts = uri.pathSegments;
      if (parts.length < 5 ||
          parts[2] != 'chapters' ||
          parts[3] != entry.id.toString()) {
        throw invalidChapter;
      }
      out.add(PageSpec.checked(uri, part));
    }

    return out;
  }
}
