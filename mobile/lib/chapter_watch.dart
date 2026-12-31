import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'online.dart';
import 'title_source.dart';

typedef _Row = Map<String, Object?>;
final _chapterNumber = RegExp(r'^\d{1,8}(?:\.\d{1,6})?$');

TitleSource _source(_Row row) =>
    TitleSource.match(Uri.parse(row['url'] as String)) ??
    (throw invalidChapter);
Set<int> _ids(_Row row, String key) =>
    Set<int>.from(jsonDecode(row[key] as String) as List);
String _pack(List<EpisodeRef> rows) =>
    jsonEncode(rows.map((e) => e.pack()).toList());

class WatchState {
  final String book, title, branch, team;
  final TitleSource source;
  final DateTime checked;
  final bool failed;
  final List<EpisodeRef> fresh, entries;
  const WatchState({
    required this.book,
    required this.title,
    required this.branch,
    required this.team,
    required this.source,
    required this.checked,
    required this.failed,
    required this.fresh,
    required this.entries,
  });

  factory WatchState._fromRow(_Row row) {
    final entries = [
      for (final packed in jsonDecode(row['entries'] as String))
        EpisodeRef.unpack(packed),
    ];
    final unread = _ids(row, 'unread');
    return WatchState(
      book: row['book'] as String,
      title: row['title'] as String,
      branch: row['branch'] as String,
      team: row['team'] as String,
      source: _source(row),
      checked: DateTime.fromMillisecondsSinceEpoch(
        row['checked'] as int,
        isUtc: true,
      ),
      failed: row['failed'] == 1,
      fresh: entries.reversed
          .where((e) => !e.locked && unread.contains(e.id))
          .toList(),
      entries: entries,
    );
  }
}

class ChapterWatch {
  final Database _db;
  final DateTime Function() _now;
  final Future<List<EpisodeRef>> Function(TitleSource, String) _fetch;
  ChapterWatch._(this._db, this._now, this._fetch);

  static Future<ChapterWatch> open({
    String path = 'chapter_watch.db',
    DateTime Function()? now,
    Future<List<EpisodeRef>> Function(TitleSource, String)? fetch,
  }) async {
    final db = await openDatabase(
      path,
      version: 1,
      singleInstance: false,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE watches (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          book TEXT NOT NULL UNIQUE,
          title TEXT NOT NULL,
          url TEXT NOT NULL,
          branch TEXT NOT NULL,
          team TEXT NOT NULL,
          checked INTEGER NOT NULL,
          attempted INTEGER NOT NULL,
          request INTEGER NOT NULL DEFAULT 0,
          failed INTEGER NOT NULL DEFAULT 0,
          entries TEXT NOT NULL,
          available TEXT NOT NULL,
          unread TEXT NOT NULL DEFAULT '[]'
        )
      '''),
    );
    return ChapterWatch._(
      db,
      now ?? DateTime.now,
      fetch ?? (source, branch) => Online(source).chapters(branch),
    );
  }

  Future<void> close() => _db.close();

  Future<List<WatchState>> rows() async => (await _db.query(
    'watches',
    orderBy: 'id DESC',
  )).map(WatchState._fromRow).toList();

  // MangaLib returns all translations together. ReManga is already scoped.
  List<EpisodeRef> _selected(
    TitleSource source,
    String branch,
    List<EpisodeRef> all,
  ) {
    if (!RegExp(r'^\d{1,16}$').hasMatch(branch)) throw invalidChapter;
    final result = <int, EpisodeRef>{};
    for (final entry in all) {
      if (entry.branch != branch) {
        if (source.provider.chaptersByBranch) throw invalidChapter;
        continue;
      }
      if (entry.id <= 0 ||
          !_chapterNumber.hasMatch(entry.number) ||
          !_chapterNumber.hasMatch(entry.volume)) {
        throw invalidChapter;
      }
      final previous = result[entry.id];
      if (previous != null &&
          (previous.locked != entry.locked ||
              previous.volume != entry.volume ||
              previous.number != entry.number)) {
        throw invalidChapter;
      }
      result[entry.id] = entry;
    }
    if (result.isEmpty) throw invalidChapter;
    return result.values.toList();
  }

  Future<void> follow(
    String book,
    String title,
    TitleSource source,
    String branch,
    String team,
    List<EpisodeRef> initial,
  ) async {
    final entries = _selected(source, branch, initial);
    final now = _now().millisecondsSinceEpoch;
    final metadata = {
      'title': title,
      'url': source.page.toString(),
      'team': team,
    };
    await _db.transaction((tx) async {
      final rows = await tx.query(
        'watches',
        columns: ['branch', 'url'],
        where: 'book=?',
        whereArgs: [book],
      );
      if (rows.isNotEmpty &&
          rows.single['branch'] == branch &&
          _source(rows.single).key == source.key) {
        await tx.update(
          'watches',
          metadata,
          where: 'book=?',
          whereArgs: [book],
        );
        return;
      }
      // A replacement gets a new id, invalidating requests for the old choice.
      await tx.insert('watches', {
        ...metadata,
        'book': book,
        'branch': branch,
        'checked': now,
        'attempted': now,
        'entries': _pack(entries),
        'available': jsonEncode([
          for (final e in entries)
            if (!e.locked) e.id,
        ]),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> unfollow(String book) async {
    await _db.delete('watches', where: 'book=?', whereArgs: [book]);
  }

  Future<void> mark(String book, [int? id]) async {
    await _db.transaction((tx) async {
      final rows = await tx.query(
        'watches',
        columns: ['available', 'unread'],
        where: 'book=?',
        whereArgs: [book],
      );
      if (rows.isEmpty) return;
      final unread = _ids(rows.single, 'unread');
      if (id == null) {
        unread.clear();
      } else {
        unread.remove(id);
      }
      // Reading a chapter from a manually refreshed list can precede sync.
      await tx.update(
        'watches',
        {
          'unread': jsonEncode(unread.toList()),
          if (id != null)
            'available': jsonEncode(
              (_ids(rows.single, 'available')..add(id)).toList(),
            ),
        },
        where: 'book=?',
        whereArgs: [book],
      );
    });
  }

  Future<int> sync({bool force = false}) async {
    var total = 0;
    final time = _now();
    final due = time.subtract(const Duration(hours: 6)).millisecondsSinceEpoch;
    final rows = await _db.query(
      'watches',
      columns: ['id', 'url', 'branch', 'request'],
      where: force ? null : 'attempted<=?',
      whereArgs: force ? null : [due],
    );
    for (final row in rows) {
      final id = row['id'] as int;
      final request = (row['request'] as int) + 1;
      // Claim the request before network I/O. Only the latest request for this
      // exact subscription can write back, even across Flutter engines.
      final claimed = await _db.update(
        'watches',
        {'request': request, 'attempted': time.millisecondsSinceEpoch},
        where: 'id=? AND request=?',
        whereArgs: [id, request - 1],
      );
      if (claimed == 0) continue;
      try {
        final source = _source(row);
        final branch = row['branch'] as String;
        final entries = _selected(source, branch, await _fetch(source, branch));
        total += await _apply(id, request, entries);
      } catch (_) {
        await _db.update(
          'watches',
          {'failed': 1},
          where: 'id=? AND request=?',
          whereArgs: [id, request],
        );
      }
    }
    return total;
  }

  Future<int> _apply(int id, int request, List<EpisodeRef> entries) =>
      _db.transaction((tx) async {
        final current = await tx.query(
          'watches',
          columns: ['available', 'unread'],
          where: 'id=? AND request=?',
          whereArgs: [id, request],
        );
        if (current.isEmpty) return 0;
        final available = _ids(current.single, 'available');
        final unread = _ids(current.single, 'unread');
        var added = 0;
        for (final entry in entries) {
          if (!entry.locked && available.add(entry.id)) {
            unread.add(entry.id);
            added++;
          }
        }
        await tx.update(
          'watches',
          {
            'entries': _pack(entries),
            'available': jsonEncode(available.toList()),
            'unread': jsonEncode(unread.toList()),
            'checked': _now().millisecondsSinceEpoch,
            'failed': 0,
          },
          where: 'id=?',
          whereArgs: [id],
        );
        return added;
      });
}
