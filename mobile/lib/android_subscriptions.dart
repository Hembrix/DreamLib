import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'feeds.dart';

// The background engine never opens the file containing the user's CBZs.
class AndroidSubscriptions {
  final Database db;
  AndroidSubscriptions(this.db);
  static Future<AndroidSubscriptions> open({
    String path = 'subscriptions.db',
  }) async => AndroidSubscriptions(
    await openDatabase(
      path,
      version: 1,
      onCreate: (db, _) => db.execute(
        'CREATE TABLE subscriptions (id TEXT PRIMARY KEY, title TEXT NOT NULL, url TEXT NOT NULL, status TEXT NOT NULL, time INTEGER NOT NULL, feed TEXT NOT NULL)',
      ),
    ),
  );

  Future<List<Map<String, Object?>>> rows() async => [
    for (final r in await db.query('subscriptions', orderBy: 'time DESC'))
      {...r, 'feed': jsonDecode(r['feed'] as String)},
  ];

  Future<bool> add(String key, Map<String, Object?> row) async =>
      db.transaction((tx) async {
        if ((await tx.query(
          'subscriptions',
          columns: ['id'],
          where: 'id=?',
          whereArgs: [key],
        )).isNotEmpty) {
          return false;
        }
        await tx.insert('subscriptions', {
          'id': key,
          'title': row['title'],
          'url': row['url'],
          'status': row['status'],
          'time': row['time'],
          'feed': jsonEncode(row['feed']),
        });
        return true;
      });

  Future<void> status(String key, String status) async {
    await db.update(
      'subscriptions',
      {'status': status},
      where: 'id=?',
      whereArgs: [key],
    );
  }

  Future<void> remove(String key) async {
    await db.delete('subscriptions', where: 'id=?', whereArgs: [key]);
  }

  // Re-read after the HTTP request so a concurrent mark-read or unsubscribe wins.
  Future<int> edit(String key, Feed Function(Feed) change) =>
      db.transaction((tx) async {
        final result = await tx.query(
          'subscriptions',
          where: 'id=?',
          whereArgs: [key],
        );
        if (result.isEmpty) return 0;
        final old = Feed.fromMap(jsonDecode(result.single['feed'] as String));
        final next = change(old);
        await tx.update(
          'subscriptions',
          {'feed': jsonEncode(next.toMap())},
          where: 'id=?',
          whereArgs: [key],
        );
        return next.episodes.length - old.episodes.length;
      });
}
