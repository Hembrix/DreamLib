import 'media_sources.dart';
export 'media_sources.dart' show AnimeSource, dreamCastHost;

String get _host => AnimeSource.libria.host;

const animeWeekdays = [
  'Понедельник',
  'Вторник',
  'Среда',
  'Четверг',
  'Пятница',
  'Суббота',
  'Воскресенье',
];

final _dreamSlug = RegExp(r'^([1-9]\d{0,8})-[a-zA-Z0-9][a-zA-Z0-9_-]{0,299}$');
int? dreamReleaseId(String slug) =>
    int.tryParse(_dreamSlug.firstMatch(slug)?.group(1) ?? '');

Uri? dreamPoster(int id, String? raw) {
  if (raw == null ||
      raw.length > 500 ||
      raw.contains(r'\') ||
      raw.contains('%')) {
    return null;
  }
  final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
  if (uri == null ||
      !(uri.scheme == 'https' || uri.scheme == 'http') ||
      uri.host != 'cache.dreamerscast.com' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      !uri.path.startsWith('/releases/$id/') ||
      !RegExp(
        r'^/releases/\d+/[\w-]+\.(?:jpg|jpeg|webp|png)$',
        caseSensitive: false,
      ).hasMatch(uri.path)) {
    return null;
  }
  return Uri.https('cache.dreamerscast.com', uri.path);
}

const _invalid = FormatException('Не удалось распознать ответ AniLibria');
final _alias = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,299}$');
final _uuid = RegExp(
  r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$',
  caseSensitive: false,
);

enum _LinkKind { catalog, schedule, release, episode }

/// Only a validated ID/alias from the link is ever used in API requests.
class AnimeLink {
  final AnimeSource source;
  final String value;
  final Uri page;
  final _LinkKind _kind;

  AnimeLink._(this.source, this.value, this.page, this._kind);
  AnimeLink._release(AnimeSource source, String value)
    : this._(source, value, source.releasePage(value), _LinkKind.release);

  bool get episode => _kind == _LinkKind.episode;
  bool get catalog => _kind == _LinkKind.catalog || schedule;
  bool get schedule => _kind == _LinkKind.schedule;

  static AnimeLink? match(Uri? uri) {
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443) {
      return null;
    }
    try {
      final source = AnimeSource.fromHost(uri.host);
      if (source == null) return null;
      final path = uri.pathSegments.toList();
      if (path.isNotEmpty && path.last.isEmpty) path.removeLast();
      final schedule = source.schedulePage;
      if (schedule != null &&
          (uri.path == schedule.path || uri.path == '${schedule.path}/')) {
        return AnimeLink._(source, 'schedule', schedule, _LinkKind.schedule);
      }
      return switch (source) {
        AnimeSource.libria => _libria(path),
        AnimeSource.dreamCast => switch (path) {
          [] => AnimeLink._(
            source,
            '',
            Uri.https(source.host, '/'),
            _LinkKind.catalog,
          ),
          ['home', 'release', final alias] when dreamReleaseId(alias) != null =>
            AnimeLink._release(source, alias),
          _ => null,
        },
      };
    } on FormatException {
      // Path segments can contain incomplete or invalid UTF-8.
      return null;
    }
  }

  static AnimeLink? _libria(List<String> path) {
    const source = AnimeSource.libria;
    if (path case ['anime', 'releases', final alias]
        when _alias.hasMatch(alias)) {
      return AnimeLink._release(source, alias);
    }
    if (path case ['anime', 'video', 'episode', final id]
        when _uuid.hasMatch(id)) {
      final value = id.toLowerCase();
      return AnimeLink._(source, value, _episodePage(value), _LinkKind.episode);
    }
    if (path case ['release', final name] when name.endsWith('.html')) {
      final alias = name.substring(0, name.length - 5);
      if (_alias.hasMatch(alias)) return AnimeLink._release(source, alias);
    }
    return null;
  }
}

Uri _episodePage(String id) => Uri.https(_host, '/anime/video/episode/$id');

extension on AnimeSource {
  bool validRelease(int id, String alias) => switch (this) {
    AnimeSource.libria => _alias.hasMatch(alias),
    AnimeSource.dreamCast => dreamReleaseId(alias) == id,
  };

  Uri? posterFor(int id, Object? path) {
    if (path is! String || path.contains(r'\') || path.contains('%')) {
      return null;
    }
    switch (this) {
      case AnimeSource.libria:
        final prefix = '/storage/releases/posters/$id/';
        if (!path.startsWith(prefix)) return null;
        final uri = Uri.https(host, path);
        return uri.path.startsWith(prefix) ? uri : null;
      case AnimeSource.dreamCast:
        return path.startsWith('/releases/')
            ? dreamPoster(id, 'https://cache.dreamerscast.com$path')
            : null;
    }
  }
}

String _text(Object? value, [int limit = 260]) {
  if (value is! String) return '';
  final result = value.trim();
  return result.length > limit ? result.substring(0, limit) : result;
}

class AnimeSummary {
  final int id;
  final AnimeSource source;
  // Keep the original AniLibria keys so existing histories survive upgrades.
  String get key => source.key(id);
  final int? published, planned;
  final String title, alias, year, format, age, english;
  final Uri? poster;
  const AnimeSummary({
    required this.id,
    this.source = AnimeSource.libria,
    this.published,
    this.planned,
    required this.title,
    required this.alias,
    this.year = '',
    this.format = '',
    this.age = '',
    this.english = '',
    this.poster,
  });
  Uri get page => source.releasePage(alias);
  String get subtitle =>
      [format, year, age].where((x) => x.isNotEmpty).join(' · ');

  factory AnimeSummary.fromMap(Map row, {bool cached = false}) {
    final provider = cached
        ? AnimeSource.fromCache(row['source'])
        : AnimeSource.libria;
    final id = row['id'];
    final alias = row['alias'];
    final name = row['name'];
    if (id is! int ||
        id <= 0 ||
        alias is! String ||
        !provider.validRelease(id, alias) ||
        name is! Map) {
      throw _invalid;
    }
    final title = _text(name['main']);
    final english = _text(name['english']);
    if (title.isEmpty && english.isEmpty) throw _invalid;
    final poster = row['poster'];
    final latest = row['latest_episode'];
    final last = latest is Map ? latest['ordinal'] : null;
    final planned = row['episodes_total'];
    final raw = poster is Map ? (poster['preview'] ?? poster['src']) : null;
    return AnimeSummary(
      id: id,
      source: provider,
      published: last is int && last > 0 && last <= 3000 ? last : null,
      planned: planned is int && planned > 0 && planned <= 3000
          ? planned
          : null,
      title: title.isEmpty ? english : title,
      alias: alias,
      year: row['year'] is int ? row['year'].toString() : '',
      format: row['type'] is Map ? _text(row['type']['value'], 24) : '',
      age: row['age_rating'] is Map
          ? _text(row['age_rating']['label'], 12)
          : '',
      english: english,
      poster: provider.posterFor(id, raw),
    );
  }

  Map<String, Object> toMap() => {
    'id': id,
    'alias': alias,
    'source': ?source.cacheKey,
    'name': {'main': title, 'english': english},
    if (year.isNotEmpty) 'year': int.parse(year),
    'type': {'value': format},
    'age_rating': {'label': age},
    if (poster != null) 'poster': {'src': poster!.path},
  };
}

class VideoSegment {
  final int start, end;
  const VideoSegment(this.start, this.end);
  static VideoSegment? parse(dynamic row, int duration) {
    if (row is! Map) return null;
    final a = row['start'], b = row['stop'];
    if (a is! int ||
        b is! int ||
        a < 0 ||
        b <= a ||
        b > 86400 ||
        (duration > 0 && b > duration + 3)) {
      return null;
    }
    return VideoSegment(a, b);
  }

  Map<String, int> toMap() => {'start': start, 'stop': end};
}

class AnimeEpisode {
  final String id, name;
  final num ordinal;
  final int duration;
  final Map<int, Uri> streams;
  final VideoSegment? opening, ending;
  final Uri? releasePage;
  const AnimeEpisode({
    required this.id,
    required this.name,
    required this.ordinal,
    required this.duration,
    required this.streams,
    this.releasePage,
    this.opening,
    this.ending,
  });
  String get number => ordinal == ordinal.toInt()
      ? ordinal.toInt().toString()
      : ordinal.toString();
  String get label => 'Серия $number';
  Uri get page => releasePage ?? _episodePage(id);

  /// Dream Cast identifies episodes by their position in the exported list.
  factory AnimeEpisode.dream(AnimeSummary info, int number, [Uri? master]) =>
      AnimeEpisode(
        id: 'ep-$number',
        name: '',
        ordinal: number,
        duration: 0,
        releasePage: info.page,
        streams: Map.unmodifiable({0: ?master}),
      );

  factory AnimeEpisode.fromMap(Map row, int release, {required bool playable}) {
    final id = row['id'], ordinal = row['ordinal'];
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        row['release_id'] != release ||
        ordinal is! num ||
        !ordinal.isFinite ||
        ordinal < 0 ||
        ordinal > 100000) {
      throw _invalid;
    }
    final length = row['duration'];
    final seconds = length is int && length > 0 && length <= 86400 ? length : 0;
    final streams = <int, Uri>{};
    if (playable) {
      for (final quality in [480, 720, 1080]) {
        final raw = row['hls_$quality'];
        if (raw is! String || raw.length > 4096 || raw.contains(r'\')) continue;
        final url = Uri.tryParse(raw);
        if (url == null ||
            url.scheme != 'https' ||
            url.port != 443 ||
            url.userInfo.isNotEmpty ||
            url.hasFragment ||
            !url.path.toLowerCase().endsWith('.m3u8')) {
          continue;
        }
        if (!const [
          'libria.fun',
          'aniliberty.top',
          'anilibria.top',
          'anilibria.tv',
          'anilibria.app',
        ].any(
          (domain) => url.host == domain || url.host.endsWith('.$domain'),
        )) {
          continue;
        }
        streams[quality] = url;
      }
    }
    return AnimeEpisode(
      id: id.toLowerCase(),
      name: _text(row['name']),
      ordinal: ordinal,
      duration: seconds,
      streams: Map.unmodifiable(streams),
      opening: VideoSegment.parse(row['opening'], seconds),
      ending: VideoSegment.parse(row['ending'], seconds),
    );
  }

  // CDN addresses can expire. Only the player receives them, never Sembast.
  Map<String, Object> toMap(int release) => {
    'id': id,
    'release_id': release,
    'name': name,
    'ordinal': ordinal,
    'duration': duration,
    'opening': ?opening?.toMap(),
    'ending': ?ending?.toMap(),
  };
  Map<String, Object> playback(int release) => {
    ...toMap(release),
    'label': label,
    'streams': {
      for (final e in streams.entries) e.key.toString(): e.value.toString(),
    },
  };
}

class AnimeRelease {
  final AnimeSummary info;
  final String description;
  final String studio, dubbers;
  final List<String> genres;
  final List<AnimeEpisode> episodes;
  final bool blocked, ongoing;
  final int? total;
  // The number announced for a season is not a list of playable episodes.
  bool get awaitingEpisodes =>
      total == null ? ongoing : episodes.length < total!;
  const AnimeRelease({
    required this.info,
    required this.description,
    this.studio = '',
    this.dubbers = '',
    required this.genres,
    required this.episodes,
    required this.blocked,
    required this.ongoing,
    this.total,
  });

  factory AnimeRelease.fromMap(
    Map row, {
    String? expected,
    bool cached = false,
  }) {
    final info = AnimeSummary.fromMap(row, cached: cached);
    if (expected != null &&
        expected != info.key &&
        (cached || expected.toLowerCase() != info.alias.toLowerCase())) {
      throw _invalid;
    }
    final geo = row['is_blocked_by_geo'],
        rights = row['is_blocked_by_copyrights'];
    final blocked = geo != false || rights != false;
    final entries = row['episodes'];
    if (entries is! List || entries.length > 3000) throw _invalid;
    final seen = <String>{};
    final episodes = <AnimeEpisode>[];
    final now = DateTime.now();
    for (final raw in entries) {
      if (raw is! Map) throw _invalid;
      switch (info.source) {
        case AnimeSource.dreamCast:
          final n = episodes.length + 1;
          if (raw['release_id'] != info.id ||
              raw['ordinal'] != n ||
              raw['id'] != 'ep-$n') {
            throw _invalid;
          }
          episodes.add(AnimeEpisode.dream(info, n));
        case AnimeSource.libria:
          final published = raw['published_at'];
          if (!cached &&
              published is String &&
              DateTime.tryParse(published)?.isAfter(now) == true) {
            continue;
          }
          final ep = AnimeEpisode.fromMap(
            raw,
            info.id,
            playable: !cached && !blocked,
          );
          if (!seen.add(ep.id)) throw _invalid;
          episodes.add(ep);
      }
    }
    episodes.sort((a, b) => a.ordinal.compareTo(b.ordinal));
    final total = row['episodes_total'];
    final genres = row['genres'];
    return AnimeRelease(
      info: info,
      description: _text(row['description'], 12000),
      studio: _text(row['studio']),
      dubbers: _text(row['dubbers'], 600),
      blocked: blocked,
      ongoing: row['is_ongoing'] == true,
      episodes: List.unmodifiable(episodes),
      total: total is int && total >= episodes.length && total > 0
          ? total
          : null,
      genres: genres is List
          ? genres
                .whereType<Map>()
                .map((e) => _text(e['name'], 60))
                .where((s) => s.isNotEmpty)
                .take(16)
                .toList()
          : const [],
    );
  }
  Map<String, Object> toMap() => {
    ...info.toMap(),
    'description': description,
    if (studio.isNotEmpty) 'studio': studio,
    if (dubbers.isNotEmpty) 'dubbers': dubbers,
    'is_blocked_by_geo': blocked,
    'is_blocked_by_copyrights': blocked,
    'is_ongoing': ongoing,
    'episodes_total': ?total,
    'genres': [
      for (final g in genres) {'name': g},
    ],
    'episodes': [for (final e in episodes) e.toMap(info.id)],
  };
}
