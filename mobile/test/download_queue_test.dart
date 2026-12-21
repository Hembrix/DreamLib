import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dreamlib/download_queue.dart';
import 'package:dreamlib/download.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/title_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart' as memory;

void main() {
  final source = TitleSource.match(
    Uri.parse('https://mangalib.me/ru/manga/7--test'),
  )!;
  DownloadJob job(int id, {bool locked = false}) => DownloadJob(
    'book',
    'Книга',
    source,
    EpisodeRef(id, '1', '$id', '0', 'Команда', '', locked),
  );
  late Directory folder;
  late memory.Database db;
  late DownloadQueue queue;
  late Future<Uint8List> Function(int, int) load;
  final seen = <String>[];
  Future<Transfer> prepare(DownloadJob j) async {
    final path = Directory('${folder.path}/${j.entry.id}');
    final saved = await Transfer.saved(path);
    if (saved != null) return saved;
    final transfer = Transfer(
      path,
      [
        for (int n = 1; n <= 3; n++)
          PageSpec(Uri.https('example.org', '/$n'), 10, 15),
      ],
      '',
      load: (p, _) async {
        final n = int.parse(p.url.pathSegments.last);
        seen.add('${j.entry.id}/$n');
        return load(j.entry.id, n);
      },
    );
    await transfer.restore();
    return transfer;
  }

  setUp(() async {
    seen.clear();
    folder = await Directory.systemTemp.createTemp('dreamlib_queue');
    db = await memory.databaseFactoryMemory.openDatabase(
      'q-${folder.uri.pathSegments.join()}',
    );
    load = (_, n) async => Uint8List.fromList([n]);
    queue = DownloadQueue(db, prepare: prepare);
  });
  tearDown(() async {
    await queue.idle;
    await db.close();
    await folder.delete(recursive: true);
  });
  test(
    'One chapter at a time, no repeat for duplicate or downloaded; skip locked',
    () async {
      expect(
        await queue.enqueue([job(1), job(1), job(2, locked: true), job(3)]),
        2,
      );
      await queue.idle;
      expect(seen, ['1/1', '1/2', '1/3', '3/1', '3/2', '3/3']);
      expect(queue.items, isEmpty);
      await queue.enqueue([job(1)]);
      await queue.idle;
      expect(seen.length, 6);
    },
  );
  test(
    'Persist priorities, individual and global pause before process restart',
    () async {
      await queue.setStopped(true);
      await queue.enqueue([job(1), job(2), job(3)]);
      await queue.setPaused(queue.items[1], true);
      await queue.prioritize(queue.items.last);
      queue = DownloadQueue(db, prepare: prepare);
      await queue.restore({'book'});
      expect(queue.stopped, isTrue);
      expect(seen, isEmpty);
      await queue.setStopped(false);
      await queue.idle;
      expect(seen, ['3/1', '3/2', '3/3', '1/1', '1/2', '1/3']);
      expect(queue.items.single.entry.id, 2);
      await queue.setPaused(queue.items.single, false);
      await queue.idle;
      expect(seen.last, '2/3');
    },
  );
  test('Partial chapter remains readable; retry after restart downloads only missing pages', () async {
    load = (id, n) async {
      if (id == 1 && n == 2) throw const SocketException('offline');
      return Uint8List.fromList([n]);
    };
    await queue.enqueue([job(1), job(2)]);
    await queue.idle;
    expect(queue.items.single.failed, isTrue);
    expect(seen, ['1/1', '1/2', '2/1', '2/2', '2/3']);
    final dir = Directory('${folder.path}/1');
    expect(await Transfer.saved(dir), isNull);
    final partial = await Transfer.saved(dir, allowPartial: true);
    expect(partial!.prefix, isTrue);
    expect(partial.ready, 1);
    expect(await partial.done.exists(), isFalse);
    queue = DownloadQueue(db, prepare: prepare);
    await queue.restore({'book'});
    expect(queue.items.single.failed, isTrue);
    load = (_, n) async => Uint8List.fromList([n]);
    await queue.setPaused(queue.items.single, false);
    await queue.idle;
    expect(seen.skip(5), ['1/2', '1/3']);
    final saved = await Transfer.saved(dir);
    expect(saved!.ready, 3);
    await saved.done.delete();
    expect((await Transfer.saved(dir))!.complete, isTrue);
    expect(await saved.done.exists(), isTrue);
  });
  test(
    'Cancellation finishes current page and leaves other chapters runnable',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      load = (id, n) async {
        if (id == 1 && n == 1) {
          entered.complete();
          await release.future;
        }
        return Uint8List.fromList([n]);
      };
      await queue.enqueue([job(1), job(2)]);
      await entered.future;
      final current = queue.current!;
      expect(await queue.open(current), same(queue.transfer));
      await queue.cancel(current);
      release.complete();
      await queue.idle;
      expect(seen, ['1/1', '2/1', '2/2', '2/3']);
      expect(queue.items, isEmpty);
    },
  );
  test('Retry keeps the open reader in sync and skips saved pages', () async {
    load = (_, n) async {
      if (n == 2) throw const SocketException('offline');
      return Uint8List.fromList([n]);
    };
    final reader = await queue.open(job(1));
    await reader.toggleQueue!();
    await queue.idle;
    expect(reader.ready, 1);
    expect(reader.failed, isTrue);
    expect(reader.queued, isFalse);
    load = (_, n) async => Uint8List.fromList([n]);
    await reader.toggleQueue!();
    await queue.idle;
    expect(reader.complete, isTrue);
    expect(reader.failed, isFalse);
    expect(seen, ['1/1', '1/2', '1/2', '1/3']);
    expect(queue.empty, isTrue);
  });
  test(
    'Paused and failed entries are not shown as waiting in the reader',
    () async {
      await queue.setStopped(true);
      await queue.enqueue([
        job(1)..paused = true,
        job(2)..failed = true,
        job(3),
      ]);
      for (final id in [1, 2, 3]) {
        final reader = await queue.open(job(id));
        expect(reader.queued, id == 3);
        await reader.toggleQueue!();
        expect(reader.queued, id != 3);
      }
      expect(queue.items.length, 2);
    },
  );
  test('Removed books never restart queued tasks', () async {
    await queue.setStopped(true);
    await queue.enqueue([job(1), job(2)]);
    await queue.dropBook('book');
    queue = DownloadQueue(db, prepare: prepare);
    await queue.restore({'book'});
    await queue.setStopped(false);
    await queue.idle;
    expect(seen, isEmpty);
  });
}
