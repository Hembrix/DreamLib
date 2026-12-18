import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dreamlib/shelf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  test('Demo CBZ has six PNG pages in numeric order', () {
    final pages = unpack(File('../demo/1.cbz').readAsBytesSync());
    expect(pages.length, 6);
    expect(pages.first.content.take(4), [137, 80, 78, 71]);
    expect(orderKey('2.jpg').compareTo(orderKey('10.jpg')), lessThan(0));
  });
  test('Rejects an unsafe path or empty archive', () {
    for (final name in ['../page.jpg', 'readme.txt']) {
      final archive = Archive()..addFile(ArchiveFile.bytes(name, Uint8List(5)));
      expect(
        () => unpack(Uint8List.fromList(ZipEncoder().encode(archive))),
        throwsFormatException,
      );
    }
  });
  test('Accepts only HTTPS links without credentials', () {
    expect(parseLink('https://mangalib.me/ru').host, 'mangalib.me');
    for (final value in [
      'https://x@y.org',
      'file:///book',
      'javascript:alert(1)',
      'http://remanga.org',
    ]) {
      expect(() => parseLink(value), throwsFormatException);
    }
  });
  test(
    'Shelf retains archive, status and link across reloads without duplicates',
    () async {
      final db = await databaseFactoryMemory.openDatabase('books');
      addTearDown(db.close);
      final shelf = Shelf(db);
      final bytes = File('../demo/2.cbz').readAsBytesSync();
      expect(await shelf.add('Море', bytes: bytes, count: 6), isTrue);
      expect(await shelf.add('Копия', bytes: bytes, count: 6), isFalse);
      await shelf.status(shelf.items.single, 'Читаю');
      await shelf.add('Манга', link: parseLink('https://remanga.org/'));
      final restored = Shelf(db);
      await restored.reload();
      expect(restored.items.length, 2);
      final book = restored.items.singleWhere((i) => i.matches('МОРЕ'));
      expect(book.status, 'Читаю');
      expect(unpack(book.bytes!).length, 6);
      await restored.remove(book);
      expect(restored.items.single.matches('remanga'), isTrue);
    },
  );
}
