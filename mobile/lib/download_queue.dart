import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sembast/sembast.dart';

import 'download.dart';
import 'online.dart';
import 'title_source.dart';

class DownloadJob {
  final String book, title;
  final EpisodeRef entry;
  final TitleSource source;
  bool paused, failed;
  String get key => entry.positionKey(book);
  DownloadJob(
    this.book,
    this.title,
    this.source,
    this.entry, {
    this.paused = false,
    this.failed = false,
  });

  Map<String, Object> toMap() => {
    'book': book,
    'title': title,
    'page': source.page.toString(),
    'entry': entry.pack(),
    'paused': paused,
    'failed': failed,
  };
  factory DownloadJob.fromMap(Map row) => DownloadJob(
    row['book'],
    row['title'],
    TitleSource.match(Uri.parse(row['page']))!,
    EpisodeRef.unpack(row['entry']),
    paused: row['paused'] == true,
    failed: row['failed'] == true,
  );
}

Future<Transfer> getChapter(DownloadJob job) async {
  final folder = Directory(
    '${(await bookFolder(job.book)).path}/${job.entry.id}',
  );
  final local = await Transfer.saved(folder);
  if (local != null) return local;
  final pages = await Online(job.source).pages(job.entry);
  final data = Transfer(folder, pages, job.source.page.origin);
  await data.restore();
  return data;
}

// One writer per app. Persist intent before network I/O; after a crash the
// manifest and page files determine the actual resume point.
class DownloadQueue extends ChangeNotifier {
  final Database db;
  final Future<Transfer> Function(DownloadJob) prepare;
  DownloadQueue(this.db, {this.prepare = getChapter});
  final _record = stringMapStoreFactory.store('download_queue').record('v1');
  final _jobs = <DownloadJob>[];
  List<DownloadJob> get items => List.unmodifiable(_jobs);
  final _pending = <String, Future<Transfer>>{};
  final _live = <String, WeakReference<Transfer>>{};
  DownloadJob? current;
  Transfer? transfer;
  bool stopped = false;
  bool _working = false;
  Future<void> _writes = Future.value();
  Completer<void>? _finished;
  Future<void> get idle => _finished?.future ?? Future.value();
  DownloadJob? find(String key) => _jobs.where((j) => j.key == key).firstOrNull;
  bool get empty => _jobs.isEmpty;

  Future<void> restore(Set<String> books) async {
    final row = await _record.get(db);
    if (row == null) return;
    stopped = row['stopped'] == true;
    for (final raw in row['jobs'] as List) {
      try {
        final job = DownloadJob.fromMap(raw);
        if (books.contains(job.book) &&
            !job.entry.locked &&
            job.entry.id > 0 &&
            find(job.key) == null) {
          _jobs.add(job);
        }
      } catch (_) {
        continue;
      }
    }
    await _save();
    _kick();
  }

  Future<void> _save() {
    final snapshot = <String, Object>{
      'stopped': stopped,
      'jobs': [for (final j in _jobs) j.toMap()],
    };
    final result = _writes.then<void>((_) async {
      await _record.put(db, snapshot);
    });
    _writes = result.catchError((Object error) {
      stopped = true;
      transfer?.pause();
      notifyListeners();
    });
    notifyListeners();
    return result;
  }

  Future<int> enqueue(Iterable<DownloadJob> jobs) async {
    final known = _jobs.map((j) => j.key).toSet();
    var count = 0;
    for (final job in jobs) {
      if (job.entry.locked || job.entry.id <= 0 || !known.add(job.key)) {
        continue;
      }
      _jobs.add(job);
      _live[job.key]?.target?.queued = true;
      count++;
    }
    if (count > 0) {
      await _save();
      _kick();
    }
    return count;
  }

  Future<void> setStopped(bool value) async {
    stopped = value;
    if (value) transfer?.pause();
    await _save();
    _kick();
  }

  Future<void> setPaused(DownloadJob job, bool value) async {
    if (!_jobs.contains(job)) return;
    job.paused = value;
    if (value && current == job) transfer?.pause();
    if (!value) job.failed = false;
    _live[job.key]?.target?.queued = !value;
    await _save();
    _kick();
  }

  Future<void> prioritize(DownloadJob job) async {
    if (current == job || !_jobs.remove(job)) return;
    _jobs.insert(
      current != null && _jobs.isNotEmpty && _jobs.first == current ? 1 : 0,
      job,
    );
    await _save();
    _kick();
  }

  Future<void> cancel(DownloadJob job) async {
    if (!_jobs.remove(job)) return;
    if (current == job) transfer?.pause();
    _live[job.key]?.target?.queued = false;
    await _save();
  }

  Future<void> dropBook(String book) async {
    if (current?.book == book) throw StateError('Active download');
    _jobs.removeWhere((j) => j.book == book);
    _live.removeWhere((k, _) => k.startsWith('online/$book/'));
    await _save();
  }

  void forget(String key) => _live.remove(key);

  Future<Transfer> open(DownloadJob job) async {
    final key = job.key;
    final cached = _live[key]?.target;
    // Keep an open reader and a retried download on the same notifier.
    // The reader drops failed transfers on exit to refresh signed page URLs.
    if (cached != null) return cached;
    final loading = _pending[key];
    if (loading != null) return loading;
    final task = _prepare(job);
    _pending[key] = task;
    try {
      return await task;
    } finally {
      _pending.remove(key);
    }
  }

  Future<Transfer> _prepare(DownloadJob job) async {
    final data = await prepare(job);
    _live.removeWhere((_, ref) => ref.target == null);
    _live[job.key] = WeakReference(data);
    final scheduled = find(job.key);
    data.queued = scheduled != null && _eligible(scheduled);
    data.toggleQueue = () async {
      final existing = find(job.key);
      if (existing == null) {
        await enqueue([
          DownloadJob(job.book, job.title, job.source, job.entry),
        ]);
      } else if (existing.failed || existing.paused) {
        await setPaused(existing, false);
      } else if (current == existing) {
        await setPaused(existing, true);
      } else {
        await cancel(existing);
      }
    };
    return data;
  }

  bool _eligible(DownloadJob job) => !job.paused && !job.failed;
  void _kick() {
    if (_working || stopped || !_jobs.any(_eligible)) return;
    _working = true;
    _finished = Completer<void>();
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (!stopped) {
        await _writes;
        if (stopped) break;
        final job = _jobs.where(_eligible).firstOrNull;
        if (job == null) break;
        current = job;
        notifyListeners();
        try {
          final data = await open(job);
          if (!_jobs.contains(job) || job.paused || stopped) continue;
          transfer = data;
          data.addListener(notifyListeners);
          await data.start();
          if (!_jobs.contains(job)) continue;
          if (data.complete && !data.failed) {
            _jobs.remove(job);
            data.queued = false;
          } else if (data.failed) {
            job.failed = true;
            data.queued = false;
          } else if (!job.paused && !stopped && !data.paused) {
            job.paused = true;
          }
        } catch (_) {
          job.failed = true;
          _live[job.key]?.target?.queued = false;
        } finally {
          transfer?.removeListener(notifyListeners);
          current = null;
          transfer = null;
          await _save();
        }
      }
    } catch (_) {
      stopped = true;
      notifyListeners();
    } finally {
      _working = false;
      _finished?.complete();
      _kick();
    }
  }
}
