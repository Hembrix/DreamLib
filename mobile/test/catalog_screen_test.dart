import 'package:dreamlib/books.dart';
import 'package:dreamlib/catalog_screen.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/manga_catalog.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;

class _Api extends MangaApi {
  final queries = <CatalogQuery>[];
  final pages = <int>[];
  bool fail = false;

  @override
  Future<CatalogPage> fetch(
    CatalogQuery query,
    int page, {
    String? seed,
  }) async {
    queries.add(query);
    pages.add(page);
    if (fail) throw const FormatException();
    if (query.text == 'пусто') return const CatalogPage([]);
    return CatalogPage(
      List.generate(18, (i) {
        final n = (page - 1) * 18 + i + 1;
        final rem = query.site == MangaSite.remanga;
        final url = Uri.https(
          query.site.host,
          rem ? '/manga/story-$n/main' : '/ru/manga/$n--story',
        );
        return CatalogTitle(
          TitleSource.match(url)!,
          i == 1
              ? 'Очень длинное название произведения для проверки ширины столбцов'
              : '${rem ? "Горы" : "Море"} $n',
          type: rem ? 'Манхва' : 'Манга',
          year: '2023',
          status: 'Завершён',
          rating: 9.6,
        );
      }),
      more: page < 2,
      seed: 'abc',
    );
  }

  @override
  Future<CatalogOptions> options(MangaSite site) async => const CatalogOptions(
    [(id: 1, label: 'Манга'), (id: 2, label: 'Манхва')],
    [(id: 1, label: 'Онгоинг'), (id: 2, label: 'Завершён')],
    [
      (id: 8, label: 'Приключения'),
      (id: 9, label: 'Драма'),
      (id: 10, label: 'Комедия'),
    ],
  );
  @override
  Future<TitleInfo> details(CatalogTitle book) async => TitleInfo(
    book.title,
    'Описание произведения',
    ['Драма'],
    const [],
    null,
    null,
  );
}

class _MoreGenres extends _Api {
  @override
  Future<CatalogOptions> options(MangaSite site) async {
    final data = await super.options(site);
    return CatalogOptions(data.types, data.statuses, [
      ...data.genres,
      for (int i = 20; i < 40; i++) (id: i, label: 'Жанр $i'),
    ]);
  }
}

Future<Shelf> _open(
  WidgetTester t,
  _Api api,
  Size size, {
  double factor = 1,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final db = (await t.runAsync(
    () => memory.databaseFactoryMemory.openDatabase(
      'catalog-${size.width}-${size.height}-$factor-${api.hashCode}',
    ),
  ))!;
  addTearDown(db.close);
  final shelf = Shelf(db);
  await t.pumpWidget(
    MaterialApp(
      theme: dreamTheme(),
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(factor)),
        child: Books(shelf, History((_, _) async {}), mangaApi: api),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(
    size.width < 600
        ? find.byType(NavigationDestination).at(1)
        : find.text('Каталог').first,
  );
  await t.pumpAndSettle();
  return shelf;
}

Future<void> _tap(WidgetTester t, Finder target) async {
  if (target.first.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(
      t.element(target.first),
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    await t.pumpAndSettle();
  }
  await t.tap(target.first);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

void main() {
  testWidgets('Genre search keeps selected filters across different queries', (
    t,
  ) async {
    final api = _MoreGenres();
    await _open(t, api, const Size(390, 844));
    await _tap(t, find.byTooltip('Фильтры каталога'));
    final input = find.byType(TextField).last;
    await t.ensureVisible(input);
    await t.enterText(input, 'дРа');
    await t.pumpAndSettle();
    await _tap(t, find.text('Драма'));
    await t.enterText(input, 'нет такого жанра');
    await t.pumpAndSettle();
    expect(find.text('Жанр не найден'), findsOneWidget);
    await t.enterText(input, 'жанр 37');
    await t.pumpAndSettle();
    await _tap(t, find.text('Жанр 37'));
    await _tap(t, find.byTooltip('Очистить поиск жанров'));
    await _tap(t, find.text('Применить фильтры'));
    expect(api.queries.last.filter.genres.map((g) => g.id), [9, 37]);
    await _tap(t, find.byTooltip('Фильтры каталога'));
    await _tap(t, find.text('Сбросить'));
    await _tap(t, find.text('Применить фильтры'));
    expect(api.queries.last.filter.count, 0);
    await t.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(320, 680),
    const Size(390, 844),
    const Size(820, 1100),
    const Size(1024, 580),
  ]) {
    testWidgets(
      'Catalog preview, switch, search and filter controls at $size',
      (t) async {
        final api = _Api();
        final shelf = await _open(
          t,
          api,
          size,
          factor: size.width == 320 ? 1.35 : 1,
        );
        expect(find.byType(CatalogScreen), findsOneWidget);
        expect(find.text('Горы 1'), findsOneWidget);
        await _tap(t, find.text('Горы 1'));
        expect(find.text('В библиотеку'), findsOneWidget);
        expect(find.text('Читать главы'), findsOneWidget);
        if (find.text('Описание произведения').evaluate().isEmpty) {
          await t.drag(find.byType(ListView), const Offset(0, -450));
          await t.pumpAndSettle();
        }
        expect(find.text('Описание произведения'), findsOneWidget);
        expect(shelf.items, isEmpty);
        await t.pageBack();
        await t.pumpAndSettle();
        t
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!
            .jumpTo(0);
        await t.pumpAndSettle();
        expect(shelf.items, isEmpty);
        await t.enterText(find.byType(TextField), 'День');
        await t.pump(const Duration(milliseconds: 220));
        expect(api.queries.length, 1);
        await t.enterText(find.byType(TextField), 'День и ночь');
        await t.pump(const Duration(milliseconds: 460));
        await t.pumpAndSettle();
        expect(api.queries.last.text, 'День и ночь');
        await _tap(t, find.text('MangaLib'));
        expect(api.queries.last.text, 'День и ночь');
        expect(find.text('Море 1'), findsOneWidget);
        await _tap(t, find.byTooltip('Очистить поиск'));
        await _tap(t, find.text('Новинки'));
        expect(api.queries.last.order, MangaOrder.recent);
        await _tap(t, find.byTooltip('Фильтры каталога'));
        await t.enterText(find.byType(TextField).at(1), '2025');
        await t.enterText(find.byType(TextField).at(2), '2022');
        await _tap(t, find.text('Применить фильтры'));
        expect(find.text('Начальный год позже конечного'), findsOneWidget);
        await t.enterText(find.byType(TextField).at(1), '2020');
        await _tap(t, find.text('Манхва'));
        await _tap(t, find.text('Онгоинг'));
        await _tap(t, find.text('Драма'));
        await _tap(t, find.text('Применить фильтры'));
        expect(api.queries.last.filter.count, 4);
        expect(api.queries.last.filter.fromYear, 2020);
        expect(api.queries.last.filter.toYear, 2022);
        expect(api.queries.last.filter.genres.single.id, 9);
        expect(api.queries.last.filter.type!.id, 2);
        await _tap(t, find.byTooltip('Сбросить фильтры'));
        expect(api.queries.last.filter.count, 0);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'Scroll loads one more page and the back button returns to the list',
    (t) async {
      final api = _Api();
      await _open(t, api, const Size(360, 780));
      final list = find.descendant(
        of: find.byType(CatalogScreen),
        matching: find.byType(CustomScrollView),
      );
      for (var i = 0; i < 8 && api.pages.length == 1; i++) {
        await t.drag(list, const Offset(0, -510));
        await t.pumpAndSettle();
      }
      expect(api.pages, [1, 2]);
      final pos = t.widget<CustomScrollView>(list).controller!.offset;
      expect(pos, greaterThan(680));
      await _tap(t, find.byType(NavigationDestination).at(0));
      await _tap(t, find.text('Открыть каталог'));
      expect(
        t.widget<CustomScrollView>(list).controller!.offset,
        closeTo(pos, 1),
      );
      expect(api.pages, [1, 2]);
      await _tap(t, find.byTooltip('В начало каталога'));
      expect(find.text('Горы 1'), findsOneWidget);
      expect(api.pages, [1, 2]);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Saving the preview creates one book and opens its saved card', (
    t,
  ) async {
    final shelf = await _open(t, _Api(), const Size(390, 844));
    await _tap(t, find.text('Горы 1'));
    await _tap(t, find.text('В библиотеку'));
    expect(shelf.items.single.title, 'Горы 1');
    expect(shelf.items.single.info?.description, 'Описание произведения');
    expect(find.text('В библиотеку'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    await _tap(t, find.text('Горы 1'));
    expect(find.text('В планах'), findsOneWidget);
    expect(find.text('В библиотеку'), findsNothing);
    expect(shelf.items, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Retry and empty search reset remain inside the catalog', (
    t,
  ) async {
    final api = _Api()..fail = true;
    await _open(t, api, const Size(360, 780));
    expect(find.textContaining('Не удалось загрузить каталог'), findsOneWidget);
    api.fail = false;
    await _tap(t, find.text('Повторить'));
    await t.enterText(find.byType(TextField), 'пусто');
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    await _tap(t, find.text('Сбросить поиск и фильтры'));
    expect(find.text('Горы 1'), findsOneWidget);
    expect(find.byTooltip('Открыть ReManga в браузере'), findsOneWidget);
    expect(find.textContaining('Пример'), findsNothing);
    expect(find.textContaining('WEBTOON'), findsNothing);
    await _tap(t, find.text('Вставить ссылку'));
    expect(find.text('Ссылка на книгу'), findsOneWidget);
    await _tap(t, find.text('Отмена'));
    await t.pumpWidget(const SizedBox());
  });
}
