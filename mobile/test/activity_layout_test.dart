import 'dart:io';

import 'package:dreamlib/anime_models.dart';
import 'package:dreamlib/anime_watch.dart';
import 'package:dreamlib/download.dart';
import 'package:dreamlib/download_queue.dart';
import 'package:dreamlib/downloads_view.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/shelf.dart';
import 'package:dreamlib/style.dart';
import 'package:dreamlib/updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;

import 'anilibria_test.dart' show exampleAnime;
import 'watched_updates_test.dart' show watch;

class _Queue extends DownloadQueue {
  final jobs = [
    for (final row in [watch(1, count: 1), watch(2, count: 1)])
      DownloadJob(row.book, row.title, row.source, row.fresh.first),
  ];

  _Queue(super.db) {
    current = jobs.first;
    transfer = Transfer(Directory.current, [
      for (int i = 0; i < 10; i++) PageSpec(Uri(), 10, 10),
    ], '')..ready = 6;
  }

  @override
  List<DownloadJob> get items => jobs;

  @override
  Future<void> setStopped(bool value) async {
    stopped = value;
    notifyListeners();
  }

  @override
  Future<void> setPaused(DownloadJob job, bool value) async {
    job.paused = value;
    notifyListeners();
  }

  @override
  Future<void> cancel(DownloadJob job) async {
    jobs.remove(job);
    notifyListeners();
  }
}

class _Shelf extends Shelf {
  _Shelf(super.db);
  late final _queue = _Queue(db);
  @override
  DownloadQueue get queue => _queue;
}

void main() {
  for (final size in [const Size(320, 680), const Size(820, 1080)]) {
    final compact = size.width < 600;
    Future<_Shelf> open(
      WidgetTester t,
      Widget Function(_Shelf, History) body,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      final db = (await t.runAsync(
        () => memory.databaseFactoryMemory.openDatabase('feed-$size'),
      ))!;
      addTearDown(db.close);
      final shelf = _Shelf(db);
      final history = History((_, _) async {});
      await t.pumpWidget(
        MaterialApp(
          theme: dreamTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(compact ? 1.35 : 1)),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(18),
              children: [body(shelf, history)],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      return shelf;
    }

    testWidgets('Fresh releases and subscriptions are separate at $size', (
      t,
    ) async {
      await open(t, (shelf, history) {
        shelf.watched = [watch(1, count: 2), watch(2)];
        final anime = AnimeRelease.fromMap(exampleAnime()..remove('poster'));
        shelf.anime.subscriptions[anime.info.key] = AnimeWatchState(
          anime,
          DateTime.utc(2026),
          false,
          {anime.episodes.last.id},
        );
        return Updates(shelf, history);
      });
      expect(find.text('Новое · 3'), findsOneWidget);
      expect(find.text('Книга 1'), findsOneWidget);
      expect(find.text('Книга 2'), findsNothing);
      final manga = t.getTopLeft(find.text('Новые главы · 2'));
      final anime = t.getTopLeft(find.text('Новые серии · 1'));
      if (compact) {
        expect(anime.dy, greaterThan(manga.dy));
      } else {
        expect(anime.dx, greaterThan(manga.dx));
        expect(anime.dy, manga.dy);
      }
      await t.tap(find.text('Подписки · 3'));
      await t.pumpAndSettle();
      expect(find.text('Книга 2'), findsOneWidget);
      expect(find.byTooltip('Отписаться'), findsNWidgets(2));
      await t.tap(find.text('Новое · 3'));
      await t.pumpAndSettle();
      expect(find.text('Книга 2'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Download controls and progress remain usable at $size', (
      t,
    ) async {
      final shelf = await open(
        t,
        (shelf, history) => DownloadsView(shelf, history),
      );
      expect(find.text('60%'), findsOneWidget);
      expect(find.text('Страниц 6 из 10'), findsOneWidget);
      expect(find.text('Очередь · 2'), findsOneWidget);
      await t.tap(
        compact
            ? find.byTooltip('Пауза для всех')
            : find.text('Пауза для всех'),
      );
      await t.pumpAndSettle();
      expect(shelf.queue.stopped, isTrue);
      await t.tap(
        compact ? find.byTooltip('Возобновить') : find.text('Возобновить'),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Приостановить').last);
      await t.pumpAndSettle();
      expect(shelf.queue.items.last.paused, isTrue);
      expect(find.text('На паузе'), findsOneWidget);
      await t.tap(find.byTooltip('Действия с загрузкой').last);
      await t.pumpAndSettle();
      expect(find.textContaining('страницы останутся'), findsOneWidget);
      await t.tap(find.text('Убрать из очереди'));
      await t.pumpAndSettle();
      expect(find.text('Очередь · 1'), findsOneWidget);
      expect(shelf.queue.current!.book, 'book1');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
}
