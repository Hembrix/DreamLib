import 'dart:io';

import 'package:dreamlib/reader.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/reading_options.dart';
import 'package:dreamlib/shelf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Layout preserves offsets with mixed image heights and gaps', () {
    for (final width in [190.0, 680.0]) {
      final layout = StripLayout(width, 12, [1.5, 0.6, 3, 1]);
      for (final pos in [0.0, 0.9, 1.0, 1.42, 2.38, 3.98]) {
        expect(layout.pageAt(layout.pixels(pos)), closeTo(pos, 0.00001));
      }
      expect(layout.pageAt(width * 1.5 + 5).floor(), 0);
    }
  });
  test('Preferences separate global controls from per-book layout', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final options = ReadingOptions(false)
      ..width = 71
      ..brightness = 61
      ..rtl = true
      ..zones = 1
      ..mirror = true;
    await options.persist(prefs, 'A');
    final same = ReadingOptions.load(prefs, 'A', true);
    final other = ReadingOptions.load(prefs, 'B', true);
    expect(
      [same.width, same.brightness, same.rtl, same.strip],
      [71, 61, true, false],
    );
    expect(
      [other.width, other.brightness, other.rtl, other.strip],
      [100, 61, false, true],
    );
    expect(other.action(0.9, 0.6), -1);
    expect(other.action(0.5, 0.1), 0);
    expect(other.action(0.1, 0.6), 1);
  });
  testWidgets(
    'Switch modes at a fractional page, start and pause auto scroll',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final history = History((_, _) async {})..positions['1'] = 2.25;
      final chapters = chaptersFromHtml(
        File('assets/index.html').readAsStringSync(),
      );
      await t.pumpWidget(MaterialApp(home: Reader(chapters, 0, history)));
      await t.pumpAndSettle();
      Future<void> mode(String label) async {
        await t.tap(find.byTooltip('Настройки чтения'));
        await t.pumpAndSettle();
        await t.tap(find.text(label));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('Закрыть'));
        await t.pumpAndSettle();
      }

      await mode('Страницы');
      expect(find.text('3 / 6'), findsOneWidget);
      await mode('Лента');
      final c = t.widget<ListView>(find.byType(ListView)).controller!;
      expect(c.offset, closeTo(1170, 1));
      await t.tap(find.byTooltip('Автопрокрутка'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      expect(c.offset, greaterThan(1170));
      await t.tapAt(const Offset(160, 400));
      await t.pumpAndSettle();
      final paused = c.offset;
      await t.pump(const Duration(seconds: 1));
      expect(c.offset, paused);
      expect(find.byTooltip('Настройки чтения'), findsOneWidget);
    },
  );
  testWidgets('Tablet CBZ supports swipe, edge tap and strip mode', (t) async {
    final history = History((_, _) async {});
    final pages = unpack(File('../demo/1.cbz').readAsBytesSync());
    await t.pumpWidget(
      MaterialApp(home: Reader.archive('a', 'Test', pages, history)),
    );
    await t.pumpAndSettle();
    await t.drag(find.byType(PageView), const Offset(-650, 0));
    await t.pumpAndSettle();
    expect(find.text('2 / 6'), findsOneWidget);
    await t.tapAt(const Offset(760, 300));
    await t.pumpAndSettle();
    expect(find.text('3 / 6'), findsOneWidget);
    await t.tap(find.byTooltip('Настройки чтения'));
    await t.pumpAndSettle();
    await t.tap(find.text('Лента'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Закрыть'));
    await t.pumpAndSettle();
    expect(find.text('3 / 6'), findsOneWidget);
    expect(find.byType(ListView), findsOneWidget);
    await t.pump(const Duration(milliseconds: 500));
  });
}
