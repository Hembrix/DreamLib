import 'dart:async';

import 'package:dreamlib/catalog_session.dart';
import 'package:dreamlib/manga_catalog.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';

const rem = MangaSite.remanga;
const lib = MangaSite.mangalib;

class _Delayed extends MangaApi {
  final requests = <(CatalogQuery, int, String?)>[];
  final responses = <Completer<CatalogPage>>[];
  @override
  Future<CatalogPage> fetch(CatalogQuery query, int page, {String? seed}) {
    requests.add((query, page, seed));
    final answer = Completer<CatalogPage>();
    responses.add(answer);
    return answer.future;
  }
}

CatalogPage _page(String group, {bool more = true, String? seed}) {
  final list = group
      .split('')
      .map(
        (letter) => CatalogTitle(
          TitleSource.match(Uri.https('remanga.org', '/manga/$letter/main'))!,
          letter,
        ),
      )
      .toList();
  return CatalogPage(list, more: more, seed: seed);
}

void main() {
  test(
    'Reject contradictory metadata but keep unknown fields and the paging seed',
    () {
      const filter = CatalogFilter(
        type: (id: 5, label: 'Манхва'),
        status: (id: 1, label: 'Онгоинг'),
        fromYear: 2022,
        toYear: 2025,
      );
      final page = CatalogPage.parse(lib, 1, {
        'meta': {'current_page': 1, 'has_next_page': true, 'seed': 'next-1'},
        'data': [
          for (final (id, status, type, year) in [
            (1, 'Онгоинг', 'Манхва', 2022),
            (2, 'Завершён', 'Манхва', 2023),
            (3, 'Онгоинг', 'Манхва', 2026),
            (4, 'Онгоинг', 'Манга', 2025),
            (5, 'Онгоинг', 'Манхва', 2025),
            (6, 'Онгоинг', 'Манхва', 2019),
          ])
            {
              'slug_url': '$id--title',
              'rus_name': 'Книга $id',
              'type': {'label': type},
              'status': {'label': status},
              'releaseDateString': '$year г.',
            },
          {'slug_url': '7--book', 'rus_name': 'Название'},
        ],
      });
      final visible = page.filtered(filter);
      expect(visible.titles.map((e) => e.key), [
        'mangalib:1',
        'mangalib:5',
        'mangalib:7',
      ]);
      expect(visible.more, isTrue);
      expect(visible.seed, 'next-1');
      expect(page.filtered(const CatalogFilter()).titles, hasLength(7));
    },
  );

  test(
    'Each catalog keeps sort, search and filter parameters while paging',
    () {
      const filter = CatalogFilter(
        type: (id: 2, label: 'Манхва'),
        status: (id: 2, label: 'Продолжается'),
        genres: [(id: 2, label: 'Экшен'), (id: 38, label: 'Фэнтези')],
        fromYear: 2020,
        toYear: 2024,
      );
      const text = 'Ночь & День + 2';
      final remUrl = const CatalogQuery(
        rem,
        text: text,
        filter: filter,
        order: MangaOrder.updates,
      ).url(3);
      expect(remUrl.host, 'api.remanga.org');
      expect(remUrl.path, '/api/v2/search/catalog/');
      expect(remUrl.queryParametersAll['genres'], ['2', '38']);
      expect(remUrl.queryParameters, containsPair('search', text));
      expect(remUrl.queryParameters, containsPair('ordering', '-chapter_date'));
      expect(remUrl.queryParameters, containsPair('page', '3'));
      expect(remUrl.queryParameters, containsPair('issue_year_gte', '2020'));
      expect(remUrl.queryParameters, containsPair('issue_year_lte', '2024'));
      expect(remUrl.queryParameters, containsPair('status', '2'));
      const query = CatalogQuery(
        lib,
        text: text,
        filter: filter,
        order: MangaOrder.rating,
      );
      final ml = query.url(2, seed: 'a123');
      expect(ml.host, 'api.cdnlibs.org');
      expect(ml.queryParametersAll['genres[]'], ['2', '38']);
      expect(ml.queryParameters, containsPair('site_id[]', '1'));
      expect(ml.queryParameters, containsPair('sort_by', 'rate_avg'));
      expect(ml.queryParameters, containsPair('rate_min', '50'));
      expect(ml.queryParameters, containsPair('q', text));
      expect(ml.queryParameters, containsPair('seed', 'a123'));
      expect(ml.queryParameters, containsPair('year_max', '2024'));
      expect(
        query.url(1, seed: 'old').queryParameters,
        isNot(contains('seed')),
      );
      expect(
        query.url(3, seed: '?x=y').queryParameters,
        isNot(contains('seed')),
      );
    },
  );

  test(
    'ReManga only keeps unblocked, canonical titles and supported thumbnails',
    () {
      const cover = '/media/titles/sunset/cover.webp';
      const good = {
        'dir': 'sunset',
        'main_name': 'Закат',
        'avg_rating': 9.55,
        'type': {'id': 2, 'name': 'Манхва'},
        'status': {'id': 2, 'name': 'Продолжается'},
        'genres': [
          {'id': 1, 'name': 'Драма'},
        ],
        'cover': {'mid': cover},
        'issue_year': 2022,
      };
      final result = CatalogPage.parse(rem, 1, {
        'next': '/api/v2/search/catalog/?page=2&count=30',
        'results': [
          good,
          good,
          {...good, 'dir': 'locked', 'is_forbidden': true},
          {...good, 'dir': 'https://example.com'},
          {...good, 'dir': 'bad%2fother'},
          null,
          {
            ...good,
            'dir': 'other',
            'cover': {'mid': '//bad.example/media/titles/cover.webp'},
          },
        ],
      });
      expect(result.more, isTrue);
      expect(result.titles.length, 2);
      final item = result.titles.first;
      expect(item.key, 'remanga:sunset');
      expect(
        item.source.page.toString(),
        'https://remanga.org/manga/sunset/main',
      );
      expect(item.cover.toString(), 'https://remanga.org$cover');
      expect(item.caption, 'Манхва · 2022');
      expect(item.genres, ['Драма']);
      expect(item.rating, 9.55);
      expect(result.titles.last.cover, isNull);
      expect(
        () => CatalogPage.parse(rem, 1, {
          'results': [good],
          'next': '/api/v2/search/catalog/?page=1',
        }),
        throwsFormatException,
      );
    },
  );

  test('MangaLib uses site 1, title IDs, release dates and catalog limits', () {
    const row = {
      'id': 38,
      'slug_url': '38--dawn',
      'site': 1,
      'model': 'manga',
      'name': 'Dawn',
      'rus_name': 'Рассвет',
      'type': {'label': 'Манга'},
      'cover': {
        'md': 'https://cover.cdnlibs.org/uploads/cover/dawn/poster.jpg',
      },
      'rating': {'average': '9.62'},
      'releaseDateString': '13 января 2019 г.',
    };
    final result = CatalogPage.parse(lib, 2, {
      'meta': {
        'current_page': 2,
        'has_next_page': true,
        'seed': 'v2-a',
        'catalog_limited': true,
      },
      'data': [
        row,
        {...row, 'slug_url': '66--dawn'},
        {...row, 'id': 39, 'slug_url': '39--dawn', 'site': 3},
        {...row, 'id': 40, 'slug_url': '40--dawn', 'model': 'novel'},
      ],
    });
    expect(result.titles.single.key, 'mangalib:38');
    expect(result.titles.single.title, 'Рассвет');
    expect(result.titles.single.rating, 9.62);
    expect(result.titles.single.year, '2019');
    expect(result.titles.single.cover?.host, 'cover.cdnlibs.org');
    expect(result.seed, 'v2-a');
    expect(result.limited, isTrue);
    expect(result.more, isFalse);
    expect(
      () => CatalogPage.parse(lib, 3, {
        'meta': {'current_page': 2},
        'data': [row],
      }),
      throwsFormatException,
    );
    expect(
      () => CatalogPage.parse(lib, 1, {
        'data': {'error': 'limited'},
      }),
      throwsFormatException,
    );
  });

  test('Filter lists exclude unrelated sites and hidden entries', () {
    final opts = CatalogOptions.parse(lib, {
      'data': {
        'types': [
          {
            'id': 1,
            'label': 'Манга',
            'site_ids': [1, 4],
          },
          {
            'id': 2,
            'label': 'Аниме',
            'site_ids': [5],
          },
        ],
        'status': [
          {'id': 2, 'label': 'Завершён'},
        ],
        'genres': [
          {'id': 20, 'name': 'Фэнтези'},
          {'id': 12, 'name': 'Драма'},
          {'id': 14, 'name': 'Скрыто', 'is_hidden': true},
        ],
      },
    });
    expect(opts.types.single.label, 'Манга');
    expect(opts.genres.map((i) => i.label), ['Драма', 'Фэнтези']);
    expect(opts.statuses.single.id, 2);
  });

  group('Catalog browsing', () {
    late _Delayed api;
    late CatalogSession session;
    setUp(() {
      api = _Delayed();
      session = CatalogSession(api: api);
      addTearDown(session.dispose);
    });
    test(
      'Late initial results cannot overwrite a more recent search',
      () async {
        final initial = session.start();
        session.search('Ночь', submit: true);
        session.search('Новое', submit: true);
        api.responses[2].complete(_page('xy'));
        api.responses[1].completeError(const FormatException());
        api.responses[0].complete(_page('ab'));
        await initial;
        expect(session.feed.query!.text, 'Новое');
        expect(session.feed.titles.map((e) => e.title), ['x', 'y']);
        expect(session.feed.error, isNull);
      },
    );
    test(
      'Each site keeps its own filters. Both use the same search term',
      () async {
        session.search('закат', submit: true);
        api.responses[0].complete(_page('a'));
        final load = session.apply(const CatalogFilter(fromYear: 2022));
        api.responses[1].complete(_page('b'));
        await load;
        session.feed.offset = 123;
        final other = session.select(lib);
        expect(api.requests.last.$1.text, 'закат');
        expect(api.requests.last.$1.filter.count, 0);
        api.responses.last.complete(_page('c'));
        await other;
        await session.select(rem);
        expect(session.feed.titles.single.title, 'b');
        expect(session.feed.filter.fromYear, 2022);
        expect(session.feed.offset, 123);
        expect(api.requests.length, 3);
      },
    );
    test(
      'Retry keeps the list, page and seed. Repeated pages are deduplicated',
      () async {
        final initial = session.start();
        api.responses.single.complete(_page('abc', seed: 'stable'));
        await initial;
        final second = session.next();
        await session.next();
        expect(api.requests.length, 2);
        api.responses.last.completeError(Exception('offline'));
        await second;
        expect(session.feed.titles.length, 3);
        expect(session.feed.error, isNotNull);
        final retry = session.retry();
        expect(api.requests.last.$2, 2);
        expect(api.requests.last.$3, 'stable');
        api.responses.last.complete(_page('bcd'));
        await retry;
        expect(session.feed.titles.map((b) => b.title).join(), 'abcd');
        final last = session.next();
        api.responses.last.complete(_page('bcd'));
        await last;
        expect(session.feed.more, isFalse);
        expect(session.feed.titles.length, 4);
      },
    );
    test(
      'Disposing with pending requests does not notify detached screens',
      () async {
        final temp = CatalogSession(api: api);
        final loaded = temp.start();
        temp.dispose();
        api.responses.last.complete(_page('abc'));
        await loaded;
        expect(temp.feed.titles, isEmpty);
      },
    );
  });
}
