import 'package:dreamlib/android_updates.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/main.dart';
import 'package:dreamlib/shelf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;

void main() {
  test(
    'Existing Android schedule and notification preferences survive upgrades',
    () {
      expect(job, 'dreamlib.rss');
      expect(backgroundKey, 'rss.background');
      expect(alertsKey, 'rss.alerts');
      expect(period, const Duration(hours: 6));
    },
  );

  test(
    'Legacy feed rows stay untouched but no longer appear as books',
    () async {
      final db = await memory.databaseFactoryMemory.openDatabase('legacy');
      addTearDown(db.close);
      final shelf = Shelf(db);
      final old = shelf.store.record('webtoon:en:original:42');
      await old.put(db, {
        'feed': {'title': 'Old feed'},
        'time': 100,
      });
      await shelf.add(
        'Книга',
        link: Uri.parse('https://remanga.org/manga/one/main'),
      );
      final book = shelf.items.single;
      await shelf.status(book, 'Читаю');
      expect(shelf.items.single.status, 'Читаю');
      expect((await old.get(db))?['feed'], {'title': 'Old feed'});
      expect(shelf.items.single.title, 'Книга');
    },
  );

  testWidgets('No demo resume card, RSS options or examples after upgrading', (
    t,
  ) async {
    final db = (await t.runAsync(
      () => memory.databaseFactoryMemory.openDatabase('upgrade'),
    ))!;
    addTearDown(db.close);
    final history = History((_, _) async {})
      ..last = '1'
      ..positions['1'] = 1;
    await t.pumpWidget(DreamLib(history, shelf: Shelf(db)));
    await t.pumpAndSettle();
    expect(find.text('Открыть каталог'), findsOneWidget);
    expect(find.text('Продолжить чтение'), findsNothing);
    expect(find.text('Море огней'), findsNothing);
    await t.tap(find.byTooltip('Добавить книгу'));
    await t.pumpAndSettle();
    expect(find.textContaining('WEBTOON'), findsNothing);
    await t.tap(find.text('По ссылке'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextFormField),
      'https://www.webtoons.com/en/story/list?title_no=42',
    );
    await t.pumpAndSettle();
    expect(find.text('Следить за выпусками'), findsNothing);
    expect(find.textContaining('RSS'), findsNothing);
    await t.tap(find.text('Отмена'));
    await t.pumpAndSettle();
    await t.tap(find.text('Аниме').first);
    await t.pumpAndSettle();
    expect(find.text('Пример'), findsNothing);
    await t.tap(find.text('Обновления').first);
    await t.pumpAndSettle();
    expect(find.textContaining('WEBTOON'), findsNothing);
    expect(find.text('Подписок пока нет'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
