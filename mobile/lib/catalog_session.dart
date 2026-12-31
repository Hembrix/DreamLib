import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'manga_catalog.dart';

/// A separate filter, result set and scroll position for each visited site.
class CatalogFeed {
  CatalogFilter filter = const CatalogFilter();
  final titles = <CatalogTitle>[];
  CatalogQuery? query;
  int page = 0;
  bool loading = false, more = false, limited = false;
  String? error, seed;
  double offset = 0;
  int _revision = 0;
  bool _retryFirst = false;

  void _clear() {
    _revision++;
    query = null;
    loading = more = limited = false;
    page = 0;
    seed = error = null;
    titles.clear();
    offset = 0;
  }
}

class CatalogSession extends ChangeNotifier {
  final MangaApi api;
  final covers = CatalogCovers();
  final _feeds = <MangaSite, CatalogFeed>{};
  final _options = <MangaSite, Future<CatalogOptions>>{};
  bool _closed = false;
  Timer? _timer;
  MangaSite site;
  String text = '';
  MangaOrder order = MangaOrder.popular;
  CatalogSession({this.api = const MangaApi(), this.site = MangaSite.remanga});

  CatalogFeed get feed => _feeds.putIfAbsent(site, CatalogFeed.new);
  bool get waiting => _timer?.isActive ?? false;
  bool get filtered => feed.filter.count > 0;
  CatalogQuery get current =>
      CatalogQuery(site, text: text, order: order, filter: feed.filter);

  Future<CatalogOptions> options(MangaSite source) =>
      _options[source] ??= api.options(source).catchError((Object error) {
        _options.remove(source);
        throw error;
      });

  Future<void> start() async {
    if (!waiting && feed.query == null && !feed.loading) {
      await _load(first: true);
    }
  }

  Future<void> select(MangaSite value) async {
    if (value == site) return;
    _timer?.cancel();
    site = value;
    if (feed.query == null) {
      await start();
    } else {
      notifyListeners();
    }
  }

  void search(String value, {bool submit = false}) {
    final term = value.trim();
    if (term == text && !submit) return;
    _timer?.cancel();
    if (term != text) {
      text = term;
      for (final f in _feeds.values) {
        f._clear();
      }
    }
    if (submit || term.isEmpty) {
      unawaited(start());
    } else {
      _timer = Timer(
        const Duration(milliseconds: 450),
        () => unawaited(start()),
      );
      notifyListeners();
    }
  }

  Future<void> sort(MangaOrder next) async {
    if (order == next) return;
    order = next;
    for (final f in _feeds.values) {
      f._clear();
    }
    await refresh();
  }

  Future<void> apply(CatalogFilter filter) {
    feed._clear();
    feed.filter = filter;
    return refresh();
  }

  Future<void> reset() {
    text = '';
    for (final f in _feeds.values) {
      f._clear();
    }
    return apply(const CatalogFilter());
  }

  Future<void> refresh() {
    _timer?.cancel();
    return _load(first: true);
  }

  Future<void> next() async {
    if (waiting || feed.loading || !feed.more || feed.error != null) return;
    await _load(first: false);
  }

  Future<void> retry() => _load(first: feed._retryFirst);

  Future<void> _load({required bool first}) async {
    if (_closed) return;
    final target = feed;
    final revision = ++target._revision;
    final query = first ? current : target.query!;
    final number = first ? 1 : target.page + 1;
    target.query = query;
    target.loading = true;
    target.error = null;
    target._retryFirst = first;
    notifyListeners();
    bool stale() => _closed || revision != target._revision;
    try {
      final result = await api.fetch(
        query,
        number,
        seed: first ? null : target.seed,
      );
      if (stale()) return;
      final seen = first ? <String>{} : target.titles.map((e) => e.key).toSet();
      final extra = result.titles
          .where((e) => e.source.provider == query.site && seen.add(e.key))
          .toList();
      if (first) target.titles.clear();
      target.titles.addAll(extra);
      target.page = number;
      target.seed = result.seed ?? (first ? null : target.seed);
      target.limited = result.limited;
      // Some providers repeat their last page. Never loop on it.
      target.more =
          result.more && !result.limited && (first || extra.isNotEmpty);
    } catch (_) {
      if (stale()) return;
      target.error = first
          ? 'Не удалось загрузить каталог ${query.site.label}'
          : 'Не удалось загрузить следующую страницу';
    } finally {
      if (!stale()) {
        target.loading = false;
        if (target == feed) notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    covers.dispose();
    super.dispose();
  }
}

/// Keep recently viewed thumbnails without persisting books to the shelf.
class CatalogCovers {
  static const _budget = 10 * 1024 * 1024;
  final _cache = <Uri, Uint8List>{};
  final _requests = <Uri, Completer<Uint8List?>>{};
  final _queue = Queue<CatalogTitle>();
  int _bytes = 0, _active = 0;
  bool _closed = false;

  Future<Uint8List?> request(CatalogTitle book) {
    final uri = book.cover;
    if (_closed || uri == null) return Future.value(null);
    final hit = _cache.remove(uri);
    if (hit != null) {
      _cache[uri] = hit;
      return Future.value(hit);
    }
    final pending = _requests[uri];
    if (pending != null) return pending.future;
    final job = Completer<Uint8List?>();
    _requests[uri] = job;
    _queue.addLast(book);
    while (_queue.length > 40) {
      _requests.remove(_queue.removeFirst().cover)?.complete(null);
    }
    _pump();
    return job.future;
  }

  void _pump() {
    while (!_closed && _active < 4 && _queue.isNotEmpty) {
      _active++;
      unawaited(_read(_queue.removeFirst()));
    }
  }

  Future<void> _read(CatalogTitle book) async {
    final uri = book.cover!;
    Uint8List? bytes;
    try {
      bytes = await book.source.cover(uri);
      if (!_closed && bytes != null) {
        _cache[uri] = bytes;
        _bytes += bytes.length;
        while (_bytes > _budget || _cache.length > 80) {
          _bytes -= _cache.remove(_cache.keys.first)!.length;
        }
      }
    } finally {
      _requests.remove(uri)?.complete(bytes);
      _active--;
      _pump();
    }
  }

  void dispose() {
    _closed = true;
    for (final job in _requests.values) {
      job.complete(null);
    }
    _requests.clear();
    _queue.clear();
    _cache.clear();
  }
}
