import 'package:dreamlib/android_subscriptions.dart';
import 'package:dreamlib/android_updates.dart';
import 'package:dreamlib/feeds.dart';
import 'package:dreamlib/shelf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart' as memory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class Source implements SeriesSource {
  final String number;
  Source(this.number);
  @override
  String get key => 's$number';
  @override
  Uri get series => Uri.parse('https://example.com/$number');
  int requests = 0;
  bool offline = false;
  int count = 1;
  DateTime time = DateTime.utc(2026, 1, 1);
  @override
  Future<Feed> fetch() async {
    requests++;
    if (offline) throw Exception('offline');
    return Feed(key, [
      for (var i = count; i > 0; i--) Episode('$i', 'Episode $i', series),
    ], time);
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late AndroidSubscriptions db;
  late Shelf shelf;
  late Source a, b;
  setUp(() async {
    db = await AndroidSubscriptions.open(path: inMemoryDatabasePath);
    shelf = Shelf(
      await memory.databaseFactoryMemory.openDatabase('test-background'),
      subscriptions: db,
    );
    a = Source('1');
    b = Source('2');
    await shelf.subscribe(a, 'First');
    await shelf.subscribe(b, 'Second');
  });
  tearDown(() async {
    await db.db.close();
    await shelf.db.close();
    await memory.databaseFactoryMemory.deleteDatabase('test-background');
  });
  test('Checks only when due and counts each new episode once', () async {
    final now = a.time.add(period);
    a.time = now;
    b.time = now;
    a.count = 3;
    b.offline = true;
    Source resolve(Uri uri) => uri == a.series ? a : b;
    expect(
      await syncDue(
        db,
        now.subtract(const Duration(minutes: 1)),
        resolve: resolve,
      ),
      0,
    );
    expect(a.requests, 1);
    expect(await syncDue(db, now, resolve: resolve), 2);
    expect(await syncDue(db, now, resolve: resolve), 0);
    await shelf.reload();
    final item = shelf.items.firstWhere((i) => i.id == a.key);
    expect(item.feed!.fresh, 2);
    expect(item.title, 'First');
    await shelf.mark(item, '3');
    expect(shelf.items.firstWhere((i) => i.id == a.key).feed!.fresh, 1);
    expect(
      shelf.items.firstWhere((i) => i.id == b.key).feed!.episodes.length,
      1,
    );
  });
  test('Concurrent updates and unsubscribe are idempotent', () async {
    a.count = 2;
    final fetched = await a.fetch();
    Future<int> apply() => db.edit(a.key, (old) => fetched.merge(old));
    final result = await Future.wait([apply(), apply()]);
    expect(result.reduce((x, y) => x + y), 1);
    await shelf.remove(shelf.items.firstWhere((i) => i.id == a.key));
    expect(await apply(), 0);
    expect(shelf.items.single.id, b.key);
  });
  test('A delayed refresh preserves read state and local status', () async {
    a.count = 2;
    await shelf.refresh(a);
    final item = shelf.items.firstWhere((i) => i.id == a.key);
    expect(item.feed!.fresh, 1);
    a.count = 3;
    final incoming = await a.fetch();
    await shelf.mark(item, '2');
    await shelf.status(item, 'Читаю');
    expect(await db.edit(item.id, incoming.merge), 1);
    await shelf.reload();
    final updated = shelf.items.firstWhere((i) => i.id == a.key);
    expect(updated.status, 'Читаю');
    expect(updated.feed!.episodes.where((e) => e.fresh).single.id, '3');
  });
}
