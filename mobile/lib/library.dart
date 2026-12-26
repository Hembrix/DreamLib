import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

// Offset is measured in page heights so it survives viewport changes.
class History extends ChangeNotifier {
  final Map<String, double> positions = {};
  String? last;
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
      history.last = await prefs.getString('last');
      for (final key in await prefs.getKeys()) {
        if (key.startsWith('page.')) {
          history.positions[key.substring(5)] = await prefs.getDouble(key) ?? 0;
        }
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
    final history = History((id, offset) async {
      await db.insert('progress', {
        'chapter': id,
        'offset': offset,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    for (final row in await db.query('progress', orderBy: 'seq')) {
      final id = row['chapter'] as String;
      history.last = id;
      history.positions[id] = (row['offset'] as num).toDouble();
    }
    history.settings = await SharedPreferences.getInstance();
    return history;
  }

  Future<void> pending = Future.value();
  bool failed = false;
  void save(String id, double offset) {
    if (last == id && positions[id] == offset && !failed) return;
    last = id;
    positions[id] = offset;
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
