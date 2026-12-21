import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dreamlib/download.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final rem = Online(
    TitleSource.match(
      Uri.parse(
        'https://remanga.org/manga/%3C17.06.2026%3Egenius-mushroom-trainer/main',
      ),
    )!,
  );
  final ml = Online(
    TitleSource.match(
      Uri.parse('https://mangalib.me/ru/manga/2706--oemojisangjuui'),
    )!,
  );
  test('ReManga verifies branch and denies locked chapters', () async {
    const list =
        '{"content":[{"id":1,"tome":1,"chapter":"3.5","is_paid":true}],"props":{"branch_id":99,"page":1}}';
    final row = rem.parseList(list, '99', 1).single;
    expect(row.locked, isTrue);
    expect(row.label, 'Том 1 · Глава 3.5');
    expect(() => rem.parseList(list, '98', 1), throwsFormatException);
    expect(() => rem.parseList(list, '99', 2), throwsFormatException);
    await expectLater(rem.pages(row), throwsFormatException);
  });
  test('MangaLib keeps alternative translations and rejects mismatched pages', () {
    const list =
        '{"data":[{"volume":"1","number":"1","branches":[{"id":10,"branch_id":null,"expired_type":0},{"id":11,"branch_id":42,"expired_type":0}]}]}';
    final rows = ml.parseList(list, '0', 1);
    expect(rows.map((r) => r.branch), ['0', '42']);
    const body =
        '{"data":{"id":10,"manga_id":2706,"branch_id":null,"expired_type":0,"volume":"1","number":"1","pages":[{"url":"//manga/series/chapters/10/1.jpg","chapter_id":10,"external":0,"chunks":0,"width":200,"height":1200}]}}';
    expect(ml.parsePages(body, rows.first).single.url.host, 'img3.cdnlibs.org');
    expect(() => ml.parsePages(body, rows.last), throwsFormatException);
    expect(
      () => ml.parsePages(
        body.replaceFirst('//manga/', 'https://invalid.example/'),
        rows.first,
      ),
      throwsFormatException,
    );
    expect(
      () => ml.parsePages(body.replaceFirst('1200', '999999'), rows.first),
      throwsFormatException,
    );
  });
  test(
    'Sequential download resumes the first missing page and reopens offline',
    () async {
      final folder = await Directory.systemTemp.createTemp('dreamlib_sequence');
      addTearDown(() => folder.delete(recursive: true));
      final pages = List.generate(
        4,
        (i) => PageSpec(Uri.https('example.org', '/${i + 1}'), 200, 300),
      );
      final seen = <int>[];
      Future<Uint8List> fetch(PageSpec p, String origin) async {
        final n = int.parse(p.url.pathSegments.last);
        seen.add(n);
        if (seen.length == 3) throw const SocketException('offline');
        return Uint8List.fromList([n]);
      }

      final first = Transfer(folder, pages, '', load: fetch);
      await first.start();
      expect(seen, [1, 2, 3]);
      expect(first.ready, 2);
      expect(first.failed, isTrue);
      expect(await Transfer.saved(folder), isNull);
      final second = Transfer(folder, pages, '', load: fetch);
      await second.restore();
      expect(second.ready, 2);
      await second.start();
      expect(seen, [1, 2, 3, 3, 4]);
      final saved = await Transfer.saved(folder);
      expect(saved!.complete, isTrue);
      expect(await saved.page(3).readAsBytes(), [4]);
      await saved.page(0).delete();
      expect(await Transfer.saved(folder), isNull);
    },
  );
  test('Pause finishes current page and never starts the next one', () async {
    final folder = await Directory.systemTemp.createTemp('dreamlib_pause');
    addTearDown(() => folder.delete(recursive: true));
    late Transfer job;
    job = Transfer(
      folder,
      List.generate(
        2,
        (i) => PageSpec(Uri.https('example.org', '/$i'), 12, 22),
      ),
      '',
      load: (p, _) async {
        if (p.url.path == '/0') job.pause();
        return Uint8List.fromList([1]);
      },
    );
    await job.start();
    expect(job.ready, 1);
    expect(job.complete, isFalse);
    await job.start();
    expect(job.complete, isTrue);
  });

  if (const bool.fromEnvironment('LIVE_CHAPTERS')) {
    for (final api in [rem, ml]) {
      test('Public chapter list and first free page on ${api.source.site}', () async {
        final branch = api.source.remanga ? '68268' : '0';
        final rows = await api.chapters(branch);
        expect(rows.length, greaterThan(100));
        expect(rows.first.number, '1');
        final pages = await api.pages(rows.first);
        stdout.writeln(
          '${api.source.site}: ${rows.length} chapters, ${pages.length} pages',
        );
        final bytes = await pageBytes(pages.first, api.source.page.origin);
        expect(bytes.length, greaterThan(1000));
        if (!api.source.remanga) {
          final extra = await api.pages(
            rows.firstWhere((row) => row.number == '3'),
          );
          final data = await pageBytes(extra.first, api.source.page.origin);
          final buffer = await ui.ImmutableBuffer.fromUint8List(data);
          final image = await ui.ImageDescriptor.encoded(buffer);
          expect(
            image.height / image.width,
            closeTo(extra.first.height / extra.first.width, .05),
          );
          image.dispose();
          buffer.dispose();
        }
      }, timeout: const Timeout(Duration(minutes: 3)));
    }
  }
}
