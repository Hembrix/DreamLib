import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'online.dart';

Future<Directory> bookFolder(String book) async {
  final base = await getApplicationSupportDirectory();
  return Directory(
    '${base.path}/downloads/${sha256.convert(utf8.encode(book))}',
  );
}

Future<Uint8List> pageBytes(PageSpec part, String origin) async {
  final client = http.Client();
  try {
    final bytes = await readPublic(
      client,
      part.url,
      origin,
      limit: 16 * 1024 * 1024,
      image: true,
    );
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width * descriptor.height > 48000000) {
          throw invalidChapter;
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
    return bytes;
  } finally {
    client.close();
  }
}

// Only finished files are visible to the reader. A process kill can leave
// a .part file, which is overwritten on the next attempt.
class Transfer extends ChangeNotifier {
  final Directory folder;
  final List<PageSpec> pages;
  final String origin;
  final Future<Uint8List> Function(PageSpec, String) load;
  static Transfer? active;
  static final changes = ValueNotifier(0);
  bool running = false, paused = false, failed = false;
  bool prefix = false;
  Future<void> Function()? toggleQueue;
  bool _queued = false;
  bool get queued => _queued;
  set queued(bool value) {
    if (value == _queued) return;
    _queued = value;
    changes.value++;
  }

  int ready = 0;
  bool get complete => ready == pages.length;
  Transfer(this.folder, this.pages, this.origin, {this.load = pageBytes});
  File page(int index) => File('${folder.path}/$index.img');
  File get meta => File('${folder.path}/pages.json');
  File get done => File('${folder.path}/done');

  static Future<Transfer?> saved(
    Directory folder, {
    bool allowPartial = false,
  }) async {
    if (!await File('${folder.path}/pages.json').exists()) return null;
    try {
      final rows = jsonDecode(
        await File('${folder.path}/pages.json').readAsString(),
      ) as List;
      if (rows.isEmpty || rows.length > 600) return null;
      // URLs are never stored. A finished chapter reads entirely from disk.
      final data = Transfer(folder, [
        for (final row in rows) PageSpec(Uri(), row[0], row[1]),
      ], '');
      for (int i = 0; i < rows.length; i++) {
        if (!await data.page(i).exists() || await data.page(i).length() == 0) {
          if (await data.done.exists()) await data.done.delete();
          if (allowPartial && i > 0) {
            return Transfer(folder, data.pages.take(i).toList(), '')
              ..ready = i
              ..prefix = true;
          }
          return null;
        }
      }
      data.ready = rows.length;
      if (!await data.done.exists()) await data.done.create();
      return data;
    } catch (_) {
      return null;
    }
  }

  String get manifest => jsonEncode([
    for (final p in pages)
      [p.width, p.height, sha256.convert(utf8.encode(p.url.path)).toString()],
  ]);

  Future<void> restore() async {
    if (!await meta.exists() || await meta.readAsString() != manifest) return;
    while (ready < pages.length &&
        await page(ready).exists() &&
        await page(ready).length() > 0) {
      ready++;
    }
    if (complete && !await done.exists()) await done.create();
  }

  void pause() {
    paused = true;
    notifyListeners();
  }

  void update() {
    notifyListeners();
    changes.value++;
  }

  Future<void> start() async {
    if (running || complete || active != null) return;
    running = true;
    active = this;
    paused = false;
    failed = false;
    update();
    try {
      await folder.create(recursive: true);
      if (!await meta.exists() || await meta.readAsString() != manifest) {
        if (await done.exists()) await done.delete();
        await for (final f in folder.list(followLinks: false)) {
          if (f is File && f.path.endsWith('.img')) await f.delete();
        }
        ready = 0;
        await meta.writeAsString(manifest, flush: true);
      }
      while (ready < pages.length && !paused) {
        final bytes = await load(pages[ready], origin);
        if (bytes.isEmpty) throw invalidChapter;
        final target = page(ready);
        final temp = File('${target.path}.part');
        await temp.writeAsBytes(bytes, flush: true);
        await temp.rename(target.path);
        ready++;
        update();
      }
      if (complete) await done.create();
    } catch (_) {
      failed = true;
    } finally {
      running = false;
      active = null;
      update();
    }
  }
}

class DownloadButton extends StatelessWidget {
  final Transfer transfer;
  const DownloadButton(this.transfer, {super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Transfer.changes,
    builder: (context, _, _) {
      final t = transfer;
      final waiting = t.queued && !t.running;
      return Tooltip(
        message: t.prefix
            ? 'Доступна только часть главы'
            : t.complete
            ? 'Глава скачана'
            : waiting
            ? 'Убрать из очереди'
            : t.running
            ? 'Приостановить загрузку'
            : t.failed
            ? 'Загрузка прервалась. Продолжить'
            : t.ready > 0
            ? 'Продолжить загрузку'
            : 'Скачать главу с первой страницы',
        child: TextButton.icon(
          onPressed: t.complete
              ? null
              : t.toggleQueue ?? (t.running ? t.pause : t.start),
          icon: Icon(
            t.complete
                ? Icons.offline_pin_outlined
                : t.running
                ? Icons.pause
                : t.failed
                ? Icons.refresh
                : Icons.download_outlined,
            size: 20,
          ),
          label: Text(
            t.prefix
                ? 'Часть'
                : t.complete
                ? 'Офлайн'
                : waiting
                ? 'В очереди'
                : '${t.ready}/${t.pages.length}',
          ),
        ),
      );
    },
  );
}

class OnlinePicture extends StatefulWidget {
  final Transfer transfer;
  final int index;
  const OnlinePicture(this.transfer, this.index, {super.key});
  @override
  State<OnlinePicture> createState() => _OnlinePictureState();
}

class _OnlinePictureState extends State<OnlinePicture> {
  Future<Uint8List>? remote;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.transfer,
    builder: (context, _) {
      final t = widget.transfer;
      final i = widget.index;
      final spec = t.pages[i];
      final scale = min(1.0, min(7800 / spec.height, 1440 / spec.width));
      final height = max(1, (spec.height * scale).round());
      final label = 'Страница ${i + 1}';
      Widget retry() => Align(
        alignment: Alignment.topCenter,
        child: TextButton.icon(
          icon: const Icon(Icons.refresh),
          label: Text('$label · Повторить'),
          onPressed: () => setState(() => remote = null),
        ),
      );
      if (i < t.ready) {
        remote = null;
        return Image.file(
          t.page(i),
          cacheHeight: height,
          fit: BoxFit.contain,
          semanticLabel: label,
          errorBuilder: (_, _, _) =>
              const Center(child: Text('Повреждён файл страницы')),
        );
      }
      if (t.running && remote == null) {
        return Align(
          alignment: Alignment.topCenter,
          child: Text('$label · В очереди'),
        );
      }
      if ((t.failed || t.paused) && remote == null) {
        return Align(alignment: Alignment.topCenter, child: DownloadButton(t));
      }
      return FutureBuilder<Uint8List>(
        future: remote ??= t.load(spec, t.origin),
        builder: (context, snapshot) {
          if (snapshot.hasError) return retry();
          if (!snapshot.hasData) {
            return const Align(
              alignment: Alignment.topCenter,
              child: CircularProgressIndicator(),
            );
          }
          return Image.memory(
            snapshot.data!,
            cacheHeight: height,
            fit: BoxFit.contain,
            semanticLabel: label,
            errorBuilder: (_, _, _) => retry(),
          );
        },
      );
    },
  );
}
