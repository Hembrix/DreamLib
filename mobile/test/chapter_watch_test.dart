import 'dart:async';
import 'dart:io';

import 'package:dreamlib/chapter_watch.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final ml = TitleSource.match(
  Uri.parse('https://mangalib.me/ru/42--book/read/v1/c1'),
)!;
final rem = TitleSource.match(Uri.parse('https://remanga.org/manga/sea/main'))!;
EpisodeRef chapter(int n, {String branch = '0', bool locked = false}) =>
    EpisodeRef(n, '1', '$n', branch, 'team', '', locked);
List<int> ids(Iterable<EpisodeRef> rows) =>
    rows.map((entry) => entry.id).toList();

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late ChapterWatch store;
  late DateTime clock;
  late Future<List<EpisodeRef>> Function(TitleSource, String) fetch;
  Future<WatchState> row() async => (await store.rows()).single;
  Future<void> start() async =>
      store.follow('book', 'Book', ml, '0', 'team', [chapter(1)]);
  setUp(() async {
    clock = DateTime.utc(2026, 1, 1);
    fetch = (_, _) async => throw StateError('Unexpected HTTP call');
    store = await ChapterWatch.open(
      path: inMemoryDatabasePath,
      now: () => clock,
      fetch: (s, b) => fetch(s, b),
    );
  });
  tearDown(() => store.close());

  test(
    'Select the chosen translation, ignore the baseline, and wait six hours',
    () async {
      final initial = [
        chapter(1),
        chapter(2, branch: '8'),
        chapter(3, locked: true),
      ];
      await store.follow('book', 'Book', ml, '0', 'team', initial);
      expect(ids((await row()).entries), [1, 3]);
      expect((await row()).fresh, isEmpty);
      final calls = <String>[];
      fetch = (s, b) async {
        calls.add('${s.original} $b');
        return [
          chapter(1),
          chapter(2, branch: '8'),
          chapter(3),
          chapter(4, locked: true),
          chapter(5),
          chapter(5),
        ];
      };
      clock = clock.add(const Duration(hours: 5, minutes: 59));
      expect(await store.sync(), 0);
      expect(calls, isEmpty);
      clock = clock.add(const Duration(minutes: 1));
      expect(await store.sync(), 2);
      expect(calls, ['${ml.page} 0']);
      final state = await row();
      expect(state.checked, clock);
      expect(state.failed, isFalse);
      expect(ids(state.fresh), [5, 3]);
      expect(ids(state.entries), [1, 3, 4, 5]);
      expect(await store.sync(force: true), 0);
      await store.mark('book', 3);
      expect(ids((await row()).fresh), [5]);
      await store.mark('book');
      expect((await row()).fresh, isEmpty);
      expect(await store.sync(force: true), 0);
      expect((await row()).fresh, isEmpty);
    },
  );

  test(
    'No duplicate notifications after temporary lock or disappearance',
    () async {
      await start();
      var entries = [chapter(1), chapter(2)];
      fetch = (_, _) async => entries;
      expect(await store.sync(force: true), 1);
      await store.mark('book', 2);
      entries = [chapter(2, locked: true)];
      expect(await store.sync(force: true), 0);
      entries = [chapter(1), chapter(2)];
      expect(await store.sync(force: true), 0);
      expect((await row()).fresh, isEmpty);
    },
  );

  test(
    'Errors keep data and success time, and do not block another title',
    () async {
      await start();
      await store.follow('other', 'Other', rem, '7', 'Name', [
        chapter(10, branch: '7'),
      ]);
      final before = clock;
      clock = clock.add(const Duration(hours: 6));
      fetch = (s, b) async {
        if (s.remanga) throw const SocketException('No connection');
        return [chapter(1), chapter(2)];
      };
      expect(await store.sync(), 1);
      final failed = (await store.rows()).firstWhere((e) => e.book == 'other');
      expect(failed.failed, isTrue);
      expect(failed.checked, before);
      expect(ids(failed.entries), [10]);
      fetch = (_, _) async => [chapter(11, branch: '9')];
      expect(await store.sync(force: true), 0);
      expect((await store.rows()).every((e) => e.failed), isTrue);
      await store.unfollow('other');
      expect(ids((await row()).fresh), [2]);
      fetch = (_, _) async => [chapter(1), chapter(2)];
      expect(await store.sync(force: true), 0);
      expect((await row()).failed, isFalse);
    },
  );

  test('Following the same translation is idempotent and switching resets baseline', () async {
    await start();
    fetch = (_, _) async => [chapter(1), chapter(2)];
    await store.sync(force: true);
    await store.follow('book', 'Renamed', ml, '0', 'New', [chapter(1)]);
    expect((await row()).title, 'Renamed');
    expect(ids((await row()).fresh), [2]);
    await expectLater(
      store.follow('book', 'Book', ml, '7', 'X', [chapter(1)]),
      throwsFormatException,
    );
    expect((await row()).branch, '0');
    await store.follow('book', 'Book', ml, '7', 'X', [chapter(3, branch: '7')]);
    expect((await row()).branch, '7');
    expect((await row()).fresh, isEmpty);
    expect(ids((await row()).entries), [3]);
  });

  test(
    'Read and pre-read during a network request win over the incoming response',
    () async {
      await start();
      fetch = (_, _) async => [chapter(1), chapter(2)];
      expect(await store.sync(force: true), 1);
      final started = Completer<void>();
      final answer = Completer<List<EpisodeRef>>();
      fetch = (_, _) {
        started.complete();
        return answer.future;
      };
      final pending = store.sync(force: true);
      await started.future;
      await store.mark('book', 2);
      await store.mark('book', 3);
      answer.complete([chapter(1), chapter(2), chapter(3), chapter(4)]);
      expect(await pending, 1);
      expect(ids((await row()).fresh), [4]);
    },
  );

  test(
    'A delayed result cannot restore a removed or replaced subscription',
    () async {
      for (final replace in [false, true]) {
        await start();
        final started = Completer<void>();
        final answer = Completer<List<EpisodeRef>>();
        fetch = (_, _) {
          started.complete();
          return answer.future;
        };
        final pending = store.sync(force: true);
        await started.future;
        await store.unfollow('book');
        if (replace) await start();
        answer.complete([chapter(1), chapter(2)]);
        expect(await pending, 0);
        if (replace) {
          expect(ids((await row()).entries), [1]);
        } else {
          expect(await store.rows(), isEmpty);
        }
      }
    },
  );

  test(
    'Invalid chapter data leaves the latest valid ReManga list intact',
    () async {
      await store.follow('book', 'Book', rem, '7', 'team', [
        chapter(1, branch: '7'),
      ]);
      var result = [chapter(1, branch: '7'), chapter(2, branch: '7')];
      fetch = (_, _) async => result;
      expect(await store.sync(force: true), 1);
      final success = (await row()).checked;
      for (final bad in <List<EpisodeRef>>[
        [],
        [chapter(0, branch: '7')],
        [chapter(1, branch: '7'), chapter(2, branch: '9')],
        [chapter(1, branch: '7'), chapter(1, branch: '7', locked: true)],
        [const EpisodeRef(2, '1', 'bad', '7', '', '', false)],
      ]) {
        clock = clock.add(const Duration(hours: 6));
        result = bad;
        expect(await store.sync(), 0);
        final state = await row();
        expect(state.checked, success);
        expect(state.failed, isTrue);
        expect(ids(state.entries), [1, 2]);
        expect(ids(state.fresh), [2]);
      }
    },
  );

  test(
    'A delayed failure does not invalidate a newly selected translation',
    () async {
      await start();
      final started = Completer<void>();
      final answer = Completer<List<EpisodeRef>>();
      fetch = (_, _) {
        started.complete();
        return answer.future;
      };
      final pending = store.sync(force: true);
      await started.future;
      await store.follow('book', 'New', ml, '9', 'Other', [
        chapter(4, branch: '9'),
      ]);
      answer.completeError(const SocketException('Connection failed'));
      expect(await pending, 0);
      final state = await row();
      expect(state.failed, isFalse);
      expect(state.team, 'Other');
      expect(ids(state.entries), [4]);
      expect(state.fresh, isEmpty);
    },
  );

  test(
    'Independent connections preserve newer results across restarts',
    () async {
      final dir = await Directory.systemTemp.createTemp('watch_test_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/watch.db';
      final started = Completer<void>();
      final answer = Completer<List<EpisodeRef>>();
      final old = await ChapterWatch.open(
        path: path,
        fetch: (_, _) {
          started.complete();
          return answer.future;
        },
      );
      final newer = await ChapterWatch.open(
        path: path,
        fetch: (_, _) async => [chapter(1), chapter(2), chapter(3)],
      );
      try {
        await old.follow('id', 'Series', ml, '0', 'Team', [chapter(1)]);
        final pending = old.sync(force: true);
        await started.future;
        expect(await newer.sync(force: true), 2);
        await newer.mark('id', 2);
        answer.complete([chapter(1), chapter(2)]);
        expect(await pending, 0);
      } finally {
        await old.close();
        await newer.close();
      }
      final reopened = await ChapterWatch.open(path: path);
      addTearDown(reopened.close);
      final state = (await reopened.rows()).single;
      expect(ids(state.entries), [1, 2, 3]);
      expect(ids(state.fresh), [3]);
    },
  );
}
