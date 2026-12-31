/// Permanent identifiers are separate from translated names and list order.
/// Files, reading progress, subscriptions and the Android player share them.
enum MediaKind {
  books('Книги'),
  anime('Аниме');

  const MediaKind(this.label);
  final String label;
}

abstract interface class MediaSource {
  String get id;
  String get label;
  String get host;
  MediaKind get kind;
}

enum MangaSite implements MediaSource {
  remanga('remanga', 'ReManga', 'remanga.org', '/catalog'),
  mangalib('mangalib', 'MangaLib', 'mangalib.me', '/ru/catalog');

  const MangaSite(this.id, this.label, this.host, this._path);
  @override
  final String id;
  @override
  final String label;
  @override
  final String host;
  final String _path;

  @override
  MediaKind get kind => MediaKind.books;
  Uri get page => Uri.https(host, _path);

  Uri titlePage(String slug) => switch (this) {
    remanga => Uri.https(host, '/manga/$slug/main'),
    mangalib => Uri.https(host, '/ru/manga/$slug'),
  };

  /// Some APIs require choosing the translation before loading chapters.
  bool get chaptersByBranch => switch (this) {
    remanga => true,
    mangalib => false,
  };

  String key(String slug) => switch (this) {
    remanga => '$id:$slug',
    mangalib => '$id:${slug.split('--').first}',
  };
}

const dreamCastHost = 'dreamerscast.com';

enum AnimeSource implements MediaSource {
  // Existing AniLibria records predate multiple sources and use bare IDs.
  libria(
    'libria',
    'AniLibria',
    'aniliberty.top',
    '',
    aliases: ['anilibria.tv', 'anilibria.top'],
  ),
  dreamCast(
    'dreamCast',
    'Dream Cast',
    dreamCastHost,
    'dc:',
    cacheKey: 'dreamcast',
  );

  const AnimeSource(
    this.id,
    this.label,
    this.host,
    this._prefix, {
    this.aliases = const [],
    this.cacheKey,
  });
  @override
  final String id;
  @override
  final String label;
  @override
  final String host;
  final List<String> aliases;
  final String _prefix;
  final String? cacheKey;

  @override
  MediaKind get kind => MediaKind.anime;
  String key(int number) => '$_prefix$number';

  Uri releasePage(String alias) => switch (this) {
    libria => Uri.https(host, '/anime/releases/$alias'),
    dreamCast => Uri.https(host, '/home/release/$alias'),
  };

  Uri? get schedulePage => switch (this) {
    libria => null,
    dreamCast => Uri.https(host, '/home/schedule'),
  };

  bool accepts(String address) {
    final lower = address.toLowerCase();
    final domain = lower.startsWith('www.') ? lower.substring(4) : lower;
    return domain == host || aliases.contains(domain);
  }

  static AnimeSource? fromHost(String host) =>
      values.where((source) => source.accepts(host)).singleOrNull;

  static AnimeSource fromCache(Object? value) {
    if (value == null) return libria;
    return values.firstWhere(
      (source) => source.cacheKey == value,
      orElse: () => throw const FormatException('Неизвестный источник аниме'),
    );
  }
}

const mediaSources = <MediaSource>[...MangaSite.values, ...AnimeSource.values];

T savedSource<T extends MediaSource>(List<T> sources, String? id) =>
    sources.firstWhere((s) => s.id == id, orElse: () => sources.first);
