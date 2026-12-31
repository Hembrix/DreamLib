import 'dart:async';
import 'dart:typed_data';

import 'package:dreamlib/anime_library.dart';
import 'package:dreamlib/anilibria.dart';
import 'package:dreamlib/dream_cast.dart';
import 'package:dreamlib/manga_catalog.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/title_source.dart';

import 'anilibria_test.dart' show SampleApi, exampleAnime;
import 'dream_cast_test.dart' show DreamFixture;

CatalogTitle mangaTitle(MangaSite site, int n) {
  final uri = Uri.https(
    site.host,
    site == MangaSite.remanga ? '/manga/book-$n/main' : '/ru/manga/$n--book',
  );
  return CatalogTitle(
    TitleSource.match(uri)!,
    '${site.label} · Рассказ $n',
    type: 'Манга',
  );
}

AnimeSummary showInfo(AnimeSource site, int n) => AnimeSummary(
  id: n,
  title: '${site.label} · Сериал $n',
  alias: site == AnimeSource.libria ? 'my-demo' : '$n-demo',
  source: site,
);

class SearchManga extends MangaApi {
  final calls = <(MangaSite, String, int, String?)>[];
  final blocked = <MangaSite>{};
  final delays = <String, Completer<void>>{};
  bool overlap = false;
  @override
  Future<CatalogPage> fetch(
    CatalogQuery query,
    int page, {
    String? seed,
  }) async {
    final site = query.site;
    calls.add((site, query.text, page, seed));
    final wait = delays[query.text];
    if (wait != null) await wait.future;
    if (blocked.contains(site)) throw const FormatException();
    final offset = overlap ? 0 : (page - 1) * 3;
    return CatalogPage(
      [
        for (var n = 1; n <= 3; n++) mangaTitle(site, offset + n),
        mangaTitle(site, offset + 1),
        mangaTitle(
          site == MangaSite.remanga ? MangaSite.mangalib : MangaSite.remanga,
          98,
        ),
      ],
      more: page < 3,
      seed: 'page-$page',
    );
  }

  @override
  Future<TitleInfo> details(CatalogTitle book) async =>
      TitleInfo(book.title, 'Описание', const [], const [], null, null);
}

class SearchLibria extends SampleApi {
  final calls = <String>[];
  final delays = <String, Completer<void>>{};
  @override
  Future<List<AnimeSummary>> search(String query) async {
    calls.add(query);
    final wait = delays[query];
    if (wait != null) await wait.future;
    return [
      showInfo(AnimeSource.libria, 34),
      showInfo(AnimeSource.libria, 34),
      showInfo(AnimeSource.dreamCast, 34),
    ];
  }

  @override
  Future<AnimeRelease> release(String idOrAlias) async => AnimeRelease.fromMap(
    exampleAnime()..remove('poster'),
    expected: idOrAlias,
  );
  @override
  Future<Uint8List?> cover(AnimeSummary info) async => null;
}

class SearchDream extends DreamFixture {
  final calls = <(String, int)>[];
  bool fail = false;
  @override
  Future<DreamPage> search(String query, {int page = 1}) async {
    calls.add((query, page));
    if (fail) throw const FormatException();
    return DreamPage([showInfo(AnimeSource.dreamCast, 33 + page)], page, 22);
  }

  @override
  Future<Uint8List?> cover(AnimeSummary info) async => null;
}

class TestShelf extends Shelf {
  final SearchLibria api = SearchLibria();
  final SearchDream cast = SearchDream();
  late final _anime = AnimeLibrary(db, api: api, dream: cast)..loaded = true;
  @override
  AnimeLibrary get anime => _anime;
  TestShelf(super.db);
}
