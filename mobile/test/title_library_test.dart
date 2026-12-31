import 'dart:io';

import 'package:dreamlib/library.dart';
import 'package:dreamlib/main.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:material_ui/material_ui.dart';

void main() {
  TitleSource source(int n) => TitleSource.match(
    Uri.parse('https://mangalib.me/ru/123--sea/read/v1/c$n'),
  )!;
  const info = TitleInfo(
    'Книга',
    'Описание без интернета',
    ['Драма'],
    [],
    null,
    null,
  );

  test('Merge chapters into an old bookmark, preserving alias, status and offline cache', () async {
    final db = await memory.databaseFactoryMemory.openDatabase('legacy-title');
    addTearDown(db.close);
    final shelf = Shelf(db);
    await shelf.add('Мой тайтл', link: source(1).original);
    await shelf.status(shelf.items.single, 'Читаю');
    final bytes = unpack(File('../demo/1.cbz').readAsBytesSync()).first.content;
    await shelf.saveTitle(source(2), info: info, cover: bytes);
    await shelf.saveTitle(source(2));
    final restored = Shelf(db);
    await restored.reload();
    final item = restored.items.single;
    expect(item.chapters, [source(1).original, source(2).original]);
    expect(item.status, 'Читаю');
    expect(item.title, 'Мой тайтл');
    expect(item.matches('драма'), isTrue);
    expect(item.cover, bytes);
    expect(item.info!.name, 'Книга');
    await restored.remove(item);
    await restored.saveTitle(source(2), info: info, refreshId: item.id);
    expect(restored.items, isEmpty);
  });

  test('Recover the real title after a failed first import', () async {
    final db = await memory.databaseFactoryMemory.openDatabase('no-network');
    addTearDown(db.close);
    final shelf = Shelf(db);
    final cached = (await shelf.saveTitle(source(1)))!;
    expect(cached.chapters, [source(1).original]);
    await shelf.saveTitle(cached.source!, info: info, refreshId: cached.id);
    expect(shelf.items.single.title, info.name);
  });

  testWidgets(
    'Switch library layout and open a cached card on phone and tablet',
    (tester) async {
      final shelf = (await tester.runAsync(() async {
        final db = await memory.databaseFactoryMemory.openDatabase('grid');
        final shelf = Shelf(db);
        await shelf.saveTitle(source(1), info: info);
        return shelf;
      }))!;
      addTearDown(shelf.db.close);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(DreamLib(History((_, _) async {}), shelf: shelf));
      expect(find.byType(SliverGrid), findsOneWidget);
      await tester.tap(find.text('Книга'));
      await tester.pumpAndSettle();
      expect(find.text('Описание без интернета'), findsOneWidget);
      expect(find.text('Том 1 · Глава 1'), findsOneWidget);
      tester.view.physicalSize = const Size(820, 1180);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Открыть на сайте'));
      await tester.pumpAndSettle();
      expect(find.text('Страница произведения'), findsOneWidget);
      expect(find.text('Главы на MangaLib'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Показать списком'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsNothing);
      expect(find.text('Книга'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
