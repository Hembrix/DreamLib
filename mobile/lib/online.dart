import 'dart:convert';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'title_source.dart';

const invalidChapter = FormatException('Данные главы недоступны');
final _number = RegExp(r'^\d{1,8}(?:\.\d{1,6})?$');
final _branch = RegExp(r'^\d{1,16}$');
final _controls = RegExp(r'[\x00-\x1f\x7f]');

String _chapterNumber(Object? value) {
  final normalized = value.toString().trim().replaceFirst(',', '.');
  if (!_number.hasMatch(normalized)) throw invalidChapter;
  return normalized;
}

bool _invalidSegment(String segment) =>
    segment.isEmpty ||
    segment == '.' ||
    segment == '..' ||
    segment.contains('/') ||
    segment.contains('\\') ||
    segment.contains(_controls);

bool _invalidPath(String path) {
  try {
    return path
        .split('/')
        .skip(1)
        .map(Uri.decodeComponent)
        .any(_invalidSegment);
  } on ArgumentError {
    return true;
  }
}

class EpisodeRef {
  final int id;
  final String volume, number, branch, team, name;
  final bool locked;
  const EpisodeRef(
    this.id,
    this.volume,
    this.number,
    this.branch,
    this.team,
    this.name,
    this.locked,
  );
  String get label => 'Том $volume · Глава $number';
  String positionKey(String book) => 'online/$book/$id';
  Uri link(TitleSource source) => source.remanga
      ? Uri.https('remanga.org', '/manga/${source.slug}/$id')
      : Uri.https(
          'mangalib.me',
          '/ru/${source.slug}/read/v$volume/c$number',
          branch == '0' ? null : {'bid': branch},
        );
  List<Object> pack() => [id, volume, number, branch, team, name, locked];
  factory EpisodeRef.unpack(List r) =>
      EpisodeRef(r[0], r[1], r[2], r[3], r[4], r[5], r[6]);
}

class PageSpec {
  final Uri url;
  final int width, height;
  const PageSpec(this.url, this.width, this.height);

  static PageSpec checked(Uri url, Map row) {
    final w = row['width'], h = row['height'];
    if (w is! int ||
        h is! int ||
        w <= 0 ||
        h <= 0 ||
        w * h > 48000000 ||
        w > 32000 ||
        h > 60000 ||
        url.scheme != 'https' ||
        url.port != 443 ||
        url.userInfo.isNotEmpty ||
        url.hasFragment ||
        url.pathSegments.any(_invalidSegment)) {
      throw invalidChapter;
    }
    return PageSpec(url, w, h);
  }
}

Future<Uint8List> readPublic(
  http.Client client,
  Uri url,
  String origin, {
  int limit = 8 * 1024 * 1024,
  bool image = false,
  Map<String, String>? form,
  Map<String, String> headers = const {},
}) async {
  Future<Uint8List> run() async {
    final req = http.Request(form == null ? 'GET' : 'POST', url)
      ..followRedirects = false
      ..headers.addAll(headers);
    if (form != null) req.bodyFields = form;
    req.headers['Referer'] = '$origin/';
    final res = await client.send(req).timeout(const Duration(seconds: 22));
    if (res.statusCode != 200 ||
        (image &&
            !(res.headers['content-type'] ?? '').toLowerCase().startsWith(
              'image/',
            ))) {
      throw invalidChapter;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in res.stream.timeout(const Duration(seconds: 22))) {
      if (bytes.length + part.length > limit) throw invalidChapter;
      bytes.add(part);
    }
    return bytes.takeBytes();
  }

  // Tall webtoon pages can still be receiving bytes after 22 seconds.
  return run().timeout(Duration(seconds: image ? 75 : 30));
}

class Online {
  final TitleSource source;
  const Online(this.source);

  Future<String> get(Uri uri) async {
    final client = http.Client();
    try {
      return utf8.decode(await readPublic(client, uri, source.page.origin));
    } finally {
      client.close();
    }
  }

  Future<List<EpisodeRef>> chapters(String branch) async {
    if (!source.remanga) {
      final uri = Uri.https(
        'api.cdnlibs.org',
        '/api/manga/${source.slug}/chapters',
      );
      return parseList(await get(uri), '0', 1);
    }
    if (!_branch.hasMatch(branch)) throw invalidChapter;
    final items = <int, EpisodeRef>{};
    int? expectedIndex;
    for (int page = 1; page <= 50; page++) {
      final uri = Uri.https('api.remanga.org', '/api/titles/chapters/', {
        'branch_id': branch,
        'page': '$page',
        'count': '100',
      });
      final rows = _rows(await get(uri), branch, page);
      // ReManga numbers rows from newest to oldest. A short response is
      // not necessarily the last one if the server limits the page size.
      for (final row in rows) {
        final index = int.tryParse(row['index'].toString());
        if (expectedIndex != null && index != expectedIndex) {
          throw invalidChapter;
        }
        if (index != null && index > 0) expectedIndex = index - 1;
      }
      for (final row in _episodes(rows, branch)) {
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

  List<EpisodeRef> parseList(String data, String branch, int page) =>
      _episodes(_rows(data, branch, page), branch);

  List<Map> _rows(String data, String branch, int page) {
    final root = jsonDecode(data);
    if (root is! Map) throw invalidChapter;
    final rem = source.remanga;
    if (rem &&
        (root['props'] is! Map ||
            root['props']['branch_id'].toString() != branch ||
            root['props']['page'].toString() != '$page')) {
      throw invalidChapter;
    }
    final rows = root[rem ? 'content' : 'data'];
    if (rows is! List ||
        (page == 1 && rows.isEmpty) ||
        rows.any((row) => row is! Map)) {
      throw invalidChapter;
    }
    return rows.cast<Map>();
  }

  List<EpisodeRef> _episodes(List<Map> rows, String branch) {
    final rem = source.remanga;
    final out = <int, EpisodeRef>{};
    for (final row in rows) {
      final volume = _chapterNumber(row[rem ? 'tome' : 'volume']);
      final number = _chapterNumber(row[rem ? 'chapter' : 'number']);
      final variants = rem ? [row] : row['branches'];
      if (variants is! List ||
          variants.isEmpty ||
          (!rem &&
              row['branches_count'] is int &&
              row['branches_count'] > variants.length)) {
        throw invalidChapter;
      }
      for (final v in variants) {
        if (v is! Map) throw invalidChapter;
        final id = v['id'];
        final key = rem ? branch : (v['branch_id'] ?? 0).toString();
        if (id is! int ||
            id <= 0 ||
            !_branch.hasMatch(key) ||
            out.containsKey(id) ||
            (rem &&
                v['branch_id'] != null &&
                v['branch_id'].toString() != branch)) {
          throw invalidChapter;
        }
        final teams = v[rem ? 'publishers' : 'teams'];
        final team = teams is List
            ? teams
                  .whereType<Map>()
                  .map((t) => t['name'])
                  .whereType<String>()
                  .map((name) => name.trim())
                  .where((name) => name.isNotEmpty)
                  .toSet()
                  .join(', ')
            : '';
        out[id] = EpisodeRef(
          id,
          volume,
          number,
          key,
          team,
          (row['name'] ?? '').toString().trim(),
          rem
              ? v['is_paid'] != false || v['is_published'] == false
              : v['expired_type'] != 0 ||
                    v['is_paid'] == true ||
                    row['is_paid'] == true,
        );
      }
    }
    return out.values.toList();
  }

  Future<List<PageSpec>> pages(EpisodeRef entry) async {
    if (entry.locked) throw invalidChapter;
    final url = source.remanga
        ? entry.link(source)
        : Uri.https('api.cdnlibs.org', '/api/manga/${source.slug}/chapter', {
            'number': entry.number,
            'volume': entry.volume,
            if (entry.branch != '0') 'branch_id': entry.branch,
          });
    return parsePages(await get(url), entry);
  }

  List<PageSpec> parsePages(String data, EpisodeRef entry) {
    if (entry.locked) throw invalidChapter;
    final out = <PageSpec>[];
    if (source.remanga) {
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
    } else {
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
    }
    if (out.isEmpty) throw invalidChapter;
    return out;
  }
}
