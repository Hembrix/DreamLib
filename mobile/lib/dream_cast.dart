import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'anime_models.dart';
import 'online.dart';
import 'title_source.dart';

const _origin = 'https://$dreamCastHost';
const _invalid = FormatException('Не удалось распознать ответ Dream Cast');
const dreamDays = [
  'Понедельник',
  'Вторник',
  'Среда',
  'Четверг',
  'Пятница',
  'Суббота',
  'Воскресенье',
];

class DreamPage {
  final List<AnimeSummary> items;
  final int page, total;
  static const size = 16;
  const DreamPage(this.items, this.page, this.total);
  bool get hasMore => items.isNotEmpty && page * size < total;
}

String _text(Object? value, [int limit = 260]) {
  if (value is! String) return '';
  final s = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length > limit ? s.substring(0, limit) : s;
}

String _year(Object? value) {
  final year = '$value';
  return RegExp(r'^\d{4}$').hasMatch(year) ? year : '';
}

int? _count(Object? value) {
  final n = int.tryParse('$value');
  return n != null && n >= 0 && n <= 3000 ? n : null;
}

AnimeLink? _releaseLink(String? raw) {
  if (raw == null || raw.length > 450 || raw.contains(r'\')) return null;
  final url = Uri.tryParse(raw.startsWith('/home/') ? '$_origin$raw' : raw);
  if (url == null) return null;
  // The site's Open Graph tags still use http. All actual requests use TLS.
  final link = AnimeLink.match(
    url.scheme == 'http' && !url.hasPort ? url.replace(scheme: 'https') : url,
  );
  if (link == null || link.source != AnimeSource.dreamCast || link.catalog) {
    return null;
  }
  return link;
}

AnimeSummary? _card(Map row) {
  final link = _releaseLink(row['url'] is String ? row['url'] : null);
  if (link == null) return null;
  final id = dreamReleaseId(link.value)!;
  final russian = _text(row['russian']);
  final original = _text(row['original']);
  if (row['id'] != null && row['id'] != id ||
      russian.isEmpty && original.isEmpty) {
    return null;
  }
  final planned = _count(row['currentSeries']);
  final published = _count(row['series']);
  return AnimeSummary(
    source: AnimeSource.dreamCast,
    id: id,
    alias: link.value,
    title: russian.isNotEmpty ? russian : original,
    english: original,
    poster: dreamPoster(id, row['image'] is String ? row['image'] : null),
    year: _year(row['dateissue']),
    format: _text(row['type'], 24),
    published: published,
    planned: planned != null && planned > 0 && planned >= (published ?? 0)
        ? planned
        : null,
  );
}

// Only the site's dedicated external-player export is read. No JS is executed.
final _export = RegExp(
  r'''function\s+vlc\s*\(\s*\)\s*\{\s*(?:let|const|var)\s+list\s*=\s*atob\(\s*["']([A-Za-z0-9+/=]+)["']\s*\)\.split\(\s*["']\|\|\|\|["']\s*\)''',
);
final _masterPath = RegExp(r'^/hls/[\w.-]+/[\w.,-]+/master\.m3u8$');

List<Uri> _streams(Document doc, int published) {
  if (published == 0) return const [];
  for (final tag in doc.querySelectorAll('script:not([src])')) {
    final script = tag.text;
    final match = _export.firstMatch(script);
    if (match == null) continue;
    final end = script.indexOf('}', match.end);
    if (end < 0 || end - match.end > 2048) continue;
    final body = script.substring(match.end, end);
    if (!body.contains('ksplayer://open') || !body.contains('list[vars.vlc]')) {
      continue;
    }
    try {
      final rows = utf8.decode(base64Decode(match.group(1)!)).split('||||');
      // Some seasons list the planned count before all episodes are out.
      // A shorter export keeps its original indices. Never compact an internal
      // gap or accept more items than the release page identifies.
      while (rows.isNotEmpty && rows.last.isEmpty) {
        rows.removeLast();
      }
      if (rows.length > published) return const [];
      final masters = <Uri>{};
      for (final row in rows) {
        if (row.length > 4096 ||
            row.contains(r'\') ||
            row.contains(RegExp(r'\s'))) {
          return const [];
        }
        final uri = Uri.tryParse(row);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host != 'play.dreamerscast.com' ||
            uri.port != 443 ||
            uri.userInfo.isNotEmpty ||
            uri.hasFragment ||
            !_masterPath.hasMatch(uri.path) ||
            !masters.add(uri)) {
          return const [];
        }
      }
      return masters.toList(growable: false);
    } on FormatException {
      return const [];
    }
  }
  return const [];
}

String? _meta(Document document, String property) => document
    .querySelector('meta[property="og:$property"]')
    ?.attributes['content'];

final _episodes = RegExp(r'^(\d+)(?:\s+из\s+(\d+|\?))?$', caseSensitive: false);

class DreamCast {
  const DreamCast();

  Future<String> request(String path, {Map<String, String>? form}) async {
    final client = http.Client();
    try {
      final data = await readPublic(
        client,
        Uri.https(dreamCastHost, path),
        _origin,
        limit: 3 * 1024 * 1024,
        form: form,
        headers: {
          'Accept': form == null ? 'text/html' : 'application/json',
          'Accept-Language': 'ru,en;q=0.5',
          'User-Agent':
              'DreamLib/0.7.0 (Android; +https://github.com/Hembrix/DreamLib)',
          if (form != null) ...{
            'X-Requested-With': 'XMLHttpRequest',
            'Origin': _origin,
          },
        },
      );
      return utf8.decode(data);
    } finally {
      client.close();
    }
  }

  /// Uses the same public, paginated form as the site's catalog.
  Future<DreamPage> search(String query, {int page = 1}) async {
    final term = query.trim();
    if (term.length > 150) {
      throw const FormatException('Сократите запрос до 150 символов');
    }
    if (page < 1 || page > 10000) throw _invalid;
    final raw = await request(
      '/',
      form: {
        'search': term,
        'pageNumber': '$page',
        'pageSize': '${DreamPage.size}',
      },
    );
    final data = jsonDecode(raw);
    if (data is! Map) throw _invalid;
    final rows = data['releases'], count = data['count'];
    if (rows is! List ||
        rows.length > DreamPage.size ||
        count is! int ||
        count < 0 ||
        count < rows.length) {
      throw _invalid;
    }
    final items = <int, AnimeSummary>{};
    for (final row in rows.whereType<Map>()) {
      final info = _card(row);
      if (info != null) items[info.id] = info;
    }
    if (items.isEmpty &&
        (rows.isNotEmpty || (page - 1) * DreamPage.size < count)) {
      throw _invalid;
    }
    return DreamPage(items.values.toList(), page, count);
  }

  Future<Map<int, List<AnimeSummary>>> schedule() async {
    final doc = html.parse(await request('/home/schedule'));
    if (_meta(doc, 'site_name') != 'Dream Cast') throw _invalid;
    final days = <int, Map<int, AnimeSummary>>{};
    final image = RegExp(r'''url\(\s*["']?([^"')\s]+)''');
    int day = 0;
    for (final element in doc.querySelectorAll('.timetable h4, .poster')) {
      if (element.localName == 'h4') {
        day = dreamDays.indexOf(_text(element.text)) + 1;
        if (day > 0) days.putIfAbsent(day, () => {});
        continue;
      }
      if (day == 0) continue;
      final fields = <String, String>{
        for (final node in element.querySelectorAll('.poster_info'))
          _text(node.querySelector('.s-item')?.text): _text(
            node.querySelector('span')?.text,
          ),
      };
      final numbers = _episodes.firstMatch(fields['Эпизодов:'] ?? '');
      final style =
          element.querySelector('.poster-img')?.attributes['style'] ?? '';
      final item = _card({
        'url': element.querySelector('a[href]')?.attributes['href'],
        'image': image.firstMatch(style)?.group(1),
        'russian': element.querySelector('.s-title-russian')?.text,
        'original': element.querySelector('.s-title-original')?.text,
        'type': element.querySelector('.s-type-color')?.text,
        'dateissue': fields['Год:'],
        'series': numbers?.group(1),
        'currentSeries': numbers?.group(2),
      });
      if (item != null) days[day]![item.id] = item;
    }
    if (days.isEmpty) throw _invalid;
    return days.map((key, values) => MapEntry(key, values.values.toList()));
  }

  Future<AnimeRelease> release(String slug) async {
    final id = dreamReleaseId(slug);
    if (id == null) throw _invalid;
    final doc = html.parse(await request('/home/release/$slug'));
    final link = _releaseLink(_meta(doc, 'url'));
    if (_meta(doc, 'site_name') != 'Dream Cast' ||
        link == null ||
        dreamReleaseId(link.value) != id) {
      throw _invalid;
    }
    final heading = _text(
      doc.querySelector('.postInfo .postItem h3')?.text,
      600,
    );
    if (heading.isEmpty) throw _invalid;
    final separator = heading.indexOf(' / ');
    final fields = <String, Element>{};
    for (final item in doc.querySelectorAll('.postInfo .postItem')) {
      final name = _text(item.querySelector('span')?.text);
      if (name.isNotEmpty) fields[name] = item;
    }
    List<String> links(String field) =>
        fields[field]
            ?.querySelectorAll('a')
            .map((a) => _text(a.text, 60))
            .where((e) => e.isNotEmpty)
            .take(16)
            .toList() ??
        [];
    final raw = fields['Эпизодов:']?.querySelectorAll('span').lastOrNull?.text;
    final numbers = _episodes.firstMatch(_text(raw));
    final listed = _count(numbers?.group(1));
    if (listed == null) throw _invalid;
    final masters = _streams(doc, listed);
    final published = masters.isEmpty ? listed : masters.length;
    final total =
        _count(numbers?.group(2)) ?? (published < listed ? listed : null);
    final planned = total != null && total >= published && total > 0
        ? total
        : null;
    final info = AnimeSummary(
      source: AnimeSource.dreamCast,
      id: id,
      alias: link.value,
      title: _text(separator > 0 ? heading.substring(0, separator) : heading),
      english: separator > 0 ? _text(heading.substring(separator + 3)) : '',
      format: _text(links('Тип:').firstOrNull, 24),
      age: _text(doc.querySelector('.rating-age')?.text, 12),
      year: _year(links('Год:').firstOrNull),
      poster: dreamPoster(id, _meta(doc, 'image')),
      published: published,
      planned: planned,
    );
    final desc = doc.querySelector('.postDesc');
    final paragraphs = desc?.querySelectorAll('p') ?? [];
    final description = paragraphs.isEmpty
        ? _text(desc?.text, 12000)
        : paragraphs
              .map((p) => _text(p.text, 12000))
              .where((s) => s.isNotEmpty)
              .join('\n\n');
    return AnimeRelease(
      info: info,
      total: planned,
      ongoing: planned == null || published < planned,
      blocked: false,
      description: description.length <= 12000
          ? description
          : description.substring(0, 12000),
      genres: links('Жанр:'),
      studio: _text(links('Студия:').join(', ')),
      dubbers: _text(links('Озвучивание:').join(', '), 600),
      episodes: List.generate(
        published,
        (i) => AnimeEpisode.dream(
          info,
          i + 1,
          masters.isEmpty ? null : masters[i],
        ),
        growable: false,
      ),
    );
  }

  Future<Uint8List?> cover(AnimeSummary info) async {
    final poster = info.poster;
    if (poster == null || dreamPoster(info.id, poster.toString()) != poster) {
      return null;
    }
    final client = http.Client();
    try {
      final data = await readPublic(
        client,
        poster,
        _origin,
        image: true,
        limit: 4 * 1024 * 1024,
      ).timeout(const Duration(seconds: 10));
      return await thumbnail(data);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
