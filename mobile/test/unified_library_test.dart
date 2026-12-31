import 'dart:async';

import 'package:dreamlib/anime_library.dart';
import 'package:dreamlib/anime_models.dart';
import 'package:dreamlib/anime_screen.dart';
import 'package:dreamlib/anime_shelf.dart';
import 'package:dreamlib/main.dart' show DreamLib;
import 'package:dreamlib/global_search.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/media_sources.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/title_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:shared_preferences/shared_preferences.dart';

import 'anilibria_test.dart' show exampleAnime;
import 'discovery_fixture.dart';

Future<void> tap(WidgetTester t, Finder target) async {
  final first = target.first;
  if (first.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(first);
    await t.pumpAndSettle();
  }
  await t.tap(first);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<(TestShelf, History, SearchManga)> app(
  WidgetTester t,
  Size size, {
  Map<String, Object> settings = const {},
  double scale = 1,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues(settings);
  final prefs = await SharedPreferences.getInstance();
  final db = (await t.runAsync(
    () => memory.databaseFactoryMemory.openDatabase('unified-$size'),
  ))!;
  addTearDown(db.close);
  final shelf = TestShelf(db);
  final history = History((_, _) async {})..settings = prefs;
  final api = SearchManga();
  final fromWeb = mangaTitle(MangaSite.remanga, 7);
  shelf.items = [
    Item(fromWeb.key, 'Книга на сайте', link: fromWeb.source.page),
    const Item('archive', 'Книга дома'),
  ];
  final data = AnimeRelease.fromMap(exampleAnime()..remove('poster'));
  final cast = await shelf.cast.release('34-demo');
  shelf.anime.items = {
    data.info.key: SavedAnime(data, null, 2),
    cast.info.key: SavedAnime(cast, null, 1),
  };
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(DreamLib(history, shelf: shelf, mangaApi: api));
  await t.pumpAndSettle();
  return (shelf, history, api);
}

Finder tab(int index) => find.byType(NavigationDestination).at(index);

class _Progress extends AnimeLibrary {
  final history = <String, Viewing>{};
  _Progress(super.db);
  @override
  Viewing? position(String id, String episode) => history[episode];
}

void main() {
  testWidgets(
    'Unavailable sites show only matching saved cards from the correct provider',
    (t) async {
      final (shelf, _, api) = await app(
        t,
        const Size(390, 844),
        settings: {'catalog.anime': 'dreamCast'},
      );
      api.blocked.add(MangaSite.remanga);
      shelf.cast.fail = true;
      await tap(t, tab(1));
      expect(find.text('Из библиотеки · 1'), findsOneWidget);
      expect(find.text('Книга дома'), findsNothing);
      await tap(t, find.text('Книга на сайте'));
      expect(t.widget<TitlePage>(find.byType(TitlePage)).id, 'remanga:book-7');
      await t.pageBack();
      await t.pumpAndSettle();
      expect(api.calls, hasLength(1));
      await tap(t, find.text('Аниме'));
      expect(find.text('Из библиотеки · 1'), findsOneWidget);
      expect(find.text('Пример'), findsNothing);
      final saved = shelf.anime.items['dc:34']!.release;
      await tap(t, find.text(saved.info.title));
      final screen = t.widget<AnimeDetail>(find.byType(AnimeDetail));
      expect(screen.release.info.key, 'dc:34');
      expect(screen.cached, true);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(shelf.cast.calls, hasLength(1));
      await t.enterText(find.byType(TextField), 'Другое название');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.textContaining('Из библиотеки'), findsNothing);
      expect(find.text(saved.info.title), findsNothing);
      shelf.cast.fail = false;
      await tap(t, find.text('Повторить'));
      expect(find.text('Dream Cast · Сериал 34'), findsOneWidget);
      expect(find.textContaining('не вернул данные'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Shared search distinguishes a local fallback from online results',
    (t) async {
      final (_, _, api) = await app(t, const Size(390, 844));
      api.blocked.add(MangaSite.remanga);
      await tap(t, find.byTooltip('Поиск'));
      await t.enterText(find.byType(TextField), 'Книга');
      await t.pumpAndSettle();
      await tap(t, find.text('Искать везде'));
      await tap(t, find.text('Книги'));
      await tap(t, find.text('Найти'));
      expect(find.text('Из библиотеки'), findsOneWidget);
      expect(find.text('Книга на сайте'), findsOneWidget);
      expect(find.text('Книга дома'), findsNothing);
      expect(find.text('MangaLib · Рассказ 1'), findsOneWidget);
      await tap(t, find.text('Книга на сайте'));
      expect(t.widget<TitlePage>(find.byType(TitlePage)).id, 'remanga:book-7');
      await t.pageBack();
      await t.pumpAndSettle();
      api.blocked.clear();
      await tap(t, find.text('Повторить'));
      expect(find.text('Из библиотеки'), findsNothing);
      expect(find.text('ReManga · Рассказ 1'), findsOneWidget);
      expect(
        api.calls.where((entry) => entry.$1 == MangaSite.mangalib),
        hasLength(1),
      );
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Find the same book or anime elsewhere without sending the saved title automatically',
    (t) async {
      final (shelf, _, api) = await app(t, const Size(390, 844));
      await tap(t, find.text('Книга на сайте'));
      await tap(t, find.byTooltip('Найти на других сайтах'));
      expect(find.text('Книга на сайте'), findsOneWidget);
      expect(find.text('MangaLib'), findsOneWidget);
      expect(api.calls, isEmpty);
      await tap(t, find.text('Найти'));
      expect(api.calls.single.$1, MangaSite.mangalib);
      expect(api.calls.single.$2, 'Книга на сайте');
      expect(shelf.api.calls, isEmpty);
      await t.pageBack();
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, find.text('Аниме'));
      await tap(t, find.text('Пример'));
      await tap(t, find.byTooltip('Найти на других сайтах'));
      expect(find.text('Пример'), findsOneWidget);
      expect(shelf.cast.calls, isEmpty);
      await tap(t, find.text('Найти'));
      expect(shelf.cast.calls.single, ('Пример', 1));
      expect(shelf.api.calls, isEmpty);
      expect(shelf.anime.items.keys, containsAll(['34', 'dc:34']));
      expect(api.calls, hasLength(1));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Cross-site search reuses a typed catalog query without an extra submission',
    (t) async {
      final (shelf, _, api) = await app(t, const Size(390, 844));
      await tap(t, tab(1));
      await t.enterText(find.byType(TextField), 'Рассказ');
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      final count = api.calls.length;
      await tap(t, find.text('Искать везде'));
      expect(find.text('Рассказ'), findsOneWidget);
      expect(api.calls, hasLength(count));
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, find.text('Аниме'));
      await t.enterText(find.byType(TextField), 'Название');
      await t.pumpAndSettle();
      await tap(t, find.text('Искать везде'));
      expect(find.text('Название'), findsWidgets);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Название',
      );
      expect(shelf.cast.calls, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Keep the last successful anime feed visible on refresh failure and allow retry',
    (t) async {
      final (shelf, _, _) = await app(
        t,
        const Size(390, 844),
        settings: {'library.media': 'anime', 'catalog.anime': 'dreamCast'},
      );
      await tap(t, tab(1));
      expect(find.text('Dream Cast · Сериал 34'), findsOneWidget);
      shelf.cast.fail = true;
      final refresh = t.state<RefreshIndicatorState>(
        find.byType(RefreshIndicator),
      );
      refresh.show();
      await t.pumpAndSettle();
      expect(find.textContaining('Показан предыдущий список'), findsOneWidget);
      expect(find.text('Dream Cast · Сериал 34'), findsOneWidget);
      shelf.cast.fail = false;
      await tap(t, find.text('Повторить'));
      expect(find.textContaining('Показан предыдущий список'), findsNothing);
      expect(find.text('Dream Cast · Сериал 34'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  test(
    'Status distinguishes released, upcoming and completed episodes',
    () async {
      final db = await memory.databaseFactoryMemory.openDatabase(
        'progress-test',
      );
      addTearDown(db.close);
      final library = _Progress(db);
      final data = AnimeRelease.fromMap(exampleAnime()..remove('poster'));
      expect(viewingStatus(library, data), AnimeStatus.planned);
      final id = data.episodes.first.id;
      library.history[id] = const Viewing(20, 100, 1, false);
      expect(viewingStatus(library, data), AnimeStatus.watching);
      library.history[id] = const Viewing(100, 100, 1, true);
      expect(viewingStatus(library, data), AnimeStatus.watching);
      library.history[data.episodes.last.id] = const Viewing(100, 100, 2, true);
      expect(viewingStatus(library, data), AnimeStatus.waiting);
      final done = AnimeRelease.fromMap(
        exampleAnime()
          ..['episodes_total'] = 2
          ..['is_ongoing'] = false,
      );
      expect(viewingStatus(library, done), AnimeStatus.finished);
      final empty = AnimeRelease.fromMap(exampleAnime()..['episodes'] = []);
      expect(viewingStatus(library, empty), AnimeStatus.planned);
    },
  );

  testWidgets(
    'One library, independent view options and a local search across both shelves',
    (t) async {
      final (shelf, history, api) = await app(t, const Size(390, 844));
      expect(find.byType(NavigationDestination), findsNWidgets(4));
      await tap(t, find.byTooltip('Показать списком'));
      await tap(t, find.byTooltip('Фильтр по источнику'));
      await tap(
        t,
        find.widgetWithText(CheckedPopupMenuItem<String>, 'С устройства'),
      );
      expect(find.text('Книга на сайте'), findsNothing);
      expect(find.text('Книга дома'), findsOneWidget);
      await tap(t, find.text('Аниме'));
      expect(history.settings!.getString('library.media'), 'anime');
      expect(find.byType(AnimeShelf), findsOneWidget);
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('Книга дома'), findsNothing);
      await tap(t, find.byTooltip('Фильтр по источнику'));
      await tap(
        t,
        find.widgetWithText(CheckedPopupMenuItem<String>, 'AniLibria'),
      );
      expect(find.text('Пример'), findsOneWidget);
      await tap(t, find.byTooltip('Все источники'));
      await tap(t, find.byTooltip('Выбрать полку'));
      await tap(t, find.widgetWithText(CheckedPopupMenuItem<String>, 'Смотрю'));
      expect(find.text('На этой полке пока нет аниме'), findsOneWidget);
      await tap(t, find.text('Сбросить фильтры'));
      await tap(t, find.byTooltip('Сортировка'));
      await tap(t, find.text('По названию'));
      expect(history.settings!.getString('library.anime.order'), 'По названию');
      await tap(t, find.byTooltip('Поиск'));
      await t.enterText(find.byType(TextField), 'ДРАМА');
      await t.pumpAndSettle();
      expect(find.text('Пример'), findsOneWidget);
      await tap(t, find.text('Книги'));
      expect(find.text('Ничего не найдено'), findsOneWidget);
      await tap(t, find.byTooltip('Закрыть поиск'));
      expect(find.text('Книга дома'), findsOneWidget);
      expect(find.text('Книга на сайте'), findsNothing);
      expect(find.byTooltip('Показать обложки'), findsOneWidget);
      expect(api.calls, isEmpty);
      expect(shelf.api.calls, isEmpty);
      expect(shelf.cast.calls, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Remembered Anime opens saved titles offline and restores each catalog session',
    (t) async {
      final (shelf, history, api) = await app(
        t,
        const Size(390, 844),
        settings: {
          'library.media': 'anime',
          'catalog.anime': 'dreamCast',
          'catalog.site': 'mangalib',
          'library.anime.grid': false,
        },
      );
      expect(find.byType(AnimeShelf), findsOneWidget);
      expect(find.byType(SliverGrid), findsNothing);
      expect(shelf.cast.calls, isEmpty);
      await tap(t, tab(1));
      expect(shelf.cast.calls, [('', 1)]);
      expect(find.text('Каталог Dream Cast'), findsOneWidget);
      await tap(t, find.text('AniLibria'));
      expect(history.settings!.getString('catalog.anime'), 'libria');
      expect(shelf.api.calls, ['']);
      await tap(t, find.text('Книги'));
      expect(api.calls.first.$1, MangaSite.mangalib);
      await tap(t, find.text('Аниме'));
      expect(shelf.api.calls, hasLength(1));
      await tap(t, find.text('Dream Cast'));
      expect(shelf.cast.calls, hasLength(1));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(AnimeShelf), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('A late search reply cannot overwrite a different anime site', (
    t,
  ) async {
    final (shelf, _, _) = await app(
      t,
      const Size(390, 844),
      settings: {'library.media': 'anime'},
    );
    final wait = Completer<void>();
    shelf.api.delays[''] = wait;
    await t.tap(tab(1));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(shelf.api.calls, ['']);
    await tap(t, find.text('Dream Cast'));
    wait.complete();
    await t.pumpAndSettle();
    expect(find.text('Dream Cast · Сериал 34'), findsOneWidget);
    expect(find.text('AniLibria · Сериал 34'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Only opted-in sites receive search and expanding the selection waits for a new submit',
    (t) async {
      final (shelf, history, api) = await app(t, const Size(390, 844));
      await tap(t, find.byTooltip('Поиск'));
      await t.enterText(find.byType(TextField), 'Сериал');
      await t.pumpAndSettle();
      await tap(t, find.text('Искать везде'));
      await tap(t, find.byTooltip('Сайты для поиска'));
      await tap(t, find.text('Снять все'));
      await tap(t, find.text('aniliberty.top'));
      await tap(t, find.text('Готово · 1'));
      expect(history.settings!.getStringList('catalog.search.sites.v1'), [
        'libria',
      ]);
      expect(find.text('Источники · 1'), findsOneWidget);
      expect(shelf.api.calls, isEmpty);
      await tap(t, find.text('Книги'));
      expect(find.text('Выбрать сайты'), findsOneWidget);
      await tap(t, find.text('Все'));
      await tap(t, find.text('Найти'));
      expect(shelf.api.calls, ['Сериал']);
      expect(api.calls, isEmpty);
      expect(shelf.cast.calls, isEmpty);
      expect(find.text('AniLibria · Сериал 34'), findsOneWidget);
      await tap(t, find.byTooltip('Сайты для поиска'));
      await tap(t, find.text('remanga.org'));
      await tap(t, find.text('Готово · 2'));
      expect(find.text('Источники · 2'), findsOneWidget);
      expect(api.calls, isEmpty);
      expect(shelf.api.calls, hasLength(1));
      await tap(t, find.text('Найти'));
      expect(api.calls.single.$1, MangaSite.remanga);
      expect(shelf.api.calls, hasLength(2));
      expect(shelf.cast.calls, isEmpty);
      await tap(t, find.byTooltip('Сайты для поиска'));
      await tap(t, find.text('aniliberty.top'));
      await tap(t, find.text('Готово · 1'));
      expect(find.text('ReManga · Рассказ 1'), findsOneWidget);
      expect(find.text('AniLibria · Сериал 34'), findsNothing);
      expect(api.calls, hasLength(1));
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Закрыть поиск'));
      await tap(t, find.text('Аниме'));
      expect(find.byType(AnimeShelf), findsOneWidget);
      expect(shelf.anime.items, hasLength(2));
      await tap(t, tab(1));
      expect(shelf.api.calls.last, '');
      expect(find.text('AniLibria · Сериал 34'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final size in [const Size(320, 680), const Size(820, 1040)]) {
    testWidgets(
      'Cross-site search from a local query at $size, partial retry and opening a title',
      (t) async {
        final (shelf, _, api) = await app(
          t,
          size,
          scale: size.width == 320 ? 1.35 : 1,
          settings: {
            'catalog.pinned.v1': <String>['remanga', 'libria'],
          },
        );
        shelf.cast.fail = true;
        await tap(t, find.byTooltip('Поиск'));
        await t.enterText(find.byType(TextField), 'Рассказ');
        await t.pumpAndSettle();
        await tap(
          t,
          find.text('Искать везде').evaluate().isEmpty
              ? find.byTooltip('Искать везде')
              : find.text('Искать везде'),
        );
        expect(find.byType(GlobalSearch), findsOneWidget);
        expect(find.text('Рассказ'), findsOneWidget);
        expect(api.calls, isEmpty);
        await t.enterText(
          find.byType(TextField),
          'https://remanga.org/manga/one/main',
        );
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
        expect(find.textContaining('Для ссылки'), findsOneWidget);
        expect(api.calls, isEmpty);
        await t.enterText(find.byType(TextField), 'Сюжет');
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
        expect(api.calls, hasLength(2));
        expect(shelf.cast.calls, [('Сюжет', 1)]);
        expect(find.text('ReManga · Рассказ 1'), findsOneWidget);
        await tap(t, find.text('ReManga · Рассказ 1'));
        expect(find.byType(TitlePage), findsOneWidget);
        expect(find.text('В библиотеку'), findsOneWidget);
        await t.pageBack();
        await t.pumpAndSettle();
        await tap(t, find.text('AniLibria · Сериал 34'));
        expect(
          t.widget<AnimeDetail>(find.byType(AnimeDetail)).release.info.key,
          '34',
        );
        await t.pageBack();
        await t.pumpAndSettle();
        shelf.cast.fail = false;
        final scroll = find.byType(CustomScrollView).first;
        if (find.text('Повторить').evaluate().isEmpty) {
          await t.drag(scroll, const Offset(0, -510));
          await t.pumpAndSettle();
        }
        await tap(t, find.text('Повторить'));
        expect(shelf.cast.calls, hasLength(2));
        expect(api.calls, hasLength(2));
        expect(find.text('Dream Cast · Сериал 34'), findsOneWidget);
        await t.drag(scroll, const Offset(0, 1200));
        await t.pumpAndSettle();
        await tap(t, find.byTooltip('Только избранные сайты'));
        expect(find.text('MangaLib'), findsNothing);
        expect(find.text('ReManga'), findsOneWidget);
        await tap(t, find.text('Аниме'));
        expect(find.text('ReManga'), findsNothing);
        expect(find.text('AniLibria'), findsOneWidget);
        expect(shelf.api.calls, ['Сюжет']);
        await t.pageBack();
        await t.pumpAndSettle();
        expect(find.text('Рассказ'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
