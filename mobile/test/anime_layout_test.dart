import 'dart:io';

import 'package:dreamlib/anime_library.dart';
import 'package:dreamlib/anime_models.dart';
import 'package:dreamlib/anime_screen.dart';
import 'package:dreamlib/anime_updates.dart';
import 'package:dreamlib/anime_watch.dart';
import 'package:dreamlib/books.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/main.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;

import 'dream_cast_test.dart' show DreamFixture, dreamFixture;

class _Shelf extends Shelf {
  final AnimeLibrary _library;
  @override
  AnimeLibrary get anime => _library;
  _Shelf(super.db, this._library);
}

class _LocalPlayer extends DreamPlayer {
  const _LocalPlayer();
  @override
  Future<Map<String, Viewing>> progress(Iterable<String> ids) async => {};
}

class _Watches extends Fake implements AnimeWatch {
  final entries = <String, AnimeWatchState>{};
  @override
  Future<Map<String, AnimeWatchState>> rows() async => Map.of(entries);
  @override
  Future<int> update(AnimeRelease release, {int? id, int? request}) async => 0;
  @override
  Future<void> follow(AnimeRelease initial) async {
    entries[initial.info.key] = AnimeWatchState(
      initial,
      DateTime.utc(2026),
      false,
      {},
    );
  }

  @override
  Future<AnimeRelease?> unfollow(String series) async =>
      entries.remove(series)?.release;
  @override
  Future<void> dismiss(String series, Iterable<String> episodes) async {
    entries[series]!.fresh.removeAll(episodes);
  }
}

// Test Cyrillic text at actual Android glyph widths when the Flutter SDK font
// cache is available. The project does not ship a copy of the test font.
Future<void> _loadFonts() async {
  final sdk = Platform.environment['FLUTTER_ROOT'];
  final folder = sdk == null
      ? Uri.file(Platform.resolvedExecutable).resolve('../../material_fonts/')
      : Directory('$sdk/bin/cache/artifacts/material_fonts').uri;
  for (final entry in {
    'Roboto': [
      'roboto-regular.ttf',
      'roboto-medium.ttf',
      'roboto-bold.ttf',
      'roboto-black.ttf',
    ],
    'MaterialIcons': ['materialicons-regular.otf'],
  }.entries) {
    final loader = FontLoader(entry.key);
    for (final name in entry.value) {
      final file = File.fromUri(folder.resolve(name));
      if (await file.exists()) {
        loader.addFont(
          file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      }
    }
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  for (final size in [
    const Size(320, 680),
    const Size(400, 820),
    const Size(820, 1100),
  ]) {
    testWidgets(
      'Real app catalog, schedule, navigation and back at ${size.width} dp',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final db = (await t.runAsync(
          () =>
              memory.databaseFactoryMemory.openDatabase('layout-${size.width}'),
        ))!;
        addTearDown(db.close);
        final cast = DreamFixture();
        final library = AnimeLibrary(db, dream: cast, watch: _Watches());
        final shelf = _Shelf(db, library)
          ..items = const [Item('book', 'Пример')];
        await t.pumpWidget(DreamLib(History((_, _) async {}), shelf: shelf));
        await t.pumpAndSettle();
        final tab = size.width < 600
            ? find.byType(NavigationDestination).at(1)
            : find.text('Каталог').first;
        await t.tap(tab);
        await t.pumpAndSettle();
        await t.tap(find.text('Вставить ссылку'));
        await t.pumpAndSettle();
        await t.enterText(
          find.byType(TextFormField),
          'https://dreamerscast.com/',
        );
        await t.pumpAndSettle();
        expect(find.text('Ссылка на аниме'), findsOneWidget);
        await t.tap(find.text('Открыть'));
        await t.pumpAndSettle();
        expect(cast.forms.single['pageNumber'], '1');
        expect(find.text('Каталог Dream Cast'), findsOneWidget);
        expect(library.items, isEmpty);
        expect(find.byType(AnimeScreen), findsOneWidget);
        Future<void> switchTabs() async {
          for (final n in [0, 1]) {
            final destination = size.width < 600
                ? find.byType(NavigationDestination).at(n)
                : find.descendant(
                    of: find.byType(NavigationRail),
                    matching: find.text(n == 0 ? 'Библиотека' : 'Каталог'),
                  );
            await t.tap(destination);
            await t.pumpAndSettle();
          }
        }

        await t.enterText(find.byType(TextField), 'Пример');
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
        final requests = cast.requests.length;
        await switchTabs();
        expect(cast.requests.length, requests);
        expect(
          t.widget<TextField>(find.byType(TextField)).controller!.text,
          'Пример',
        );
        expect(find.textContaining('Результаты'), findsOneWidget);
        await t.tap(find.text('Расписание'));
        await t.pumpAndSettle();
        await t.tap(find.text('Пн'));
        await t.pumpAndSettle();
        final scheduleRequests = cast.requests.length;
        await switchTabs();
        expect(cast.requests.length, scheduleRequests);
        expect(find.text('Понедельник'), findsOneWidget);
        expect(find.text('Сериал'), findsOneWidget);
        expect(
          t.getCenter(find.text('Пн')).dy,
          t.getCenter(find.text('Вс')).dy,
        );
        expect(t.getRect(find.text('Вс')).right, lessThan(size.width));
        if (size.width >= 600) {
          final rail = t.widget<NavigationRail>(find.byType(NavigationRail));
          expect(rail.selectedLabelTextStyle!.fontFamily, 'Roboto');
          expect(rail.unselectedLabelTextStyle!.fontFamily, 'Roboto');
        }
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(find.text('Первое аниме'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('Long release titles reflow on a narrow phone with larger fonts', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 720);
    addTearDown(t.view.reset);
    final db = (await t.runAsync(
      () => memory.databaseFactoryMemory.openDatabase('detail-long'),
    ))!;
    addTearDown(db.close);
    const title =
        'Путешествие исследователя по далёким мирам и долгожданное возвращение домой';
    final data = await DreamFixture(
      dreamFixture().replaceFirst('Пример &amp; &#x42F;', title),
    ).release('34-demo');
    final lib = AnimeLibrary(
      db,
      dream: DreamFixture(),
      watch: _Watches(),
      player: const _LocalPlayer(),
    );
    await t.runAsync(() => lib.save(data));
    await t.pumpWidget(
      MaterialApp(
        theme: dreamTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 720),
            textScaler: TextScaler.linear(1.6),
          ),
          child: AnimeDetail(lib, data),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.text(title)).maxLines, isNull);
    expect(t.getRect(find.text(title)).left, lessThan(24));
    expect(
      t.getRect(find.text(title)).bottom,
      lessThanOrEqualTo(t.getRect(find.text('Demo')).top),
    );
    final bell = find.byTooltip('Следить за сериями');
    await t.ensureVisible(bell);
    await t.pumpAndSettle();
    await t.tap(bell);
    await t.pumpAndSettle();
    expect(lib.subscriptions.keys, ['dc:34']);
    expect(lib.fresh, 0);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Anime update opens the correct series, and dismissal keeps viewing history untouched',
    (t) async {
      final db = (await t.runAsync(
        () => memory.databaseFactoryMemory.openDatabase('updates-layout'),
      ))!;
      addTearDown(db.close);
      final watch = _Watches();
      final library = AnimeLibrary(db, dream: DreamFixture(), watch: watch);
      final data = await DreamFixture().release('34-demo');
      await t.runAsync(() async {
        await library.follow(data);
        watch.entries['dc:34']!.fresh.add('ep-2');
        await library.reload();
      });
      await t.pumpWidget(
        MaterialApp(
          theme: dreamTheme(),
          home: Scaffold(body: ListView(children: [AnimeUpdates(library)])),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Серия 2'));
      await t.pumpAndSettle();
      expect(find.text('Смотреть · Серия 2'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(library.fresh, 1);
      await t.tap(find.byTooltip('Убрать из новых · Серия 2'));
      await t.pumpAndSettle();
      expect(library.fresh, 0);
      expect(library.watched(data), 0);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Release and schedule URLs show source-specific actions', (
    t,
  ) async {
    for (final (link, label) in [
      ('https://dreamerscast.com/home/schedule', 'Открыть'),
      ('https://dreamerscast.com/home/release/34-demo', 'Добавить'),
      ('https://aniliberty.top/anime/releases/my-demo', 'Добавить'),
    ]) {
      await t.pumpWidget(
        MaterialApp(
          theme: dreamTheme(),
          home: Scaffold(body: LinkDialog(link, key: ValueKey(link))),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(find.text('Ссылка на аниме'), findsOneWidget);
    }
  });
}
