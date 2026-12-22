import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'anilibria.dart';
import 'dream_cast.dart';

typedef _Row = Map<String, Object?>;

Set<String> _ids(_Row row, String name) =>
    Set<String>.from(jsonDecode(row[name] as String) as List);

String _pack(Iterable<String> items) => jsonEncode(items.toList());

AnimeRelease _release(_Row row) => AnimeRelease.fromMap(
  jsonDecode(row['data'] as String) as Map,
  expected: row['series'] as String,
  cached: true,
);

class AnimeWatchState {
  final AnimeRelease release;
  final DateTime checked;
  final bool failed;
  final Set<String> fresh;
  String get key => release.info.key;
  const AnimeWatchState(this.release, this.checked, this.failed, this.fresh);
  factory AnimeWatchState._read(_Row row) => AnimeWatchState(
    _release(row),
    DateTime.fromMillisecondsSinceEpoch(row['checked'] as int, isUtc: true),
    row['failed'] == 1,
    _ids(row, 'fresh'),
  );
}

/// WorkManager and the UI have separate Flutter engines. Only this small SQLite
/// snapshot is shared. Stream URLs and viewing progress never enter the worker.
class AnimeWatch {
  final Database _db;
  final DateTime Function() _now;
  final Future<AnimeRelease> Function(AnimeSummary) _fetch;
  AnimeWatch._(this._db, this._now, this._fetch);

  static Future<AnimeWatch> open({
    String path = 'anime_watch.db',
    DateTime Function()? now,
    Future<AnimeRelease> Function(AnimeSummary)? fetch,
  }) async {
    final db = await openDatabase(
      path,
      version: 1,
      singleInstance: false,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE anime (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          series TEXT NOT NULL UNIQUE,
          data TEXT NOT NULL,
          known TEXT NOT NULL,
          fresh TEXT NOT NULL DEFAULT '[]',
          checked INTEGER NOT NULL,
          attempted INTEGER NOT NULL,
          active INTEGER NOT NULL,
          failed INTEGER NOT NULL DEFAULT 0,
          request INTEGER NOT NULL DEFAULT 0
        )
      '''),
    );
    return AnimeWatch._(
      db,
      now ?? DateTime.now,
      fetch ??
          (info) => info.source == AnimeSource.dreamCast
              ? const DreamCast().release(info.alias)
              : const AniLibria().release(info.id.toString()),
    );
  }

  Future<void> close() => _db.close();

  Future<Map<String, AnimeWatchState>> rows() async {
    final result = <String, AnimeWatchState>{};
    for (final row in await _db.query('anime', orderBy: 'id DESC')) {
      try {
        final item = AnimeWatchState._read(row);
        result[item.key] = item;
      } catch (_) {
        // Keep other subscriptions usable if an old record is corrupt.
      }
    }
    return result;
  }

  Map<String, Object> _snapshot(AnimeRelease release) {
    final time = _now().millisecondsSinceEpoch;
    return {
      'data': jsonEncode(release.toMap()),
      'checked': time,
      'attempted': time,
      'active': release.awaitingEpisodes ? 1 : 0,
      'failed': 0,
    };
  }

  Future<void> follow(AnimeRelease initial) async {
    await _db.insert('anime', {
      'series': initial.info.key,
      'known': _pack(initial.episodes.map((e) => e.id)),
      ..._snapshot(initial),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<AnimeRelease?> unfollow(String series) => _db.transaction((tx) async {
    final snapshot = await tx.query(
      'anime',
      where: 'series=?',
      whereArgs: [series],
    );
    if (snapshot.isEmpty) return null;
    await tx.delete('anime', where: 'series=?', whereArgs: [series]);
    return _release(snapshot.single);
  });

  // Dismissing an update is independent of marking an episode watched.
  Future<void> dismiss(String series, Iterable<String> episodes) =>
      _db.transaction((tx) async {
        final rows = await tx.query(
          'anime',
          columns: ['fresh', 'known'],
          where: 'series=?',
          whereArgs: [series],
        );
        if (rows.isEmpty) return;
        final row = rows.single;
        final ids = episodes.toSet();
        await tx.update(
          'anime',
          {
            'fresh': _pack(_ids(row, 'fresh')..removeAll(ids)),
            'known': _pack(_ids(row, 'known')..addAll(ids)),
          },
          where: 'series=?',
          whereArgs: [series],
        );
      });

  /// A refresh from a release page also counts as a successful check and
  /// invalidates older network requests which may still be in flight.
  Future<int> update(AnimeRelease release, {int? id, int? request}) =>
      _db.transaction((tx) async {
        final rows = await tx.query(
          'anime',
          columns: ['id', 'request', 'fresh', 'known'],
          where: 'series=?',
          whereArgs: [release.info.key],
        );
        if (rows.isEmpty) return 0;
        final row = rows.single;
        if (id != null && (row['id'] != id || row['request'] != request)) {
          return 0;
        }
        final current = release.episodes.map((e) => e.id).toSet();
        final known = _ids(row, 'known');
        final added = current.difference(known);
        final fresh = _ids(row, 'fresh').intersection(current)..addAll(added);
        await tx.update(
          'anime',
          {
            ..._snapshot(release),
            'fresh': _pack(fresh),
            'known': _pack(known..addAll(current)),
            'request': (row['request'] as int) + 1,
          },
          where: 'id=?',
          whereArgs: [row['id']],
        );
        return added.length;
      });

  Future<int> sync({bool force = false}) async {
    final time = _now().millisecondsSinceEpoch;
    final due = time - const Duration(hours: 6).inMilliseconds;
    final rows = await _db.query(
      'anime',
      where: force ? null : 'active=1 AND attempted<=?',
      whereArgs: force ? null : [due],
      orderBy: 'attempted ASC, id ASC',
    );
    var count = 0;
    for (final row in rows) {
      final id = row['id'] as int, request = (row['request'] as int) + 1;
      final claimed = await _db.update(
        'anime',
        {'request': request, 'attempted': time},
        where: 'id=? AND request=?',
        whereArgs: [id, request - 1],
      );
      if (claimed == 0) continue;
      try {
        final release = await _fetch(_release(row).info);
        if (release.info.key != row['series']) {
          throw const FormatException('Другой релиз');
        }
        count += await update(release, id: id, request: request);
      } catch (_) {
        await _db.update(
          'anime',
          {'failed': 1},
          where: 'id=? AND request=?',
          whereArgs: [id, request],
        );
      }
    }
    return count;
  }
}
