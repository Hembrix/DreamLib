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
              child: Books(shelf, History((_, _) async {})),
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
                        'Обновления',
                        'Загрузки',
                      ].contains(w.data),
                ),
              );
        expect(tabs, findsNWidgets(4));
        await tap(find.text('Аниме'));
        expect(find.text('Первое аниме'), findsOneWidget);
        expect(find.text(first), findsNothing);
        await tap(find.text('Книги'));
        await tap(tabs.at(1));
        expect(find.text('Вставить ссылку'), findsOneWidget);
        expect(find.text('MangaLib'), findsOneWidget);
        await tap(find.text('Аниме'));
        expect(find.text('Новые серии'), findsOneWidget);
        await tap(tabs.at(3));
        expect(find.text('Очередь · 0'), findsOneWidget);
        expect(find.text('На устройстве'), findsOneWidget);
        await tap(tabs.first);
        expect(find.text('Первое аниме'), findsOneWidget);
        await tap(find.text('Книги'));
        expect(find.text(first), findsOneWidget);

        if (size.width < 600) await tap(find.byTooltip('Выбрать полку'));
        await tap(
          size.width < 600
              ? find.widgetWithText(CheckedPopupMenuItem<String>, 'В планах')
              : find.text('В планах').first,
        );
        expect(find.text(second), findsOneWidget);
        expect(find.text(first), findsNothing);
        if (size.width < 600) await tap(find.byTooltip('Выбрать полку'));
        await tap(
          size.width < 600
              ? find.widgetWithText(CheckedPopupMenuItem<String>, 'Все')
              : find.text('Все'),
        );
        expect(find.text(first), findsOneWidget);
        await tap(find.byTooltip('Поиск'));
        await tester.enterText(find.byType(TextField), 'ОГНИ');
        await tester.pumpAndSettle();
        expect(find.text(first), findsOneWidget);
        expect(find.text(second), findsNothing);
        await tap(find.byTooltip('Очистить поиск'));
        expect(find.text(second), findsOneWidget);
        await tap(find.byTooltip('Закрыть поиск'));
        expect(find.byType(TextField), findsNothing);
        expect(find.text(second), findsOneWidget);
        await tap(find.byTooltip('Поиск'));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);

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
