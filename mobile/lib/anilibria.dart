import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'online.dart';
import 'title_source.dart';

import 'anime_models.dart';
export 'anime_models.dart';

String get _host => AnimeSource.libria.host;
const _invalid = FormatException('Не удалось распознать ответ AniLibria');
final _alias = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,299}$');

class AniLibria {
  const AniLibria();

  Future<Object?> request(String path, [Map<String, String>? query]) async {
    final client = http.Client();
    try {
      final bytes = await readPublic(
        client,
        Uri.https(_host, '/api/v1/$path', query),
        'https://$_host',
        limit: 6 * 1024 * 1024,
      );
      return jsonDecode(utf8.decode(bytes));
    } finally {
      client.close();
    }
  }

  Future<List<AnimeSummary>> search(String query) async {
    final term = query.trim();
    if (term.length > 150) {
      throw const FormatException('Сократите запрос до 150 символов');
    }
    final rows = term.isEmpty
        ? await request('anime/releases/latest', {'limit': '12'})
        : await request('app/search/releases', {'query': term});
    if (rows is! List) throw _invalid;
    final items = <int, AnimeSummary>{};
    for (final row in rows.take(50)) {
      if (row is! Map) continue;
      try {
        final info = AnimeSummary.fromMap(row);
        items[info.id] = info;
      } on FormatException {
        continue;
      }
    }
    if (rows.isNotEmpty && items.isEmpty) throw _invalid;
    return items.values.toList();
  }

  Future<AnimeRelease> release(String idOrAlias) async {
    if (!_alias.hasMatch(idOrAlias)) throw _invalid;
    final row = await request('anime/releases/$idOrAlias');
    if (row is! Map) throw _invalid;
    return AnimeRelease.fromMap(row, expected: idOrAlias);
  }

  Future<AnimeRelease> resolve(AnimeLink link) async {
    if (link.source != AnimeSource.libria) throw _invalid;
    if (!link.episode) return release(link.value);
    final ep = await request('anime/releases/episodes/${link.value}');
    if (ep is! Map || ep['id'] != link.value || ep['release_id'] is! int) {
      throw _invalid;
    }
    final data = await release(ep['release_id'].toString());
    if (!data.episodes.any((e) => e.id == link.value)) throw _invalid;
    return data;
  }

  Future<Uint8List?> cover(AnimeSummary info) async {
    if (info.poster == null || info.poster!.host != _host) return null;
    final client = http.Client();
    try {
      final data = await readPublic(
        client,
        info.poster!,
        'https://$_host',
        limit: 4 * 1024 * 1024,
        image: true,
      ).timeout(const Duration(seconds: 10));
      return await thumbnail(data);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
