import 'dart:convert';

import 'package:dreamlib/online.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';

final rem = TitleSource.match(
  Uri.parse('https://remanga.org/manga/series/main'),
)!;
final ml = TitleSource.match(
  Uri.parse('https://mangalib.me/ru/manga/42--series'),
)!;

class _Pages extends Online {
  final List<String> responses;
  int calls = 0;
  _Pages(this.responses) : super(rem);
  @override
  Future<String> get(Uri uri) async {
    expect(uri.queryParameters['page'], '${calls + 1}');
    return responses[calls++];
  }
}

String _page(int page, List<int> indices) => jsonEncode({
  'props': {'page': page, 'branch_id': 7},
  'content': [
    for (final index in indices)
      {
        'id': index * 10,
        'tome': 1,
        'chapter': index,
        'index': index,
        'is_paid': false,
      },
  ],
});

void main() {
  test(
    'ReManga follows short pages until index 1 and preserves reading order',
    () async {
      final api = _Pages([
        _page(1, [4, 3]),
        _page(2, [2, 1]),
      ]);
      expect((await api.chapters('7')).map((e) => e.number), [
        '1',
        '2',
        '3',
        '4',
      ]);
      expect(api.calls, 2);
    },
  );
  test('ReManga stops at exactly 100 without probing a missing page', () async {
    final api = _Pages([_page(1, List.generate(100, (i) => 100 - i))]);
    expect((await api.chapters('7')).length, 100);
    expect(api.calls, 1);
  });
  test('Unindexed ReManga pages can terminate with an empty result', () async {
    final first = jsonDecode(_page(1, List.generate(100, (i) => 100 - i)));
    for (final row in first['content']) {
      row.remove('index');
    }
    final api = _Pages([jsonEncode(first), _page(2, [])]);
    expect((await api.chapters('7')).length, 100);
    expect(api.calls, 2);
  });
  test(
    'ReManga rejects missing, overlapping and prematurely empty pages',
    () async {
      for (final next in [
        [1],
        [3, 2, 1],
        <int>[],
      ]) {
        final api = _Pages([
          _page(1, [4, 3]),
          _page(2, next),
        ]);
        await expectLater(api.chapters('7'), throwsFormatException);
      }
    },
  );
  test('Translation IDs survive unavailable counters and publishers', () {
    final parsed = rem.parse(
      '''<script>window["__RQ_1"].push({"queries":[{"state":{"data":{"json":{"dir":"series","main_name":"Книга","branches":[{"id":7,"count_chapters":3},{"id":"9","publishers":[{"name":" Лиса "},{"name":"Лиса"}]},{"id":9}]}}}}]});</script>''',
    );
    expect(parsed.translations, {'7': 'Перевод 7', '9': 'Лиса'});
    expect(parsed.branches.length, 2);
  });
  test('MangaLib fractional numbers and alternate translations round trip', () {
    const data =
        '{"data":[{"volume":" 2 ","number":"31,25","branches_count":2,"branches":[{"id":1,"branch_id":null,"expired_type":0},{"id":2,"branch_id":7,"expired_type":0}]}]}';
    final rows = Online(ml).parseList(data, '0', 1);
    expect(rows.map((e) => e.id), [1, 2]);
    expect(rows.last.link(ml).queryParameters['bid'], '7');
    expect(
      TitleSource.match(rows.last.link(ml))!.chapter,
      'Том 2 · Глава 31.25',
    );
    expect(
      () =>
          Online(ml)
              .parseList(data.replaceFirst('count":2', 'count":3'), '0', 1),
      throwsFormatException,
    );
    expect(
      () => Online(ml).parseList(data.replaceFirst('"id":2', '"id":1'), '0', 1),
      throwsFormatException,
    );
  });
  test('Malformed reader links cannot merge into a title', () {
    for (final path in [
      'read%2Fv1%2Fc1',
      'read/v1/c1?bid=1&bid=2',
      'read/v1/c1?bid=abc',
      'read/v1/c%FF',
    ]) {
      expect(
        TitleSource.match(Uri.parse('https://mangalib.me/ru/42--series/$path')),
        isNull,
      );
    }
  });
  test('MangaLib rejects malformed URLs and preserves encoded image names', () {
    const row = EpisodeRef(77, '1', '1', '0', '', '', false);
    List<PageSpec> parse(String path) => Online(ml).parsePages(
      jsonEncode({
        'data': {
          'id': 77,
          'manga_id': 42,
          'volume': 1,
          'number': 1,
          'expired_type': 0,
          'pages': [
            {
              'chapter_id': 77,
              'external': 0,
              'chunks': 0,
              'url': path,
              'width': 690,
              'height': 500,
            },
          ],
        },
      }),
      row,
    );
    const prefix = '//manga/series/chapters/77/';
    for (final path in [
      '%2e%2e/78/1.jpg',
      '%2Fhidden.jpg',
      'broken%zz.jpg',
      '../other.png',
      'file.jpg?redirect=1',
      '',
    ]) {
      expect(() => parse('$prefix$path'), throwsFormatException, reason: path);
    }
    expect(
      parse('${prefix}a%20b.jpg').single.url.toString(),
      'https://img3.cdnlibs.org/manga/series/chapters/77/a%20b.jpg',
    );
  });
  test('Unexpected response types fail as format errors', () {
    for (final data in [
      '[]',
      '{"data":[null]}',
      '{"data":[{"volume":1,"number":1,"branches":[1]}]}',
    ]) {
      expect(() => Online(ml).parseList(data, '0', 1), throwsFormatException);
    }
    expect(
      () => Online(ml)
          .parsePages('[]', const EpisodeRef(2, '1', '1', '0', '', '', false)),
      throwsFormatException,
    );
  });

  test('Explicit locks override other publication fields', () {
    final r = _page(1, [
      1,
    ]).replaceFirst('"is_paid":false', '"is_paid":false,"is_published":false');
    expect(Online(rem).parseList(r, '7', 1).single.locked, isTrue);
    const m =
        '{"data":[{"volume":"1","number":"1","is_paid":true,"branches":[{"id":7,"expired_type":0}]}]}';
    expect(Online(ml).parseList(m, '0', 1).single.locked, isTrue);
  });
}
