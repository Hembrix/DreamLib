import 'package:dreamlib/books.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(820, 1180),
    const Size(1180, 820),
  ]) {
    for (final reduced in [false, true]) {
      testWidgets('Library at ${size.width} dp, reduced motion $reduced', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final db = (await tester.runAsync(
          () => memory.databaseFactoryMemory.openDatabase(
            'ui-${size.width}-$reduced',
          ),
        ))!;
        addTearDown(db.close);
        const first = 'Вечерние огни большого города';
        const second = 'Север';
        final shelf = Shelf(
          db,
        )..items = const [Item('a', first, status: 'Читаю'), Item('b', second)];
        await tester.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            home: MediaQuery(
              data: MediaQueryData(size: size, disableAnimations: reduced),
              child: Books(
                shelf,
                History((_, _) async {}),
                const SizedBox(),
                const [],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder target) async {
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        expect(find.byType(SliverGrid), findsOneWidget);
        await tap(find.byTooltip('Показать списком'));
        expect(find.byType(SliverGrid), findsNothing);
        expect(
          tester.getTopLeft(find.text(second)).dy,
          greaterThan(tester.getTopLeft(find.text(first)).dy),
        );
        await tap(find.byTooltip('Показать обложки'));
        expect(find.byType(SliverGrid), findsOneWidget);

        final tabs = size.width < 600
            ? find.byType(NavigationDestination)
            : find.descendant(
                of: find.byType(NavigationRail),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Text &&
                      const [
                        'Библиотека',
                        'Каталог',
                        'Аниме',
                        'Обновления',
                        'Загрузки',
                      ].contains(w.data),
                ),
              );
        expect(tabs, findsNWidgets(5));
        await tap(tabs.at(1));
        expect(find.text('Вставить ссылку'), findsOneWidget);
        expect(find.text('MangaLib'), findsOneWidget);
        await tap(tabs.at(2));
        expect(find.text('Новые серии'), findsOneWidget);
        await tap(tabs.at(4));
        expect(find.text('Очередь · 0'), findsOneWidget);
        expect(find.text('На устройстве'), findsOneWidget);
        await tap(tabs.first);
        expect(find.text(first), findsOneWidget);

        await tap(find.text('В планах').first);
        expect(find.text(second), findsOneWidget);
        expect(find.text(first), findsNothing);
        await tap(find.text('Все'));
        await tap(find.byTooltip('Поиск'));
        await tester.enterText(find.byType(TextField), 'ОГНИ');
        await tester.pumpAndSettle();
        expect(find.text(first), findsOneWidget);
        expect(find.text(second), findsNothing);
        await tap(find.byTooltip('Поиск'));
        expect(find.byType(TextField), findsNothing);
        expect(find.text(second), findsOneWidget);

        await tap(find.byTooltip('Добавить книгу'));
        expect(find.text('С устройства'), findsOneWidget);
        await tap(find.text('По ссылке'));
        expect(find.text('Ссылка на книгу'), findsOneWidget);
        await tap(find.text('Отмена'));
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
