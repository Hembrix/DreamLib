import 'dart:io';

import 'package:dreamlib/library.dart';
import 'package:dreamlib/main.dart';
import 'package:dreamlib/shelf.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Demo catalog has two chapters with six local images each', () async {
    final chapters = chaptersFromHtml(
      File('assets/index.html').readAsStringSync(),
    );
    expect(chapters.map((c) => c.id), ['1', '2']);
    for (final c in chapters) {
      expect(c.pages.length, 6);
      for (final page in c.pages) {
        expect(
          (await rootBundle.load('assets/$page')).lengthInBytes,
          greaterThan(1000),
        );
      }
    }
  });
  test('Rejects an empty or malformed source', () {
    for (final html in [
      '',
      '<section data-id="1"><h2>Name</h2><img src="../private"></section>',
    ]) {
      expect(() => chaptersFromHtml(html), throwsFormatException);
    }
  });
  test('Writes in order and recovers after failure', () async {
    final saved = <double>[];
    final history = History((id, p) async {
      if (p == 1) throw Exception();
      saved.add(p);
    });
    history.save('1', 1);
    await history.pending;
    expect(history.failed, isTrue);
    history.save('1', 2);
    history.save('1', 3);
    await history.pending;
    expect(saved, [2, 3]);
    expect(history.failed, isFalse);
  });
  testWidgets('Reader restores the same panel after resize and reopening', (
    tester,
  ) async {
    final chapters = chaptersFromHtml(
      File('assets/index.html').readAsStringSync(),
    );
    final history = History((_, _) async {});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(DreamLib(chapters, history));
    await tester.tap(find.text('Читать'));
    await tester.pumpAndSettle();
    ScrollPosition scroll() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    scroll().jumpTo(1170);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    expect(history.positions['1'], closeTo(2.25, 0.001));
    tester.view.physicalSize = const Size(820, 1180);
    await tester.pumpAndSettle();
    expect(scroll().pixels, closeTo(2040, 1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Продолжить · глава 1'));
    await tester.pumpAndSettle();
    expect(scroll().pixels, closeTo(2040, 1));
    scroll().jumpTo(scroll().maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Следующая глава'),
      400,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Следующая глава'));
    await tester.pumpAndSettle();
    expect(history.last, '2');
    expect(find.text('2. Ответ'), findsOneWidget);
  });
  testWidgets('Resume directly from library and jump to a valid page', (
    tester,
  ) async {
    final chapters = chaptersFromHtml(
      File('assets/index.html').readAsStringSync(),
    );
    final history = History((_, _) async {})
      ..last = '1'
      ..positions['1'] = 1.5;
    final db = await tester.runAsync(
      () => memory.databaseFactoryMemory.openDatabase('reader'),
    );
    addTearDown(db!.close);
    await tester.pumpWidget(DreamLib(chapters, history, shelf: Shelf(db)));
    await tester.tap(find.text('Продолжить чтение'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 / 6'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '99');
    await tester.tap(find.text('Перейти'));
    await tester.pumpAndSettle();
    expect(find.text('Введите число от 1 до 6'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '4');
    await tester.tap(find.text('Перейти'));
    await tester.pumpAndSettle();
    expect(find.text('4 / 6'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(history.positions['1'], closeTo(3, 0.001));
    await tester.pumpWidget(const SizedBox());
  });
}
