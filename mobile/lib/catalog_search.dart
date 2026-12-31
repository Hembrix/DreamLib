import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'anime_models.dart';
import 'anime_providers.dart';
import 'manga_catalog.dart';
import 'media_sources.dart';

/// The shared search sends titles only. Links belong in the site-specific
/// import dialog and must not be forwarded to the other catalogs.
String? titleProblem(String raw) {
  final term = raw.trim();
  if (term.isEmpty) return 'Введите название';
  if (term.length > 150) return 'Сократите запрос до 150 символов';
  if (RegExp(
    r'://|//|www\.|@|[\r\n]|(?:^|\s)[\w-]+(?:\.[\w-]+)*\.[a-z]{2,}(?:[/?#:\s]|$)',
    caseSensitive: false,
  ).hasMatch(term)) {
    return 'Введите название. Для ссылки используйте «Вставить ссылку» в каталоге.';
  }
  return null;
}

sealed class TitleMatch {
  String get key;
  String get title;
  String get caption;
  MediaSource get source;
}

final class BookMatch extends TitleMatch {
  final CatalogTitle book;
  BookMatch(this.book);
  @override
  String get key => book.key;
  @override
  String get title => book.title;
  @override
  String get caption => book.caption;
  @override
  MediaSource get source => book.source.provider;
}

final class AnimeMatch extends TitleMatch {
  final AnimeSummary info;
  AnimeMatch(this.info);
  @override
  String get key => info.key;
  @override
  String get title => info.title;
  @override
  String get caption => info.subtitle;
  @override
  MediaSource get source => info.source;
}

class SearchGroup {
  final MediaSource source;
  final String term;
  final List<TitleMatch> items = [];
  int page = 0;
  bool loading = false;
  bool failed = false;
  bool more = false;
  String? _seed;
  SearchGroup._(this.source, this.term);
}

/// Site results are independent. Changing the query drops queued work.
/// In-flight requests still occupy a slot, but can no longer change the UI.
class CatalogSearch extends ChangeNotifier {
  final MangaApi manga;
  final AnimeProviders anime;
  final _groups = <String, SearchGroup>{};
  final _queue = Queue<SearchGroup>();
  static const concurrency = 3;
  int _active = 0;
  bool _closed = false;
  String term = '';

  CatalogSearch(this.manga, this.anime);
  Iterable<SearchGroup> get groups => _groups.values;
  int get pending => groups.where((e) => e.loading).length;
  int get count => groups.fold(0, (total, group) => total + group.items.length);

  void clear() {
    _groups.clear();
    _queue.clear();
    term = '';
    notifyListeners();
  }

  /// Remove disabled sites before their queued requests start.
  /// Dropping its group also makes an already running response stale.
  void restrictTo(Iterable<MediaSource> sites) {
    final allowed = sites.map((s) => s.id).toSet();
    if (allowed.containsAll(_groups.keys)) return;
    _queue.removeWhere((group) => !allowed.contains(group.source.id));
    _groups.removeWhere((id, _) => !allowed.contains(id));
    if (_groups.isEmpty) term = '';
    notifyListeners();
  }

  void submit(String input, Iterable<MediaSource> sources) {
    final text = input.trim();
    if (titleProblem(text) != null) {
      clear();
      return;
    }
    _groups.clear();
    _queue.clear();
    term = text;
    for (final source in sources) {
      if (_groups.containsKey(source.id)) continue;
      final group = SearchGroup._(source, term)..loading = true;
      _groups[source.id] = group;
      _queue.add(group);
    }
    notifyListeners();
    _pump();
  }

  void request(SearchGroup group) {
    if (_closed ||
        group.loading ||
        !(group.failed || group.more) ||
        _groups[group.source.id] != group) {
      return;
    }
    group.loading = true;
    group.failed = false;
    _queue.add(group);
    notifyListeners();
    _pump();
  }

  void _pump() {
    while (!_closed && _active < concurrency && _queue.isNotEmpty) {
      _active++;
      unawaited(_fetch(_queue.removeFirst()));
    }
  }

  Future<void> _fetch(SearchGroup group) async {
    final source = group.source;
    final page = group.page + 1;
    bool stale() => _closed || _groups[source.id] != group;
    try {
      final Iterable<TitleMatch> matches;
      final bool more;
      switch (source) {
        case MangaSite():
          final response = await manga.fetch(
            CatalogQuery(source, text: group.term),
            page,
            seed: group._seed,
          );
          if (stale()) return;
          matches = response.titles.map(BookMatch.new);
          more = response.more && !response.limited;
          group._seed = response.seed ?? group._seed;
        case AnimeSource():
          final response = await anime.search(source, group.term, page);
          if (stale()) return;
          matches = response.items.map(AnimeMatch.new);
          more = response.hasMore;
        default:
          throw UnsupportedError(source.id);
      }
      final seen = group.items.map((row) => row.key).toSet();
      final extra = matches
          .where((row) => row.source == source && seen.add(row.key))
          .toList();
      group.items.addAll(extra);
      group.page = page;
      group.more = more && extra.isNotEmpty;
    } catch (_) {
      if (!stale()) group.failed = true;
    } finally {
      _active--;
      if (!stale()) {
        group.loading = false;
        notifyListeners();
      }
      _pump();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _queue.clear();
    _groups.clear();
    super.dispose();
  }
}
