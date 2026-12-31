import 'dart:convert';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'media_sources.dart';
import 'title_source.dart';

part 'chapter_providers.dart';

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
  Uri link(TitleSource source) => source.reader.link(source, this);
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

class SourceHttpException extends FormatException {
  final int status;
  SourceHttpException(this.status) : super('Сайт ответил HTTP $status');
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
    if (res.statusCode != 200) throw SourceHttpException(res.statusCode);
    if (image &&
        !(res.headers['content-type'] ?? '').toLowerCase().startsWith(
          'image/',
        )) {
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

  Future<List<EpisodeRef>> chapters(String branch) =>
      source.reader.chapters(this, branch);

  List<EpisodeRef> parseList(String data, String branch, int page) =>
      source.reader.parseList(data, branch, page);

  Future<List<PageSpec>> pages(EpisodeRef entry) async {
    if (entry.locked) throw invalidChapter;
    final url = source.reader.pagesUrl(source, entry);
    return parsePages(await get(url), entry);
  }

  List<PageSpec> parsePages(String data, EpisodeRef entry) {
    if (entry.locked) throw invalidChapter;
    final pages = source.reader.parsePages(source, data, entry);
    if (pages.isEmpty) throw invalidChapter;
    return pages;
  }
}
