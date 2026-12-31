import 'dart:convert';
import 'dart:io';

import 'package:dreamlib/chapter_list.dart';
import 'package:dreamlib/download.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/reader.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:dreamlib/title_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:shared_preferences/shared_preferences.dart';

const _book = 'mangalib:73';
const _chapter = EpisodeRef(502, '2', '45.5', '7', 'Второй перевод', '', false);
const _other = EpisodeRef(88, '2', '45.5', '1', 'Другой перевод', '', false);
const _provider = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  for (final available in [true, false]) {
    testWidgets(
      'Resume exact cached translation after a switch, chapter present $available',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(360, 800);
        addTearDown(t.view.reset);
        SharedPreferences.setMockInitialValues({});
        final history = History((_, _) async {})
          ..settings = await SharedPreferences.getInstance();
        final target = _chapter.positionKey(_book);
        await history.describeChapter(
          _book,
          target,
          _chapter.number,
          _chapter.branch,
          6,
        );
        history.save(target, 2.25);
        history.save('local', 4);
        final dir = (await t.runAsync(
          () => Directory('build').createTemp('reader-'),
        ))!;
        addTearDown(() => dir.delete(recursive: true));
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          _provider,
          (call) async => dir.absolute.path,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(_provider, null));
        final folder = await bookFolder(_book);
        expect(folder.absolute.path, startsWith(dir.absolute.path));
        final db = (await t.runAsync(() async {
          final db = await memory.databaseFactoryMemory.openDatabase(
            'cached-${dir.path}',
          );
          await chapterCache.record(_book).put(db, {
            'teams': {'1': _other.team, '7': _chapter.team},
            'selection': '1',
            'lists': jsonEncode({
              '1': [_other.pack()],
              if (available) '7': [_chapter.pack()],
            }),
          });
          if (available) {
            final pages = unpack(await File('../demo/1.cbz').readAsBytes());
            final transfer = Transfer(Directory('${folder.path}/502'), [
              for (var i = 0; i < pages.length; i++)
                PageSpec(Uri(path: '$i'), 720, 960),
            ], '');
            await transfer.folder.create(recursive: true);
            await transfer.meta.writeAsString(transfer.manifest);
            for (var i = 0; i < pages.length; i++) {
              await transfer.page(i).writeAsBytes(pages[i].content);
            }
            await transfer.done.create();
          }
          return db;
        }))!;
        addTearDown(db.close);
        final shelf = Shelf(db)
          ..items = [
            Item(
              _book,
              'Летний день',
              status: 'Читаю',
              link: Uri.parse('https://mangalib.me/ru/manga/73--summer'),
            ),
          ];
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            home: TitlePage(shelf, _book, history),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Продолжить чтение'));
        await t.pump();
        // Flush real file operations between fake animation frames.
        final end = available
            ? find.byType(Reader)
            : find.textContaining('Сохранённая глава не найдена');
        for (var i = 0; i < 100 && end.evaluate().isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        await t.pumpAndSettle();
        expect(end, findsOneWidget);
        if (available) {
          for (var i = 0; i < 80 && imageCache.pendingImageCount > 0; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await t.pump(const Duration(milliseconds: 16));
          }
          final reader = t.widget<Reader>(find.byType(Reader));
          expect(reader.id, target);
          expect(reader.transfer!.complete, isTrue);
          expect(find.text('3 / 6'), findsOneWidget);
          expect(history.last, target);
          expect(history.resumeFor(_book)!.branch, '7');
          expect(history.positions[target], closeTo(2.25, .01));
          await t.pageBack();
          await t.pumpAndSettle();
          expect(find.byType(ChapterList), findsOneWidget);
        } else {
          expect(find.byType(Reader), findsNothing);
          expect(history.last, 'local');
        }
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
