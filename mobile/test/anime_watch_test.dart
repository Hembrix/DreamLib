import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dreamlib/anime_library.dart';
import 'package:dreamlib/anime_models.dart';
import 'package:dreamlib/anime_watch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'anilibria_test.dart' show exampleAnime, exampleEpisode;
import 'dream_cast_test.dart' show DreamFixture, dreamFixture;

Future<AnimeRelease> cast(int n) =>
    DreamFixture(dreamFixture(published: n).replaceFirst(' из 12', ' из 4'))
        .release('34-demo');

AnimeRelease libria(int count, {int? total = 4, bool ongoing = true}) =>
    AnimeRelease.fromMap(
      exampleAnime()
        ..remove('poster')
        ..['episodes_total'] = total
        ..['is_ongoing'] = ongoing
        ..['episodes'] = [for (int i = 1; i <= count; i++) exampleEpisode(i)],
    );

class _History extends DreamPlayer {
  final records = <String, Viewing>{};
  @override
  Future<Map<String, Viewing>> progress(Iterable<String> ids) async =>
      Map.of(records);
  @override
  Future<void> mark(String series, AnimeEpisode episode, bool seen) async {
    if (seen) {
      records['$series/${episode.id}'] = const Viewing(1, 1, 1, true);
    } else {
      records.remove('$series/${episode.id}');
    }
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late DateTime clock;
  late AnimeWatch watch;
  late Future<AnimeRelease> Function(AnimeSummary) fetch;
  setUp(() async {
    clock = DateTime.utc(2026, 1, 1);
    fetch = (_) async => throw StateError('Unexpected HTTP call');
    watch = await AnimeWatch.open(
      path: inMemoryDatabasePath,
      now: () => clock,
      fetch: (info) => fetch(info),
    );
  });
  tearDown(() => watch.close());

  test(
    'Fewer actual episodes than the planned count means waiting on both sites',
    () async {
      expect(libria(2, ongoing: false).awaitingEpisodes, isTrue);
      expect(libria(2, total: null).awaitingEpisodes, isTrue);
      expect(libria(2, total: null, ongoing: false).awaitingEpisodes, isFalse);
      expect(libria(4).awaitingEpisodes, isFalse);
      final calls = <String>[];
      fetch = (info) async {
        calls.add(info.key);
        return info.source == AnimeSource.libria ? libria(3) : await cast(3);
      };
      await watch.follow(libria(2, ongoing: false));
      await watch.follow(await cast(2));
      expect((await watch.rows()).values.every((s) => s.fresh.isEmpty), isTrue);
      clock = clock.add(const Duration(hours: 5, minutes: 59));
      expect(await watch.sync(), 0);
      expect(calls, isEmpty);
      clock = clock.add(const Duration(minutes: 1));
      expect(await watch.sync(), 2);
      expect(calls, unorderedEquals(['dc:34', '34']));
      final all = await watch.rows();
      expect(all['dc:34']!.fresh, ['ep-3']);
      expect(all['34']!.fresh, [exampleEpisode(3)['id']]);
      expect(all['dc:34']!.release.episodes.last.streams, isEmpty);
      expect(await watch.sync(force: true), 0);
      await watch.dismiss('dc:34', ['ep-3']);
      expect((await watch.rows())['dc:34']!.fresh, isEmpty);
      expect((await watch.rows())['34']!.fresh, isNotEmpty);
    },
  );

  test('Never invent missing series, duplicate old episodes or recheck completed releases on a timer', () async {
    await watch.follow(await cast(0));
    expect(await watch.update(await cast(1)), 1);
    await watch.dismiss('dc:34', ['ep-1']);
    expect(await watch.update(await cast(0)), 0);
    expect(await watch.update(await cast(1)), 0);
    expect(await watch.update(await cast(4)), 3);
    var requests = 0;
    fetch = (_) async {
      requests++;
      return cast(4);
    };
    clock = clock.add(const Duration(days: 7));
    expect(await watch.sync(), 0);
    expect(requests, 0);
    expect(await watch.sync(force: true), 0);
    expect(requests, 1);
    expect((await watch.rows())['dc:34']!.fresh, ['ep-2', 'ep-3', 'ep-4']);
  });

  test('An interrupted check cannot overwrite a foreground refresh or resurrect a new subscription', () async {
    await watch.follow(await cast(1));
    for (final replace in [false, true]) {
      final started = Completer<void>();
      final pending = Completer<AnimeRelease>();
      fetch = (_) {
        started.complete();
        return pending.future;
      };
      final old = watch.sync(force: true);
      await started.future;
      if (replace) {
        await watch.unfollow('dc:34');
        await watch.follow(await cast(4));
      } else {
        await watch.update(await cast(3));
      }
      pending.complete(await cast(2));
      expect(await old, 0);
      final current = (await watch.rows())['dc:34']!;
      expect(current.release.episodes.length, replace ? 4 : 3);
      expect(current.fresh, replace ? [] : ['ep-2', 'ep-3']);
    }
  });

  test('Stale failures, wrong release identities and one unavailable source do not break others', () async {
    await watch.follow(await cast(1));
    await watch.follow(libria(2));
    fetch = (info) async => libria(3);
    expect(await watch.sync(force: true), 1);
    var snapshot = await watch.rows();
    expect(snapshot['dc:34']!.failed, isTrue);
    expect(snapshot['dc:34']!.release.episodes.length, 1);
    expect(snapshot['34']!.fresh.length, 1);
    fetch = (info) async {
      if (info.source == AnimeSource.libria) {
        throw const SocketException('offline');
      }
      return cast(2);
    };
    expect(await watch.sync(force: true), 1);
    snapshot = await watch.rows();
    expect(snapshot['dc:34']!.failed, isFalse);
    expect(snapshot['34']!.failed, isTrue);
    expect(snapshot['34']!.release.episodes.length, 3);
  });

  test(
    'Two clients share subscriptions but never cache playback URLs',
    () async {
      final folder = await Directory.systemTemp.createTemp('dreamlib-anime-');
      final path = '${folder.path}/watch.db';
      final started = Completer<void>(), pending = Completer<AnimeRelease>();
      final first = await AnimeWatch.open(
        path: path,
        fetch: (_) {
          started.complete();
          return pending.future;
        },
      );
      final second = await AnimeWatch.open(path: path, fetch: (_) => cast(3));
      try {
        await first.follow(await cast(1));
        final old = first.sync(force: true);
        await started.future;
        expect(await second.sync(force: true), 2);
        await second.dismiss('dc:34', ['ep-2']);
        pending.completeError(const SocketException('late response'));
        expect(await old, 0);
        final current = (await first.rows())['dc:34']!;
        expect(current.failed, isFalse);
        expect(current.fresh, ['ep-3']);
        final bytes = await File(path).readAsBytes();
        expect(latin1.decode(bytes), isNot(contains('master.m3u8')));
        expect(latin1.decode(bytes), isNot(contains('temporary=yes')));
      } finally {
        await first.close();
        await second.close();
        await folder.delete(recursive: true);
      }
    },
  );

  test(
    'Watching, dismissing, unsubscribing and removing keep distinct meanings',
    () async {
      final db = await memory.databaseFactoryMemory.openDatabase(
        'video-tracking',
      );
      addTearDown(db.close);
      final history = _History();
      final library = AnimeLibrary(
        db,
        dream: DreamFixture(),
        player: history,
        watch: watch,
      );
      await library.follow(await cast(1));
      expect(library.fresh, 0);
      fetch = (_) => cast(3);
      expect(await library.check(force: true), 2);
      final updated = library.items['dc:34']!.release;
      expect(updated.episodes.length, 3);
      await library.dismiss('dc:34', ['ep-2']);
      expect(library.watched(updated), 0);
      expect(library.fresh, 1);
      await library.mark(updated, updated.episodes.last, true);
      expect(library.fresh, 0);
      expect(library.watched(updated), 1);
      await library.unfollow('dc:34');
      expect(library.subscriptions, isEmpty);
      expect(library.items['dc:34']!.release.episodes.length, 3);
      await library.follow(updated);
      await library.remove('dc:34');
      expect(library.items, isEmpty);
      expect(await watch.rows(), isEmpty);
      expect(history.records.keys, ['dc:34/ep-3']);
    },
  );
}
