import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:image_size_getter/image_size_getter.dart' as img;

import 'media_sources.dart';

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
  final MangaSite provider;
  final String slug;
  final String? chapter;
  final Uri original;
  TitleSource._(this.provider, this.slug, this.chapter, this.original);
  bool get remanga => provider == MangaSite.remanga;
  String get site => provider.label;
  String get key => provider.key(slug);
  Uri get page => provider.titlePage(slug);
  Uri get contents => switch (provider) {
    MangaSite.remanga => Uri.https(provider.host, '/manga/$slug/chapters'),
    MangaSite.mangalib => page.replace(
      queryParameters: {'section': 'chapters'},
    ),
  };

  static TitleSource? match(Uri uri) {
    try {
      return _match(uri);
    } on FormatException {
      // Uri can defer UTF-8 validation until path segments are decoded.
      return null;
    }
  }

  static TitleSource? _match(Uri uri) {
    if (uri.scheme != 'https' || uri.port != 443 || uri.userInfo.isNotEmpty) {
      return null;
    }
    final path = uri.pathSegments.toList();
    if (path.isNotEmpty && path.last.isEmpty) path.removeLast();
    if (uri.host == MangaSite.remanga.host &&
        path.length >= 2 &&
        path.length <= 3 &&
        path.first == 'manga' &&
        RegExp(r'^(?:<\d{2}\.\d{2}\.\d{4}>)?[a-zA-Z0-9_-]{1,200}$')
            .hasMatch(path[1])) {
      final tail = path.length == 3 ? path[2] : 'main';
      final chapter = RegExp(r'^\d{1,15}$').hasMatch(tail);
      if (!chapter && !['main', 'chapters'].contains(tail)) return null;
      return TitleSource._(
        MangaSite.remanga,
        path[1],
        chapter ? 'Глава · ID $tail' : null,
        uri,
      );
    }
    if (uri.host != MangaSite.mangalib.host ||
        path.length < 2 ||
        path.first != 'ru') {
      return null;
    }
    if (path[1] == 'manga') path.removeAt(1);
    if (path.length < 2 ||
        !RegExp(r'^\d{1,12}--[a-zA-Z0-9_-]{1,200}$').hasMatch(path[1])) {
      return null;
    }
    if (path.length == 2) {
      return TitleSource._(MangaSite.mangalib, path[1], null, uri);
    }
    if (path.length != 5 || path[2] != 'read') return null;
    final volume = RegExp(r'^v(\d{1,8}(?:\.\d{1,6})?)$').firstMatch(path[3]);
    final chapter = RegExp(r'^c(\d{1,8}(?:\.\d{1,6})?)$').firstMatch(path[4]);
    if (volume == null || chapter == null) return null;
    final branch = uri.queryParametersAll['bid'];
    if (branch != null &&
        (branch.length != 1 ||
            !RegExp(r'^\d{1,16}$').hasMatch(branch.single))) {
      return null;
    }
    return TitleSource._(
      MangaSite.mangalib,
      path[1],
      'Том ${volume[1]} · Глава ${chapter[1]}',
      uri,
    );
  }

  Future<TitleInfo> fetch() async => parse(utf8.decode(await _download(page)));
  bool allowsCover(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return false;
    }
    try {
      if (uri.pathSegments.any(
        (s) =>
            s.isEmpty ||
            s == '..' ||
            s == '.' ||
            s.contains('/') ||
            s.contains('\\'),
      )) {
        return false;
      }
    } on FormatException {
      return false;
    }
    return switch (provider) {
      MangaSite.remanga =>
        uri.host == provider.host && uri.path.startsWith('/media/titles/'),
      MangaSite.mangalib =>
        uri.host == 'cover.cdnlibs.org' &&
            uri.path.startsWith('/uploads/cover/'),
    };
  }

  Future<Uint8List?> cover(Uri? uri) async {
    if (uri == null || !allowsCover(uri)) return null;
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
          final json = jsonDecode(text);
          for (final root in (json is List ? json : [json]).whereType<Map>()) {
            final graph = root['@graph'];
            for (final obj in [
              root,
              if (graph is List) ...graph.whereType<Map>(),
            ]) {
              if (obj['url'] is! String) continue;
              final target = Uri.tryParse(obj['url']);
              if (target == null ||
                  !['https', 'http'].contains(target.scheme) ||
                  match(target.replace(scheme: 'https'))?.key != key) {
                continue;
              }
              // A WebPage node often shares the comic URL without its genres.
              if (ld.isEmpty ||
                  obj['@type'] == 'ComicSeries' ||
                  (ld['@type'] != 'ComicSeries' && obj['genre'] != null)) {
                ld = obj;
              }
            }
          }
        } else if (provider == MangaSite.remanga) {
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
    final name = switch (provider) {
      MangaSite.remanga =>
        details['main_name'] ?? ld['name'] ?? meta('og:image:alt'),
      MangaSite.mangalib => ld['name'],
    };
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
    final genres = <String>{};
    for (final field in [ld['genre'], details['genres']]) {
      for (final raw in field is List ? field : [field]) {
        final value = raw is Map ? raw['name'] : raw;
        if (value is String && value.trim().isNotEmpty) {
          genres.add(value.trim());
        }
      }
      if (genres.isNotEmpty) break;
    }
    final branches = <String>[];
    final translations = <String, String>{};
    if (details['branches'] case List rows) {
      for (final row in rows.whereType<Map>()) {
        // A missing publisher or counter need not hide an accessible branch.
        final teams = row['publishers'];
        final names = <String>{
          if (teams is List)
            for (final team in teams)
              if (team case {'name': String name} when name.trim().isNotEmpty)
                name.trim(),
        };
        final count = row['count_chapters'];
        final id = row['id']?.toString();
        final hasId = id != null && RegExp(r'^[1-9]\d{0,15}$').hasMatch(id);
        if (!hasId && count is! int) continue;
        if (hasId && translations.containsKey(id)) continue;
        final label = names.isNotEmpty
            ? names.join(', ')
            : hasId
            ? 'Перевод $id'
            : 'Перевод';
        branches.add(
          count is int && count >= 0 ? '$label · Главы: $count' : label,
        );
        if (hasId) translations[id] = label;
      }
    }
    String? start;
    if (details['first_chapter'] case Map first) {
      if (first['id'] case int id) {
        start = Uri.https(provider.host, '/manga/$slug/$id').toString();
      }
    }
    final image = ld['image'] ?? meta('og:image');
    return TitleInfo(
      name.trim(),
      description,
      genres.toList(),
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
