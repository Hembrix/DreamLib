import 'dart:io';

import 'package:dreamlib/library.dart';
import 'package:dreamlib/main.dart';
import 'package:dreamlib/shelf.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:dreamlib/reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'reader_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
    final history = History((_, _) async {});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final next = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => testReader(history, more: true),
                  ),
                );
                if (next == true && context.mounted) {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => testReader(history, id: '2'),
                    ),
                  );
                }
              },
              child: const Text('Читать'),
            ),
          ),
        ),
      ),
    );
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
    await tester.tap(find.text('Читать'));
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
    expect(find.byType(Reader), findsOneWidget);
    expect(find.text('Глава 2'), findsOneWidget);
  });
  testWidgets('Resume directly from library and jump to a valid page', (
    tester,
  ) async {
    final history = History((_, _) async {})
      ..last = '1'
      ..positions['1'] = 1.5;
    final db = await tester.runAsync(
      () => memory.databaseFactoryMemory.openDatabase('reader'),
    );
    addTearDown(db!.close);
    final bytes = File('../demo/1.cbz').readAsBytesSync();
    final shelf = Shelf(db)
      ..items = [Item('1', 'Моя книга', bytes: bytes, count: 6)];
    await tester.pumpWidget(DreamLib(history, shelf: shelf));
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
