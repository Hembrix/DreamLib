import 'dart:io';

import 'package:dreamlib/library.dart';
import 'package:dreamlib/reader.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'Reader chrome preserves the current panel, reduced motion $reduced',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 680);
        addTearDown(t.view.reset);
        final history = History((_, _) async {})..positions['1'] = 1.25;
        final chapters = chaptersFromHtml(
          File('assets/index.html').readAsStringSync(),
        );
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Reader(chapters, 0, history),
            ),
          ),
        );
        await t.pumpAndSettle();
        final strip = find.byType(ListView);
        final controller = t.widget<ListView>(strip).controller!;
        final offset = controller.offset;
        final height = t.getSize(strip).height;

        await t.tapAt(const Offset(160, 330));
        await t.pump();
        await t.pump(const Duration(milliseconds: 45));
        final during = t.getSize(strip).height;
        await t.pumpAndSettle();
        final full = t.getSize(strip).height;
        expect(full, greaterThan(height));
        expect(during, reduced ? equals(full) : inExclusiveRange(height, full));
        expect(find.byTooltip('Настройки чтения'), findsNothing);
        expect(controller.offset, closeTo(offset, 0.001));

        await t.tapAt(const Offset(160, 330));
        await t.pumpAndSettle();
        expect(t.getSize(strip).height, height);
        expect(controller.offset, closeTo(offset, 0.001));
        await t.tap(find.byTooltip('Следующая страница'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 55));
        final midpoint = controller.offset;
        await t.pumpAndSettle();
        expect(
          midpoint,
          reduced
              ? equals(controller.offset)
              : inExclusiveRange(offset, controller.offset),
        );
        expect(find.text('3 / 6'), findsOneWidget);
        await t.pump(const Duration(milliseconds: 500));
        expect(history.positions['1'], closeTo(2, 0.001));
      },
    );

    testWidgets('Tap to turn a single page, reduced motion $reduced', (
      t,
    ) async {
      final pages = unpack(File('../demo/1.cbz').readAsBytesSync());
      final history = History((_, _) async {});
      await t.pumpWidget(
        MaterialApp(
          theme: dreamTheme(),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Reader.archive('a', 'Демо', pages, history),
          ),
        ),
      );
      await t.pumpAndSettle();
      final pager = t.widget<PageView>(find.byType(PageView)).controller!;
      await t.tapAt(const Offset(750, 300));
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      expect(pager.page, reduced ? equals(1) : inExclusiveRange(0, 1));
      await t.pumpAndSettle();
      expect(pager.page, 1);
      expect(find.text('2 / 6'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 500));
      expect(history.positions['a'], 1);
    });
  }
}
