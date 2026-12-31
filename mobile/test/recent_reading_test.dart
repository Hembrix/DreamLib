import 'dart:io';

import 'package:dreamlib/chapter_list.dart';
import 'package:dreamlib/download.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/reader.dart';
import 'package:dreamlib/recent_reading.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:dreamlib/title_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const first = 'mangalib:7';
const second = 'mangalib:70';
const firstChapter = 'online/$first/12';
const laterChapter = 'online/$first/23';
const otherChapter = 'online/$second/12';

Item title(String id, String label, {String status = 'Читаю'}) => Item(
  id,
  label,
  status: status,
  link: Uri.https('mangalib.me', '/ru/manga/${id.split(':').last}--story'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'Restore each book from the existing progress table and reorder on reread',
    () async {
      SharedPreferences.setMockInitialValues({
        'reader.lastOnline': <String>[firstChapter, '5.5', '20'],
      });
      final prefs = await SharedPreferences.getInstance();
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(db.close);
      await db.execute(
        'CREATE TABLE progress(seq INTEGER PRIMARY KEY AUTOINCREMENT, chapter TEXT UNIQUE, offset REAL NOT NULL)',
      );
      await db.insert('progress', {'chapter': firstChapter, 'offset': 2.375});
      final history = await History.fromDatabase(db, prefs);
      expect(history.resumeFor(first)!.label, 'Глава 5.5 · Стр. 3 из 20');
      await history.describeChapter(first, laterChapter, '12', '56', 15);
      history.save(laterChapter, 4.125);
      await history.describeChapter(second, otherChapter, '27', '72', 43);
      history.save(otherChapter, 6);
      history.save('local', 8);
      await history.pending;
      expect(history.recentBooks, ['local', second, first]);
      expect(history.resumeFor(first)!.key, laterChapter);
      expect(history.resumeFor(second)!.branch, '72');
      expect(history.resumeFor('local', pageCount: 20)!.label, 'Стр. 9 из 20');
      await history.describeChapter(first, firstChapter, '5.5', '22', null);
      history.save(firstChapter, 2.375);
      await history.pending;
      await prefs.reload();
      final restored = await History.fromDatabase(db, prefs);
      expect(restored.recentBooks, [first, 'local', second]);
      expect(restored.positions[firstChapter], 2.375);
      expect(restored.positions[laterChapter], 4.125);
      expect(restored.resumeFor(first)!.branch, '22');
      expect(restored.resumeFor(first)!.label, 'Глава 5.5 · Стр. 3 из 20');
      expect(restored.resumeFor(second)!.label, 'Глава 27 · Стр. 7 из 43');
      expect(restored.resumeFor('mangalib:700'), isNull);
    },
  );

  test('Stale and corrupted details cannot mislabel another chapter', () async {
    SharedPreferences.setMockInitialValues({
      'reader.chapter.$first': [laterChapter, '8', '78', '12'],
      'reader.lastOnline': [otherChapter, 'no', '-1'],
      'reader.chapter.$second': true,
    });
    final history = History((_, _) async {})
      ..settings = await SharedPreferences.getInstance();
    history.save(firstChapter, 7.2);
    history.save(otherChapter, 3);
    history.save('online/broken', 5);
    history.save('online/not/num', 1);
    history.save(firstChapter, double.nan);
    expect(history.recentBooks, [second, first]);
    expect(history.resumeFor(first)!.label, 'Стр. 8');
    expect(history.resumeFor(first)!.branch, isNull);
    expect(history.resumeFor(second)!.label, 'Стр. 4');
    expect(history.resumeFor(second)!.total, isNull);
    await history.pending;
  });

  testWidgets('Reading only a downloaded prefix keeps a later page intact', (
    t,
  ) async {
    final history = History((_, _) async {})..save(firstChapter, 7.25);
    final images = unpack(File('../demo/1.cbz').readAsBytesSync());
    final transfer = Transfer(
      Directory.current,
      [PageSpec(Uri(path: '0'), 480, 640), PageSpec(Uri(path: '1'), 480, 640)],
      '',
      load: (p, _) async => images[int.parse(p.url.path)].content,
    )..prefix = true;
    await t.pumpWidget(
      MaterialApp(
        home: Reader.online(firstChapter, 'Глава 12', first, transfer, history),
      ),
    );
    await t.pumpAndSettle();
    expect(history.positions[firstChapter], 7.25);
    await t.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(320, 680), const Size(820, 1040)]) {
    testWidgets(
      'Recent list omits finished and deleted books and opens correct chapter at $size',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        SharedPreferences.setMockInitialValues({});
        final history = History((_, _) async {})
          ..settings = await SharedPreferences.getInstance();
        await history.describeChapter(first, laterChapter, '11', '6', 32);
        history.save(firstChapter, 2);
        history.save(laterChapter, 9.5);
        history.save('local', 1);
        history.save(otherChapter, 8);
        history.save('removed', 6);
        final books = [
          title(second, 'Прочитанная книга', status: 'Прочитано'),
          title(first, 'Очень длинное название для телефона и планшета'),
          Item(
            'local',
            'Мой архив',
            bytes: File('../demo/1.cbz').readAsBytesSync(),
            count: 6,
          ),
        ];
        ReadingPoint? chosen;
        String? id;
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.35)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  RecentReading(books, history, (item, point) {
                    chosen = point;
                    id = item.id;
                  }),
                ],
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Мой архив'), findsOneWidget);
        await t.tap(find.text('Продолжить чтение'));
        expect(id, 'local');
        await t.tap(find.byTooltip('Недавно читали · 2'));
        await t.pumpAndSettle();
        expect(find.text('Прочитанная книга'), findsNothing);
        final label = find.textContaining(
          RegExp(r'Глава 11( · |\n)Стр. 10 из 32'),
        );
        await t.ensureVisible(label);
        await t.pumpAndSettle();
        await t.tap(label);
        await t.pumpAndSettle();
        expect(id, first);
        expect(chosen!.key, laterChapter);
        expect(chosen!.branch, '6');
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'Title keeps its own resume action and a separate list at $size',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final db = (await t.runAsync(
          () =>
              memory.databaseFactoryMemory.openDatabase('resume-${size.width}'),
        ))!;
        addTearDown(db.close);
        final shelf = Shelf(db)..items = [title(first, 'Летний день')];
        SharedPreferences.setMockInitialValues({});
        final history = History((_, _) async {})
          ..settings = await SharedPreferences.getInstance();
        await history.describeChapter(first, firstChapter, '4.5', '8', 23);
        history.save(firstChapter, 5.25);
        history.save(otherChapter, 7);
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(1.35),
              ),
              child: TitlePage(shelf, first, history),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Глава 4.5 · Стр. 6 из 23'), findsOneWidget);
        expect(find.text('Читать главы'), findsOneWidget);
        history.save(firstChapter, 7.15);
        await t.pumpAndSettle();
        expect(find.text('Глава 4.5 · Стр. 8 из 23'), findsOneWidget);
        await t.ensureVisible(find.text('Продолжить чтение'));
        await t.pumpAndSettle();
        await t.tap(find.text('Продолжить чтение'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
        final list = t.widget<ChapterList>(find.byType(ChapterList));
        expect(list.resume, firstChapter);
        expect(list.initialBranch, '8');
        await t.pageBack();
        await t.pumpAndSettle();
        await t.ensureVisible(find.text('Читать главы'));
        await t.pumpAndSettle();
        await t.tap(find.text('Читать главы'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
        expect(t.widget<ChapterList>(find.byType(ChapterList)).resume, isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
