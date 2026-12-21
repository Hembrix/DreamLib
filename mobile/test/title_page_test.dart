import 'package:dreamlib/library.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:dreamlib/title_page.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;

void main() {
  testWidgets('Long title details expand and collapse on a narrow phone', (
    tester,
  ) async {
    final db = (await tester.runAsync(
      () => memory.databaseFactoryMemory.openDatabase('title-details'),
    ))!;
    addTearDown(db.close);
    final description = 'Солнце скрылось за горизонтом. ' * 25;
    final shelf = Shelf(db)
      ..items = [
        Item(
          'series',
          'Гениальный тренер боевых искусств',
          link: Uri.parse('https://mangalib.me/ru/manga/41--test'),
          info: TitleInfo(
            'Ещё одно название',
            description,
            ['Приключения', 'Спорт', 'Школа', 'Драма', 'Комедия'],
            [],
            null,
            null,
          ),
        ),
      ];
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: dreamTheme(),
        home: TitlePage(shelf, 'series', History((_, _) async {})),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Hero>(find.byType(Hero)).tag, 'cover/series');
    await tester.tap(find.text('В планах'));
    await tester.pumpAndSettle();
    expect(find.text('Прочитано'), findsOneWidget);
    await tester.tap(find.text('В планах').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('+1'));
    await tester.tap(find.text('+1'));
    await tester.pumpAndSettle();
    expect(find.text('Комедия'), findsOneWidget);
    await tester.ensureVisible(find.text('Полное описание'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Полное описание'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(description)).maxLines, isNull);
    await tester.ensureVisible(find.text('Свернуть').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Свернуть').last);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(description)).maxLines, 5);
  });
}
