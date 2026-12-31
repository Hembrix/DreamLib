import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sembast/blob.dart';
import 'package:sembast/sembast.dart';

import 'anilibria.dart';
import 'anime_providers.dart';
import 'anime_watch.dart';
import 'dream_cast.dart';

class Viewing {
  final int position, length, updated;
  final bool finished;
  const Viewing(this.position, this.length, this.updated, this.finished);
  double get fraction => finished
      ? 1
      : length <= 0
      ? 0
      : (position / length).clamp(0, 1);
  static Viewing? parse(Object? raw) {
    if (raw is! List ||
        raw.length != 4 ||
        raw[0] is! int ||
        raw[1] is! int ||
        raw[2] is! int ||
        raw[3] is! bool) {
      return null;
    }
    return Viewing(raw[0], raw[1], raw[2], raw[3]);
  }
}

String videoTime(int seconds) {
  final duration = Duration(seconds: seconds.clamp(0, 86400));
  String two(int value) => value.toString().padLeft(2, '0');
  return [
    if (duration.inHours > 0) duration.inHours.toString(),
    two(duration.inMinutes % 60),
    two(duration.inSeconds % 60),
  ].join(':');
}

/// Playback lives in a non-exported activity in this APK. The native side
/// checkpoints on stop and periodically, even while Flutter is paused for PiP.
class DreamPlayer {
  static const _channel = MethodChannel('app.dreamlib/video');
  const DreamPlayer();
  Future<Map<String, Viewing>> progress(Iterable<String> ids) async {
    if (ids.isEmpty) return {};
    try {
      final rows = await _channel.invokeMapMethod<String, dynamic>(
        'progress',
        ids.toList(),
      );
      return {
        for (final e in (rows ?? <String, dynamic>{}).entries)
          e.key: ?Viewing.parse(e.value),
      };
    } on MissingPluginException {
      return {};
    }
  }

  Future<void> mark(String series, AnimeEpisode episode, bool seen) =>
      _channel.invokeMethod('mark', {
        'series': series,
        'episode': episode.id,
        'duration': episode.duration * 1000,
        'seen': seen,
      });
  Future<void> play(AnimeRelease release, AnimeEpisode episode) async {
    if (release.blocked || episode.streams.isEmpty) {
      throw const FormatException(
        'Источник не предоставил поток для этой серии',
      );
    }
    final start = release.episodes.indexWhere((e) => e.id == episode.id);
    if (start < 0 || release.episodes[start].streams.isEmpty) {
      throw const FormatException('Серия недоступна');
    }
    await _channel.invokeMethod<void>('play', {
      'id': release.info.id,
      'source': release.info.source.id,
      'title': release.info.title,
      'index': start,
      'episodes': [
        for (final e in release.episodes) e.playback(release.info.id),
      ],
    });
  }
}

class SavedAnime {
  final AnimeRelease release;
  final Uint8List? cover;
  final int added;
  const SavedAnime(this.release, this.cover, this.added);
}

class AnimeLibrary extends ChangeNotifier {
  final Database db;
  final AniLibria api;
  final DreamPlayer player;
  final DreamCast dream;
  late final providers = AnimeProviders(api: api, dream: dream);
  final AnimeWatch? watch;
  Map<String, AnimeWatchState> subscriptions = {};
  int get fresh => subscriptions.values.fold(0, (n, s) => n + s.fresh.length);
  AnimeSource source = AnimeSource.libria;
  AnimeLibrary(
    this.db, {
    this.api = const AniLibria(),
    this.dream = const DreamCast(),
    this.player = const DreamPlayer(),
    this.watch,
  });

  Future<AnimeRelease> resolve(AnimeLink link) => providers.resolve(link);

  Future<AnimeRelease> refresh(AnimeSummary info) => providers.refresh(info);

  final _store = stringMapStoreFactory.store('anime_v1');
  Map<String, SavedAnime> items = {};
  Map<String, Viewing> _progress = {};
  bool loaded = false;
  int _revision = 0;
  Viewing? position(String id, String episode) => _progress['$id/$episode'];
  int watched(AnimeRelease data) => data.episodes
      .where((e) => position(data.info.key, e.id)?.finished == true)
      .length;
  bool caughtUp(AnimeRelease data) =>
      data.awaitingEpisodes &&
      data.episodes.isNotEmpty &&
      watched(data) == data.episodes.length;
  AnimeEpisode? last(AnimeRelease data) {
    AnimeEpisode? last;
    int time = -1;
    for (final ep in data.episodes) {
      final viewed = position(data.info.key, ep.id);
      if (viewed != null && viewed.updated > time) {
        time = viewed.updated;
        last = ep;
      }
    }
    return last;
  }

  int lastTime(AnimeRelease data) {
    final episode = last(data);
    return episode == null ? 0 : position(data.info.key, episode.id)!.updated;
  }

  AnimeEpisode? resume(AnimeRelease data) {
    final recent = last(data);
    if (recent == null) return data.episodes.firstOrNull;
    bool seen(AnimeEpisode e) =>
        position(data.info.key, e.id)?.finished == true;
    if (!seen(recent)) return recent;
    return data.episodes
            .skip(data.episodes.indexOf(recent) + 1)
            .where((e) => !seen(e))
            .firstOrNull ??
        data.episodes.where((e) => !seen(e)).firstOrNull;
  }

  Future<void> reload() async {
    final revision = ++_revision;
    final tracked = await watch?.rows() ?? <String, AnimeWatchState>{};
    final rows = await _store.find(db);
    final next = <String, SavedAnime>{};
    for (final record in rows) {
      try {
        final row = record.value;
        final release =
            tracked[record.key]?.release ??
            AnimeRelease.fromMap(
              row['data'] as Map,
              expected: record.key,
              cached: true,
            );
        next[release.info.key] = SavedAnime(
          release,
          (row['poster'] as Blob?)?.bytes,
          row['time'] as int,
        );
      } catch (_) {
        // A malformed old row must not hide valid shows.
        continue;
      }
    }
    final history = await player.progress(next.keys);
    if (revision != _revision) return;
    tracked.removeWhere((key, _) => !next.containsKey(key));
    for (final state in tracked.values) {
      final seen = state.fresh
          .where(
            (episode) => history['${state.key}/$episode']?.finished == true,
          )
          .toList();
      if (seen.isEmpty) continue;
      await watch!.dismiss(state.key, seen);
      state.fresh.removeAll(seen);
    }
    if (revision != _revision) return;
    subscriptions = tracked;
    items = next;
    _progress = history;
    loaded = true;
    notifyListeners();
  }

  Future<void> save(AnimeRelease data, {bool refresh = false}) async {
    await _write(data, refresh: refresh);
    await reload();
  }

  Future<bool> _write(
    AnimeRelease data, {
    required bool refresh,
    int? added,
  }) async {
    final id = data.info.key;
    final record = _store.record(id);
    final old = items[id];
    final cover =
        old?.cover != null && old!.release.info.poster == data.info.poster
        ? old.cover
        : await providers[data.info.source].cover(data.info);
    final stored = await db.transaction((tx) async {
      final prior = await record.get(tx);
      if (refresh && prior == null) return false;
      if (added != null && prior?['time'] != added) return false;
      await record.put(tx, {
        ...?prior,
        'time': prior?['time'] ?? DateTime.now().millisecondsSinceEpoch,
        'data': data.toMap(),
        if (cover != null) 'poster': Blob(cover),
      });
      return true;
    });
    if (stored) await watch?.update(data);
    return stored;
  }

  /// Refresh the requested titles only. Each site has one sequential queue,
  /// so a slow server doesn't block the others or receive a burst of calls.
  Future<List<SavedAnime>> refreshSaved(
    Iterable<SavedAnime> selection, {
    required bool Function() stopped,
    required void Function(int) progress,
  }) async {
    final bySite = <AnimeSource, List<SavedAnime>>{};
    final seen = <String>{};
    for (final item in selection) {
      final info = item.release.info;
      if (seen.add(info.key)) (bySite[info.source] ??= []).add(item);
    }
    final failures = <SavedAnime>[];
    final groups = bySite.values.iterator;
    var done = 0;
    var changed = false;

    Future<void> runSite() async {
      while (!stopped() && groups.moveNext()) {
        final group = groups.current;
        for (final item in group) {
          if (stopped()) return;
          final info = item.release.info;
          try {
            if (items[info.key]?.added != item.added) continue;
            final latest = await refresh(info);
            if (await _write(latest, refresh: true, added: item.added)) {
              changed = true;
            }
          } catch (_) {
            if (items[info.key]?.added == item.added) failures.add(item);
          } finally {
            progress(++done);
          }
        }
      }
    }

    await Future.wait([
      for (var n = 0; n < bySite.length && n < 3; n++) runSite(),
    ]);
    if (changed) await reload();
    return failures;
  }

  Future<void> follow(AnimeRelease data) async {
    if (watch == null) return;
    if (!items.containsKey(data.info.key)) await save(data);
    await watch!.follow(data);
    await reload();
  }

  Future<void> unfollow(String id) async {
    final last = await watch?.unfollow(id);
    if (last != null) {
      await _store.record(id).update(db, {'data': last.toMap()});
    }
    await reload();
  }

  Future<void> dismiss(String id, Iterable<String> episodes) async {
    await watch?.dismiss(id, episodes);
    await reload();
  }

  Future<int> check({bool force = false}) async {
    final added = await watch?.sync(force: force) ?? 0;
    await reload();
    return added;
  }

  Future<void> remove(String id) async {
    await watch?.unfollow(id);
    await _store.record(id).delete(db);
    await reload();
  }

  Future<void> mark(AnimeRelease data, AnimeEpisode episode, bool seen) async {
    await player.mark(data.info.key, episode, seen);
    await reload();
  }

  Future<void> play(AnimeRelease data, AnimeEpisode episode) async {
    try {
      await player.play(data, episode);
    } finally {
      await reload();
    }
  }
}
