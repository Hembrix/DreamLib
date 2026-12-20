import 'dart:convert';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'title_source.dart';

const invalidChapter = FormatException('Данные главы недоступны');
final _number = RegExp(r'^\d{1,8}(?:\.\d{1,6})?$');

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
        url.pathSegments.any(
          (e) => e == '..' || e.contains('/') || e.contains('\\'),
        )) {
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
}) async {
  Future<Uint8List> run() async {
    final req = http.Request('GET', url)..followRedirects = false;
    req.headers['Referer'] = '$origin/';
    final res = await client.send(req);
    if (res.statusCode != 200 ||
        (image && !(res.headers['content-type'] ?? '').startsWith('image/'))) {
      throw invalidChapter;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in res.stream) {
      if (bytes.length + part.length > limit) throw invalidChapter;
      bytes.add(part);
    }
    return bytes.takeBytes();
  }

  return run().timeout(const Duration(seconds: 22));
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
    if (!RegExp(r'^\d+$').hasMatch(branch)) throw invalidChapter;
    final items = <int, EpisodeRef>{};
    for (int page = 1; page <= 50; page++) {
      final uri = Uri.https('api.remanga.org', '/api/titles/chapters/', {
        'branch_id': branch,
        'page': '$page',
        'count': '100',
      });
      final rows = parseList(await get(uri), branch, page);
      final previous = items.length;
      for (final row in rows) {
        items[row.id] = row;
      }
      if (rows.length < 100) return items.values.toList().reversed.toList();
      if (previous == items.length) throw invalidChapter;
    }
    throw invalidChapter;
  }

  List<EpisodeRef> parseList(String data, String branch, int page) {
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
    if (rows is! List || (page == 1 && rows.isEmpty)) throw invalidChapter;
    final out = <int, EpisodeRef>{};
    for (final row in rows) {
      final volume = row[rem ? 'tome' : 'volume'].toString();
      final number = row[rem ? 'chapter' : 'number'].toString();
      if (!_number.hasMatch(volume) || !_number.hasMatch(number)) {
        throw invalidChapter;
      }
      final variants = rem ? [row] : row['branches'];
      if (variants is! List || variants.isEmpty) throw invalidChapter;
      for (final v in variants) {
        final id = v['id'];
        final key = rem ? branch : (v['branch_id'] ?? 0).toString();
        if (id is! int || id <= 0 || !RegExp(r'^\d+$').hasMatch(key)) {
          throw invalidChapter;
        }
        final teams = v[rem ? 'publishers' : 'teams'];
        final team = teams is List
            ? teams
                  .whereType<Map>()
                  .map((t) => t['name'])
                  .whereType<String>()
                  .join(', ')
            : '';
        out[id] = EpisodeRef(
          id,
          volume,
          number,
          key,
          team,
          (row['name'] ?? '').toString().trim(),
          rem ? v['is_paid'] != false : v['expired_type'] != 0,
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
      if (row == null || row['title_id'] is! int) throw invalidChapter;
      for (final group in row['pages']) {
        if (group is! List || group.isEmpty) throw invalidChapter;
        for (final part in group) {
          final url = Uri.parse(part['link']);
          if (!RegExp(r'^img\d+\.reimg2\.org$').hasMatch(url.host) ||
              !url.path.startsWith('/images/${row['title_id']}/')) {
            throw invalidChapter;
          }
          out.add(PageSpec.checked(url, part));
        }
      }
    } else {
      final r = jsonDecode(data)['data'];
      if (r is! Map ||
          r['id'] != entry.id ||
          r['manga_id'].toString() != source.slug.split('--').first ||
          r['expired_type'] != 0 ||
          (r['branch_id'] ?? 0).toString() != entry.branch ||
          r['volume'].toString() != entry.volume ||
          r['number'].toString() != entry.number ||
          r['pages'] is! List) {
        throw invalidChapter;
      }
      for (final part in r['pages']) {
        final path = part['url'].toString().replaceFirst(RegExp(r'^/+'), '/');
        if (part['chapter_id'] != entry.id ||
            part['external'] != 0 ||
            part['chunks'] != 0 ||
            !path.startsWith('/manga/') ||
            !path.contains('/chapters/${entry.id}/') ||
            path.contains('..')) {
          throw invalidChapter;
        }
        out.add(PageSpec.checked(Uri.https('img3.cdnlibs.org', path), part));
      }
    }
    if (out.isEmpty || out.length > 600) throw invalidChapter;
    return out;
  }
}
