import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:image_size_getter/image_size_getter.dart' as img;

// Public page data is embedded as JSON. Never evaluate script contents.
Iterable<Map> publicRows(String text) sync* {
  if (!text.startsWith('window["__RQ_')) return;
  final start = text.indexOf('.push({');
  final end = text.lastIndexOf('})');
  if (start < 0 || end <= start) return;
  try {
    final obj = jsonDecode(text.substring(start + 6, end + 1));
    if (obj is! Map || obj['queries'] is! List) return;
    for (final q in obj['queries']) {
      if (q case {'state': {'data': {'json': Map row}}}) yield row;
    }
  } on FormatException {
    return;
  }
}

class TitleSource {
  final bool remanga;
  final String slug;
  final String? chapter;
  final Uri original;
  TitleSource._(this.remanga, this.slug, this.chapter, this.original);
  String get site => remanga ? 'ReManga' : 'MangaLib';
  String get key =>
      remanga ? 'remanga:$slug' : 'mangalib:${slug.split('--').first}';
  Uri get page => remanga
      ? Uri.https('remanga.org', '/manga/$slug/main')
      : Uri.https('mangalib.me', '/ru/manga/$slug');
  Uri get contents => remanga
      ? Uri.https('remanga.org', '/manga/$slug/chapters')
      : page.replace(queryParameters: {'section': 'chapters'});

  static TitleSource? match(Uri uri) {
    if (uri.scheme != 'https' || uri.port != 443 || uri.userInfo.isNotEmpty) {
      return null;
    }
    final path = uri.pathSegments.toList();
    if (path.isNotEmpty && path.last.isEmpty) path.removeLast();
    if (uri.host == 'remanga.org' &&
        path.length >= 2 &&
        path.length <= 3 &&
        path.first == 'manga' &&
        RegExp(r'^(?:<\d{2}\.\d{2}\.\d{4}>)?[a-zA-Z0-9_-]{1,200}$')
            .hasMatch(path[1])) {
      final tail = path.length == 3 ? path[2] : 'main';
      final chapter = RegExp(r'^\d{1,15}$').hasMatch(tail);
      if (!chapter && !['main', 'chapters'].contains(tail)) return null;
      return TitleSource._(
        true,
        path[1],
        chapter ? 'Глава · ID $tail' : null,
        uri,
      );
    }
    if (uri.host != 'mangalib.me' || path.length < 2 || path.first != 'ru') {
      return null;
    }
    if (path[1] == 'manga') path.removeAt(1);
    if (path.length < 2 ||
        !RegExp(r'^\d{1,12}--[a-zA-Z0-9_-]{1,200}$').hasMatch(path[1])) {
      return null;
    }
    if (path.length == 2) return TitleSource._(false, path[1], null, uri);
    final reader = RegExp(r'^read/v(\d{1,6})/c(\d{1,6}(?:\.\d{1,5})?)$')
        .firstMatch(path.skip(2).join('/'));
    if (reader == null) return null;
    return TitleSource._(
      false,
      path[1],
      'Том ${reader[1]} · Глава ${reader[2]}',
      uri,
    );
  }

  Future<TitleInfo> fetch() async => parse(utf8.decode(await _download(page)));
  Future<Uint8List?> cover(Uri? uri) async {
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    final allowed = remanga
        ? uri.host == 'remanga.org' && uri.path.startsWith('/media/titles/')
        : uri.host == 'cover.cdnlibs.org' &&
              uri.path.startsWith('/uploads/cover/');
    if (!allowed) return null;
    try {
      return await thumbnail(await _download(uri));
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _download(Uri address) async {
    final client = http.Client();
    Future<Uint8List> read() async {
      final request = http.Request('GET', address)..followRedirects = false;
      if (address != page) request.headers['Referer'] = '${page.origin}/';
      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw const FormatException('Нет доступа к карточке');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in response.stream) {
        if (bytes.length + part.length > 3 * 1024 * 1024) {
          throw const FormatException('Слишком большой ответ');
        }
        bytes.add(part);
      }
      return bytes.takeBytes();
    }

    try {
      return await read().timeout(const Duration(seconds: 12));
    } finally {
      client.close();
    }
  }

  TitleInfo parse(String source) {
    final doc = html.parse(source);
    String meta(String property) =>
        doc
            .querySelector('meta[property="$property"]')
            ?.attributes['content']
            ?.trim() ??
        '';
    Map ld = const {}, details = const {};
    for (final script in doc.querySelectorAll('script')) {
      final text = script.text.trim();
      try {
        if (script.attributes['type'] == 'application/ld+json') {
          final obj = jsonDecode(text);
          if (obj is! Map || obj['url'] is! String) continue;
          final target = Uri.tryParse(obj['url']);
          if (target != null &&
              ['https', 'http'].contains(target.scheme) &&
              match(target.replace(scheme: 'https'))?.key == key) {
            ld = obj;
          }
        } else if (remanga) {
          for (final row in publicRows(text)) {
            if (row['dir'] == slug && row['main_name'] is String) {
              details = row;
            }
          }
        }
      } on FormatException {
        continue;
      }
    }
    if (ld.isEmpty && details.isEmpty) {
      throw const FormatException('Не удалось подтвердить серию');
    }
    final name = remanga
        ? (details['main_name'] ?? meta('og:image:alt'))
        : ld['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Нет названия');
    }
    final desc =
        details['description'] ?? ld['description'] ?? meta('og:description');
    final description =
        html
            .parseFragment(desc is String ? desc : '')
            .text
            ?.replaceAll(RegExp(r'\s+'), ' ')
            .trim() ??
        '';
    final genres = ld['genre'];
    final branches = <String>[];
    final translations = <String, String>{};
    if (details['branches'] case List rows) {
      for (final row in rows) {
        if (row case {'publishers': List teams, 'count_chapters': int count}) {
          final names = [
            for (final team in teams)
              if (team case {'name': String name}) name,
          ];
          branches.add(
            '${names.isEmpty ? "Перевод" : names.join(", ")} · Главы: $count',
          );
          if (row['id'] case int id) {
            translations[id.toString()] = names.isEmpty
                ? 'Перевод $id'
                : names.join(', ');
          }
        }
      }
    }
    String? start;
    if (details['first_chapter'] case Map first) {
      if (first['id'] case int id) {
        start = Uri.https('remanga.org', '/manga/$slug/$id').toString();
      }
    }
    final image = ld['image'] ?? meta('og:image');
    return TitleInfo(
      name.trim(),
      description,
      genres is List ? genres.whereType<String>().toList() : [],
      branches,
      start,
      image is String ? Uri.tryParse(image) : null,
      translations: translations,
    );
  }
}

class TitleInfo {
  final String name, description;
  final List<String> genres, branches;
  final String? first;
  final Uri? image;
  final Map<String, String> translations;
  const TitleInfo(
    this.name,
    this.description,
    this.genres,
    this.branches,
    this.first,
    this.image, {
    this.translations = const {},
  });
  Map<String, Object?> toMap() => {
    'name': name,
    'description': description,
    'genres': genres,
    'branches': branches,
    'first': first,
    'image': image?.toString(),
    'translations': translations,
  };
  factory TitleInfo.fromMap(Map row) => TitleInfo(
    row['name'],
    row['description'],
    List<String>.from(row['genres']),
    List<String>.from(row['branches']),
    row['first'],
    row['image'] == null ? null : Uri.parse(row['image']),
    translations: Map<String, String>.from(row['translations'] ?? const {}),
  );
}

Future<Uint8List?> thumbnail(Uint8List bytes) async {
  try {
    final size = img.ImageSizeGetter.getSizeResult(img.MemoryInput(bytes)).size;
    if (size.width <= 0 ||
        size.height <= 0 ||
        size.width * size.height > 24000000) {
      return null;
    }
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: size.width >= size.height ? 400 : null,
      targetHeight: size.height > size.width ? 540 : null,
      allowUpscaling: false,
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        return (await image.toByteData(format: ui.ImageByteFormat.png))?.buffer
            .asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } catch (_) {
    return null;
  }
}
