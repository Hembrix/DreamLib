import 'dart:convert';

import 'title_source.dart';
import 'library_query.dart';
import 'download_queue.dart';
import 'chapter_watch.dart';
import 'anime_library.dart';
import 'anime_watch.dart';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sembast/blob.dart';
import 'package:sembast_web/sembast_web.dart';

import 'native.dart' if (dart.library.js_interop) 'browser.dart';

const maxArchive = 32 * 1024 * 1024;

Uri parseLink(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.host.contains('.') ||
      uri.userInfo.isNotEmpty ||
      uri.host.contains('%') ||
      uri.host.contains(' ') ||
      input.contains('\\')) {
    throw const FormatException('Введите полную ссылку https://…');
  }
  return uri;
}

String orderKey(String path) => path.toLowerCase().replaceAllMapped(
  RegExp(r'\d+'),
  (m) => m[0]!.padLeft(24, '0'),
);

List<ArchiveFile> unpack(Uint8List data) {
  if (data.length > maxArchive) {
    throw const FormatException('Архив больше 32 МБ');
  }
  final archive = ZipDecoder().decodeBytes(data, verify: true);
  if (archive.length > 600) {
    throw const FormatException('В архиве больше 600 записей');
  }
  final pages = <ArchiveFile>[];
  var total = 0;
  for (final entry in archive) {
    final path = entry.name.replaceAll('\\', '/');
    total += entry.size;
    if (path.startsWith('/') ||
        path.contains(':') ||
        path.split('/').contains('..') ||
        entry.isSymbolicLink ||
        entry.size < 0 ||
        entry.size > 12 * 1024 * 1024 ||
        total > 64 * 1024 * 1024) {
      throw const FormatException(
        'Недопустимый путь или размер файла в архиве',
      );
    }
    if (entry.isFile &&
        !path.startsWith('__MACOSX/') &&
        !path.split('/').last.startsWith('.') &&
        RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false).hasMatch(path)) {
      pages.add(entry);
    }
  }
  if (pages.isEmpty) {
    throw const FormatException('В CBZ нет страниц PNG, JPEG или WebP');
  }
  pages.sort((a, b) => orderKey(a.name).compareTo(orderKey(b.name)));
  return pages;
}

class Item {
  final String id, title;
  final Uri? link;
  final Uint8List? bytes;
  final int count;
  final String status;
  final Uint8List? cover;
  final TitleInfo? info;
  final List<Uri> chapters;
  TitleSource? get source => link == null ? null : TitleSource.match(link!);
  const Item(
    this.id,
    this.title, {
    this.link,
    this.bytes,
    this.cover,
    this.info,
    this.chapters = const [],
    this.count = 0,
    this.status = 'В планах',
  });
  bool matches(String query) => matchesQuery(LibraryQuery(query));

  bool matchesQuery(LibraryQuery query) {
    if (query.empty) return true;
    final titleSource = source;
    return query.matches([
      title,
      link?.host ?? 'CBZ ZIP С устройства',
      if (titleSource != null) ...[
        titleSource.slug,
        ...titleSource.provider.searchTerms,
      ],
      if (info case final data?) ...[
        data.name,
        ...data.genres,
        ...data.branches,
        ...data.translations.values,
      ],
    ]);
  }
}

class Shelf extends ChangeNotifier {
  final Database db;
  final bool android;
  final ChapterWatch? watch;
  final AnimeWatch? animeWatch;
  late final AnimeLibrary anime = AnimeLibrary(db, watch: animeWatch);
  List<WatchState> watched = [];
  Shelf(this.db, {this.android = false, this.watch, this.animeWatch});
  WatchState? watchedBook(String id) =>
      watched.where((w) => w.book == id).firstOrNull;
  Future<void> reloadWatched() async {
    watched = await watch?.rows() ?? [];
    notifyListeners();
  }

  late final queue = DownloadQueue(db);
  final store = stringMapStoreFactory.store('books');
  List<Item> items = [];
  static Future<Shelf> open() async {
    final db = kIsWeb
        ? await databaseFactoryWeb.openDatabase('dreamlib-books')
        : await nativeDatabase((await getApplicationSupportDirectory()).path);
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final shelf = Shelf(
      db,
      android: android,
      watch: android ? await ChapterWatch.open() : null,
      animeWatch: android ? await AnimeWatch.open() : null,
    );
    await shelf.reload();
    if (android) await shelf.anime.reload();
    await shelf.queue.restore(
      shelf.items.where((i) => i.source != null).map((i) => i.id).toSet(),
    );
    return shelf;
  }

  Future<void> reload() async {
    watched = await watch?.rows() ?? [];
    final records = await store.find(
      db,
      finder: Finder(sortOrders: [SortOrder('time', false)]),
    );
    // Older builds stored feed subscriptions alongside books. Leave their
    // records untouched and keep them out of the library on upgrade.
    items = records.where((r) => r.value['feed'] == null).map((r) {
      final v = r.value;
      return Item(
        r.key,
        v['title'] as String,
        link: v['url'] == null ? null : parseLink(v['url'] as String),
        bytes: (v['file'] as Blob?)?.bytes,
        cover: (v['cover'] as Blob?)?.bytes,
        info: v['info'] == null ? null : TitleInfo.fromMap(v['info'] as Map),
        chapters: [
          for (final link in (v['chapters'] as List? ?? const []))
            parseLink(link as String),
        ],
        count: v['count'] as int? ?? 0,
        status: v['status'] as String,
      );
    }).toList();
    notifyListeners();
  }

  Future<bool> add(
    String title, {
    Uri? link,
    Uint8List? bytes,
    Uint8List? cover,
    int count = 0,
  }) async {
    final id = sha256.convert(bytes ?? utf8.encode(link.toString())).toString();
    final added = await store.record(id).add(db, {
      'title': title.trim().isEmpty
          ? link?.host ?? 'Без названия'
          : title.trim(),
      'time': DateTime.now().millisecondsSinceEpoch,
      'status': 'В планах',
      if (link != null) 'url': link.toString(),
      if (bytes != null) 'file': Blob(bytes),
      if (cover != null) 'cover': Blob(cover),
      'count': count,
    });
    await reload();
    return added != null;
  }

  Future<Item?> saveTitle(
    TitleSource source, {
    String alias = '',
    TitleInfo? info,
    Uint8List? cover,
    String? refreshId,
  }) async {
    final old = items
        .where(
          (i) => refreshId != null
              ? i.id == refreshId
              : i.source?.key == source.key,
        )
        .firstOrNull;
    if (refreshId != null && old == null) return null;
    final id = old?.id ?? source.key;
    final record = store.record(id);
    await db.transaction((tx) async {
      final previous = await record.get(tx);
      if (refreshId != null && previous == null) return;
      final links = <String, String>{};
      void remember(Uri? url) {
        if (url == null || TitleSource.match(url)?.chapter == null) return;
        links[url.path] = url.toString();
      }

      remember(old?.link);
      for (final url in (previous?['chapters'] as List? ?? const [])) {
        remember(parseLink(url));
      }
      remember(source.original);
      final label = alias.trim().isNotEmpty
          ? alias.trim()
          : previous?['alias'] as String? ??
                (old?.info == null &&
                        old?.title != old?.link?.host &&
                        old?.title != source.slug
                    ? old?.title
                    : null);
      await record.put(tx, {
        ...?previous,
        'url': source.page.toString(),
        'title': label ?? info?.name ?? old?.title ?? source.slug,
        'alias': ?label,
        'time': previous?['time'] ?? DateTime.now().millisecondsSinceEpoch,
        'status': previous?['status'] ?? 'В планах',
        'chapters': links.values.toList(),
        if (info != null) 'info': info.toMap(),
        if (cover != null) 'cover': Blob(cover),
      });
    });
    await reload();
    return items.where((i) => i.id == id).firstOrNull;
  }

  Future<void> status(Item item, String value) async {
    await store.record(item.id).update(db, {'status': value});
    await reload();
  }

  Future<void> remove(Item item) async {
    if (item.source != null) await watch?.unfollow(item.id);
    await store.record(item.id).delete(db);
    await reload();
  }
}
