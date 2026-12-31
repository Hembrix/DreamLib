import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class ReadingPoint {
  final String key;
  final int page;
  final String? chapter, branch;
  final int? total;

  const ReadingPoint(
    this.key,
    this.page, {
    this.chapter,
    this.branch,
    this.total,
  });

  String get label => [
    if (chapter != null) 'Глава $chapter',
    'Стр. $page${total == null ? "" : " из $total"}',
  ].join(' · ');
}

// Offset is measured in page heights so it survives viewport changes.
class History extends ChangeNotifier {
  final Map<String, double> positions = {};
  // The SQLite sequence already orders chapters by most recent use.
  // Re-inserting a book moves it to the end, even on a reread.
  final _byBook = <String, String>{};
  String? get last => _byBook.values.lastOrNull;
  Iterable<String> get recentBooks => _byBook.keys.toList().reversed;
  final Future<void> Function(String, double) write;
  SharedPreferences? settings;
  History(this.write);

  static Future<History> open() async {
    if (kIsWeb) {
      final prefs = SharedPreferencesAsync();
      final history = History((id, offset) async {
        await prefs.setDouble('page.$id', offset);
        await prefs.setString('last', id);
      });
      final last = await prefs.getString('last');
      for (final key in await prefs.getKeys()) {
        if (key.startsWith('page.')) {
          history._remember(key.substring(5), await prefs.getDouble(key) ?? 0);
        }
      }
      if (last != null && history.positions.containsKey(last)) {
        history._remember(last, history.positions[last]!);
      }
      history.settings = await SharedPreferences.getInstance();
      return history;
    }
    final db = await openDatabase(
      'dreamlib.db',
      version: 1,
      onCreate: (db, _) => db.execute(
        'CREATE TABLE progress(seq INTEGER PRIMARY KEY AUTOINCREMENT, chapter TEXT UNIQUE, offset REAL NOT NULL)',
      ),
    );
    return fromDatabase(db, await SharedPreferences.getInstance());
  }

  static Future<History> fromDatabase(
    Database db,
    SharedPreferences prefs,
  ) async {
    final history = History((id, offset) async {
      await db.insert('progress', {
        'chapter': id,
        'offset': offset,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    for (final row in await db.query('progress', orderBy: 'seq')) {
      final id = row['chapter'] as String;
      history._remember(id, (row['offset'] as num).toDouble());
    }
    history.settings = prefs;
    return history;
  }

  bool _remember(String id, double offset) {
    if (!offset.isFinite || offset < 0 || id.isEmpty) return false;
    var book = id;
    if (id.startsWith('online/')) {
      final end = id.lastIndexOf('/');
      if (end <= 7 || int.tryParse(id.substring(end + 1)) == null) return false;
      book = id.substring(7, end);
    }
    positions[id] = offset;
    if (last != id) {
      _byBook.remove(book);
      _byBook[book] = id;
    }
    return true;
  }

  // The old reader.lastOnline entry is still useful for the last title
  // opened before upgrading. Never pair another chapter's label with this one.
  List<String>? _details(String book, String id) {
    for (final key in ['reader.chapter.$book', 'reader.lastOnline']) {
      final data = settings?.get(key);
      if (data is List &&
          (data.length == 3 || data.length == 4) &&
          data.first == id &&
          data.every((v) => v is String)) {
        return data.cast<String>();
      }
    }
    return null;
  }

  Future<void> describeChapter(
    String book,
    String id,
    String chapter,
    String branch,
    int? total,
  ) async {
    final prefs = settings;
    if (prefs == null) return;
    try {
      final previous = _details(book, id);
      final values = [
        id,
        chapter,
        total?.toString() ?? previous?[2] ?? '',
        branch,
      ];
      if (!listEquals(previous, values)) {
        await prefs.setStringList('reader.chapter.$book', values);
        if (_byBook[book] == id) notifyListeners();
      }
    } catch (_) {
      // Auxiliary labels are optional. Never block reading on preference I/O.
    }
  }

  ReadingPoint? resumeFor(String book, {int? pageCount}) {
    final id = _byBook[book];
    if (id == null) return null;
    final offset = positions[id];
    if (offset == null) return null;
    final page = offset.floor() + 1;
    final meta = id == book ? null : _details(book, id);
    final total = meta == null ? pageCount : int.tryParse(meta[2]);
    final number = meta?[1];
    final branch = meta?.length == 4 ? meta![3] : null;
    return ReadingPoint(
      id,
      page,
      chapter:
          number != null && RegExp(r'^\d{1,8}(?:\.\d{1,6})?$').hasMatch(number)
          ? number
          : null,
      branch: branch != null && RegExp(r'^\d{1,16}$').hasMatch(branch)
          ? branch
          : null,
      total: total != null && total >= page ? total : null,
    );
  }

  Future<void> pending = Future.value();
  bool failed = false;
  void save(String id, double offset) {
    if (last == id && positions[id] == offset && !failed) return;
    if (!_remember(id, offset)) return;
    notifyListeners();
    pending = pending.then((_) async {
      try {
        await write(id, offset);
        failed = false;
      } catch (_) {
        failed = true;
      }
      notifyListeners();
    });
  }
}
