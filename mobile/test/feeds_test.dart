import 'dart:io';

import 'package:dreamlib/feeds.dart';
import 'package:dreamlib/shelf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

final source = Webtoon.match(Uri.parse(exampleSeries))!;
String xml(List<int> ids) =>
    '''<rss version="2.0"><channel>
<title><![CDATA[Test & More]]></title><link>$exampleSeries</link>
${ids.map((n) => '<item><title>Chapter $n</title><link>https://www.webtoons.com/en/tiptoon/webtoon-now/test/viewer?title_no=2025&amp;episode_no=$n</link></item>').join()}
</channel></rss>''';

class Fixture implements SeriesSource {
  @override
  String get key => source.key;
  @override
  Uri get series => source.series;
  String response = xml([2, 1]);
  @override
  Future<Feed> fetch() async => source.parse(response);
}

void main() {
  test('Normalizes mobile and chapter URLs to the same series', () {
    final mobile = Uri.parse(
      'https://m.webtoons.com/en/tiptoon/webtoon-now/test/viewer?title_no=2025&episode_no=2',
    );
    expect(Webtoon.match(mobile)?.key, source.key);
    expect(Webtoon.match(source.rss)?.series, source.series);
    expect(
      Webtoon.match(mobile.replace(host: 'www.webtoons.com.example.org')),
      isNull,
    );
    expect(Webtoon.match(Uri.parse('https://remanga.org/')), isNull);
  });
  test('Rejects an empty feed, wrong series and untrusted links', () {
    for (final data in [
      xml([]),
      xml([1]).replaceAll('2025', '2026'),
      xml([1]).replaceFirst(
        'https://www.webtoons.com/en/tiptoon/webtoon-now/test',
        'https://other.example/test',
      ),
      '<html/>',
    ]) {
      expect(() => source.parse(data), throwsFormatException);
    }
  });
  test(
    'No initial alerts, one update, no duplicates, old items survive failures',
    () async {
      final db = await databaseFactoryMemory.openDatabase('feeds');
      addTearDown(db.close);
      final fixture = Fixture();
      final shelf = Shelf(db);
      expect(await shelf.subscribe(fixture, ''), isTrue);
      expect(await shelf.subscribe(fixture, ''), isFalse);
      expect(shelf.items.single.title, 'Test & More');
      expect(shelf.items.single.feed!.fresh, 0);
      fixture.response = xml([3, 3, 2]);
      await shelf.refresh(fixture);
      await shelf.refresh(fixture);
      expect(shelf.items.single.feed!.episodes.map((e) => e.id), [
        '3',
        '2',
        '1',
      ]);
      expect(shelf.items.single.feed!.fresh, 1);
      await shelf.mark(shelf.items.single, '3');
      await shelf.refresh(fixture);
      expect(shelf.items.single.feed!.fresh, 0);
      fixture.response = xml([]);
      await expectLater(shelf.refresh(fixture), throwsFormatException);
      final restored = Shelf(db);
      await restored.reload();
      expect(restored.items.single.feed!.episodes.length, 3);
      await restored.remove(restored.items.single);
      fixture.response = xml([4]);
      await restored.refresh(fixture);
      expect(restored.items, isEmpty);
    },
  );
  if (Platform.environment['DREAMLIB_SAMPLE'] != null) {
    test('Actual WEBTOON RSS snapshot', () {
      final feed = source.parse(
        File(Platform.environment['DREAMLIB_SAMPLE']!).readAsStringSync(),
      );
      expect(feed.title, 'WEBTOON Now');
      expect(feed.episodes, isNotEmpty);
    });
  }
}
