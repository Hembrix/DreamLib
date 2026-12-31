import 'dart:io';

import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TitleSource? match(String url) => TitleSource.match(Uri.parse(url));
  test('Normalize title and reader links without fetching arbitrary URLs', () {
    final src = match(
      'https://remanga.org/manga/%3C17.06.2026%3Eexample/52?page=4',
    )!;
    expect(
      src.page.toString(),
      'https://remanga.org/manga/%3C17.06.2026%3Eexample/main',
    );
    expect(match(src.contents.toString())!.key, src.key);
    final ml = match('https://mangalib.me/ru/27--name/read/v2/c3.5')!;
    expect(ml.chapter, 'Том 2 · Глава 3.5');
    expect(ml.page.toString(), 'https://mangalib.me/ru/manga/27--name');
    for (final url in [
      'https://remanga.org.evil.org/manga/a',
      'https://remanga.org/manga/a%2Fb',
      'https://remanga.org/user/x',
      'https://mangalib.me:888/ru/manga/27--a',
      'https://x@mangalib.me/ru/manga/2--a',
      'http://remanga.org/manga/a',
    ]) {
      expect(match(url), isNull, reason: url);
    }
  });
  test('Only import metadata matching the linked series', () async {
    final ml = match('https://mangalib.me/ru/manga/42--example')!;
    const sample =
        '<script type="application/ld+json">{"url":"http://mangalib.me/ru/manga/42--example","name":"Книга","description":"<b>Текст</b>","genre":["Драма"],"image":"https://example.org/a.jpg"}</script>';
    final info = ml.parse(sample);
    expect(info.description, 'Текст');
    expect(info.genres, ['Драма']);
    expect(await ml.cover(info.image), isNull);
    expect(
      () => ml.parse(sample.replaceFirst('42--', '21--')),
      throwsFormatException,
    );
    expect(() => ml.parse('login required'), throwsFormatException);
  });
  test('ReManga takes only the linked ComicSeries from a JSON-LD graph', () {
    final source = match('https://remanga.org/manga/one/main')!;
    const text = '''<script type="application/ld+json">
      {"@graph":[
        {"@type":"ComicSeries","url":"https://remanga.org/manga/two/main","name":"Другая","genre":["Школа"]},
        {"@type":"ComicSeries","url":"https://remanga.org/manga/one/main","name":"Первая","genre":["Драма","Экшен","Драма"]},
        {"@type":"WebPage","url":"https://remanga.org/manga/one/main","name":"Страница"}
      ]}
      </script>''';
    final result = source.parse(text);
    expect(result.name, 'Первая');
    expect(result.genres, ['Драма', 'Экшен']);
  });
  test('ReManga can recover genres from confirmed public title metadata', () {
    final source = match('https://remanga.org/manga/one/main')!;
    final info = source.parse(
      '''<script>window["__RQ_1"].push({"queries":[{"state":{"data":{"json":{"dir":"one","main_name":"Книга","genres":[{"name":"Школа"},{"name":"Экшен"}]}}}}]});</script>''',
    );
    expect(info.genres, ['Школа', 'Экшен']);
  });
  test('ReManga includes branch count and first chapter from public JSON', () {
    final rem = match('https://remanga.org/manga/book')!;
    final info = rem.parse(
      '''<script>window["__RQ_1"].push({"queries":[{"state":{"data":{"json":{"dir":"book","main_name":"Книга","branches":[{"publishers":[{"name":"Сова"}],"count_chapters":12}],"first_chapter":{"id":101}}}}}]});</script>''',
    );
    expect(info.first, 'https://remanga.org/manga/book/101');
    expect(info.branches.single, contains('Сова'));
    expect(info.branches.single, contains('12'));
  });
  if (const bool.fromEnvironment('LIVE_CARDS')) {
    test('Verify both public title pages and cover decoding', () async {
      for (final url in [
        'https://remanga.org/manga/%3C17.06.2026%3Egenius-mushroom-trainer/main',
        'https://mangalib.me/ru/manga/2706--oemojisangjuui',
      ]) {
        final src = match(url)!;
        final info = await src.fetch();
        expect(info.description, isNotEmpty);
        expect(info.genres, isNotEmpty);
        if (src.remanga) expect(info.branches, isNotEmpty);
        final data = await src.cover(info.image);
        stdout.writeln(
          '${src.site} ${info.name} ${info.branches} cover: ${data?.length}',
        );
        expect(data, isNotNull);
      }
    }, timeout: const Timeout(Duration(seconds: 60)));
  }
}
