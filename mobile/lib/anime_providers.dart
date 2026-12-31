import 'dart:typed_data';

import 'anilibria.dart';
import 'dream_cast.dart';

class AnimeCatalogPage {
  final List<AnimeSummary> items;
  final int page;
  final int total;
  final bool hasMore;

  const AnimeCatalogPage(
    this.items,
    this.page,
    this.total, {
    this.hasMore = false,
  });
}

typedef AnimeSchedule = Map<int, List<AnimeSummary>>;

/// The UI and background checks use the same source-specific operations.
class AnimeProvider {
  final String action;
  final String heading;
  final Future<AnimeCatalogPage> Function(String query, int page) search;
  final Future<AnimeRelease> Function(AnimeLink link) resolve;
  final Future<AnimeRelease> Function(AnimeSummary info) refresh;
  final Future<Uint8List?> Function(AnimeSummary info) cover;
  final Future<AnimeSchedule> Function()? schedule;
  final Uri? schedulePage;

  const AnimeProvider({
    required this.action,
    required this.heading,
    required this.search,
    required this.resolve,
    required this.refresh,
    required this.cover,
    this.schedule,
    this.schedulePage,
  }) : assert((schedule == null) == (schedulePage == null));
}

class AnimeProviders {
  final AniLibria api;
  final DreamCast dream;

  const AnimeProviders({
    this.api = const AniLibria(),
    this.dream = const DreamCast(),
  });

  AnimeProvider operator [](AnimeSource source) => switch (source) {
    AnimeSource.libria => AnimeProvider(
      action: 'Новые серии',
      heading: 'Новые серии',
      search: (term, page) async {
        if (page != 1) throw ArgumentError.value(page);
        final items = await api.search(term);
        return AnimeCatalogPage(items, page, items.length);
      },
      resolve: api.resolve,
      refresh: (info) => api.release(info.id.toString()),
      cover: api.cover,
    ),
    AnimeSource.dreamCast => AnimeProvider(
      action: 'Каталог',
      heading: 'Каталог ${source.label}',
      search: (term, page) async {
        final result = await dream.search(term, page: page);
        return AnimeCatalogPage(
          result.items,
          result.page,
          result.total,
          hasMore: result.hasMore,
        );
      },
      resolve: (link) => dream.release(link.value),
      refresh: (info) => dream.release(info.alias),
      cover: dream.cover,
      schedule: dream.schedule,
      schedulePage: source.schedulePage,
    ),
  };

  List<AnimeSummary> _unique(AnimeSource source, List<AnimeSummary> rows) {
    final map = {
      for (final item in rows)
        if (item.source == source) item.key: item,
    };
    if (rows.isNotEmpty && map.isEmpty) {
      throw const FormatException('Список относится к другому сайту');
    }
    return map.values.toList(growable: false);
  }

  Future<AnimeCatalogPage> search(
    AnimeSource source,
    String term,
    int page,
  ) async {
    final data = await this[source].search(term, page);
    if (data.page != page || page < 1) {
      throw const FormatException('Неверная страница каталога');
    }
    final rows = _unique(source, data.items);
    return AnimeCatalogPage(
      rows,
      page,
      data.hasMore
          ? data.total
          : page == 1
          ? rows.length
          : data.total,
      hasMore: rows.isNotEmpty && data.hasMore,
    );
  }

  Future<AnimeSchedule> schedule(AnimeSource source) async {
    final fetch = this[source].schedule;
    if (fetch == null) throw const FormatException('Нет расписания');
    final days = await fetch();
    if (days.isEmpty || days.keys.any((day) => day < 1 || day > 7)) {
      throw const FormatException('Неверный день расписания');
    }
    return {
      for (final entry in days.entries) entry.key: _unique(source, entry.value),
    };
  }

  Future<AnimeRelease> resolve(AnimeLink link) async {
    if (link.catalog) throw const FormatException('Укажите ссылку на релиз');
    final release = await this[link.source].resolve(link);
    if (release.info.source != link.source) {
      throw const FormatException('Источник релиза изменился');
    }
    return release;
  }

  Future<AnimeRelease> refresh(AnimeSummary info) async {
    final release = await this[info.source].refresh(info);
    if (release.info.key != info.key) {
      throw const FormatException('Ответ относится к другому релизу');
    }
    return release;
  }
}
