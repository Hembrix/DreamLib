import 'package:dreamlib/chapter_watch.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/style.dart';
import 'package:dreamlib/title_source.dart';
import 'package:dreamlib/watched_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

WatchState watch(int id, {int count = 0, bool failed = false}) {
  final fresh = List.generate(
    count,
    (i) => EpisodeRef(
      400 + count - i,
      '1',
      '${count - i}',
      '7',
      'Студия',
      '',
      false,
    ),
  );
  return WatchState(
    book: 'book$id',
    title: 'Книга $id',
    branch: '7',
    team: 'Студия',
    source: TitleSource.match(
      Uri.parse('https://remanga.org/manga/series-$id'),
    )!,
    checked: DateTime(2026, 1, 7, 9, 30).toUtc(),
    failed: failed,
    fresh: fresh,
    entries: fresh.reversed.toList(),
  );
}

void main() {
  late List<(String, String, int?)> actions;
  setUp(() => actions = []);
  Widget app(List<WatchState> rows) => MaterialApp(
    theme: dreamTheme(),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: WatchedUpdates(
          rows: rows,
          onOpen: (watch, entry) =>
              actions.add(('open', watch.book, entry?.id)),
          onMark: (watch, id) => actions.add(('mark', watch.book, id)),
          onUnfollow: (watch) => actions.add(('stop', watch.book, null)),
        ),
      ),
    ),
  );

  testWidgets('No updates section without subscriptions', (t) async {
    await t.pumpWidget(app([]));
    expect(t.getSize(find.byType(WatchedUpdates)).height, 0);
  });

  testWidgets('Opens chapters, marks one or all and confirms unfollow', (
    t,
  ) async {
    await t.pumpWidget(app([watch(1, count: 2)]));
    await t.tap(find.text('Книга 1'));
    await t.tap(find.text('Том 1 · Глава 2'));
    await t.tap(find.byTooltip('Отметить прочитанной').last);
    await t.tap(find.text('Отметить все прочитанными'));
    expect(actions, [
      ('open', 'book1', null),
      ('open', 'book1', 402),
      ('mark', 'book1', 401),
      ('mark', 'book1', null),
    ]);
    await t.tap(find.byTooltip('Отписаться'));
    await t.pumpAndSettle();
    await t.tap(find.text('Отмена'));
    await t.pumpAndSettle();
    expect(actions.length, 4);
    await t.tap(find.byTooltip('Отписаться'));
    await t.pumpAndSettle();
    await t.tap(find.text('Отписаться'));
    await t.pumpAndSettle();
    expect(actions.last, ('stop', 'book1', null));
  });

  testWidgets(
    'Bounds books and chapters, puts fresh and failed subscriptions first',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 680);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        app([
          for (int i = 1; i <= 7; i++) watch(i),
          watch(8, failed: true),
          watch(9, count: 120),
        ]),
      );
      expect(t.takeException(), isNull);
      expect(find.text('Новые главы · 120'), findsOneWidget);
      expect(find.text('Книга 9'), findsOneWidget);
      expect(find.text('Книга 7'), findsNothing);
      expect(
        find.text('Не удалось обновить. Данные от 07.01 в 09:30'),
        findsOneWidget,
      );
      expect(find.byTooltip('Отметить прочитанной'), findsNWidgets(3));
      await t.tap(find.text('Показать ещё · 117'));
      await t.pumpAndSettle();
      expect(find.byTooltip('Отметить прочитанной'), findsNWidgets(8));
      final more = find.text('Другие подписки · 4');
      await t.ensureVisible(more);
      await t.pumpAndSettle();
      await t.tap(more);
      await t.pumpAndSettle();
      expect(find.text('Книга 7'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
