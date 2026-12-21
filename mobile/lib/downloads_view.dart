import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'chapter_list.dart';
import 'style.dart';
import 'download.dart';
import 'download_queue.dart';
import 'library.dart';
import 'shelf.dart';
import 'title_page.dart';

class DownloadsView extends StatefulWidget {
  final Shelf shelf;
  final History history;
  const DownloadsView(this.shelf, this.history, {super.key});

  @override
  State<DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends State<DownloadsView> {
  int visible = 6;
  bool saving = false;

  Future<void> change(Future<void> Function() action) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось изменить очередь. Попробуйте ещё раз.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget jobCard(DownloadJob job, {required bool canMove}) {
    final queue = widget.shelf.queue;
    final active = queue.current?.key == job.key;
    final transfer = active ? queue.transfer : null;
    final retry = job.failed || job.paused;
    final accent = Theme.of(context).colorScheme.primary;
    final status = job.failed
        ? 'Ошибка загрузки'
        : job.paused
        ? 'На паузе'
        : queue.stopped
        ? 'Очередь на паузе'
        : !active
        ? 'В очереди'
        : transfer == null
        ? 'Подготовка…'
        : 'Страниц ${transfer.ready} из ${transfer.pages.length}';
    return Card(
      key: ValueKey(job.key),
      color: active ? const Color(0xff29243b) : panel,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(job.entry.label),
                      const SizedBox(height: 3),
                      Text(
                        status,
                        style: TextStyle(
                          fontSize: 13,
                          color: job.failed
                              ? Theme.of(context).colorScheme.error
                              : active
                              ? accent
                              : Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: job.failed
                      ? 'Повторить'
                      : job.paused
                      ? 'Продолжить'
                      : 'Приостановить',
                  onPressed: saving
                      ? null
                      : () => change(() => queue.setPaused(job, !retry)),
                  icon: Icon(
                    job.failed
                        ? Icons.refresh
                        : job.paused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                  ),
                ),
                PopupMenuButton<String>(
                  enabled: !saving,
                  tooltip: 'Действия с загрузкой',
                  onSelected: (action) => change(
                    () => action == 'move'
                        ? queue.prioritize(job)
                        : queue.cancel(job),
                  ),
                  itemBuilder: (_) => [
                    if (canMove)
                      const PopupMenuItem(
                        value: 'move',
                        child: Text('В начало очереди'),
                      ),
                    const PopupMenuItem(
                      value: 'cancel',
                      child: Text('Убрать из очереди'),
                    ),
                  ],
                ),
              ],
            ),
            if (active)
              Padding(
                padding: const EdgeInsets.only(top: 12, right: 12),
                child: transfer == null
                    ? const LinearProgressIndicator()
                    : AnimatedMeter(transfer.ready / transfer.pages.length),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final queue = widget.shelf.queue;
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final jobs = queue.items;
        final active = jobs.contains(queue.current) ? queue.current : null;
        final shown = jobs.where((job) => job != active).take(visible).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Очередь · ${jobs.length}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (jobs.isNotEmpty || queue.stopped)
                  TextButton.icon(
                    onPressed: saving
                        ? null
                        : () => change(() => queue.setStopped(!queue.stopped)),
                    icon: Icon(
                      queue.stopped
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                    ),
                    label: Text(
                      queue.stopped ? 'Возобновить' : 'Пауза для всех',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (active != null) jobCard(active, canMove: false),
            for (final job in shown) jobCard(job, canMove: job != shown.first),
            if (jobs.length > visible + (active == null ? 0 : 1))
              TextButton(
                onPressed: () => setState(() => visible += 10),
                child: const Text('Показать ещё'),
              ),
            Text(
              jobs.isEmpty
                  ? 'Откройте список глав и выберите «Скачать главу» в меню ⋮.'
                  : 'Если убрать главу из очереди, загруженные страницы останутся на устройстве.',
              style: const TextStyle(height: 1.45, color: Colors.white70),
            ),
            const SizedBox(height: 22),
            _Storage(
              shelf: widget.shelf,
              history: widget.history,
              revision: (
                queue.current?.key,
                jobs.length,
                queue.stopped,
                active?.failed,
                active?.paused,
              ),
            ),
          ],
        );
      },
    );
  }
}

typedef _Usage = ({int complete, int partial, int bytes});
String _size(int value) {
  if (value == 0) return '0 Б';
  if (value < 1024) return '$value Б';
  final unit = value >= 1073741824
      ? 'ГБ'
      : value >= 1048576
      ? 'МБ'
      : 'КБ';
  final divisor = unit == 'ГБ'
      ? 1073741824
      : unit == 'МБ'
      ? 1048576
      : 1024;
  return '${(value / divisor).toStringAsFixed(1).replaceFirst('.', ',')} $unit';
}

Future<_Usage> _measure(String id) async {
  var bytes = 0, complete = 0, partial = 0;
  final root = await bookFolder(id);
  if (await root.exists()) {
    await for (final chapter in root.list(followLinks: false)) {
      if (chapter is! Directory) continue;
      var done = false;
      await for (final file in chapter.list(followLinks: false)) {
        if (file is! File) continue;
        if (file.uri.pathSegments.last == 'done') done = true;
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.file) bytes += stat.size;
      }
      if (done) {
        complete++;
      } else {
        partial++;
      }
    }
  }
  return (complete: complete, partial: partial, bytes: bytes);
}

class _Storage extends StatefulWidget {
  final Shelf shelf;
  final History history;
  final (String?, int, bool, bool?, bool?) revision;
  const _Storage({
    required this.shelf,
    required this.history,
    required this.revision,
  });
  @override
  State<_Storage> createState() => _StorageState();
}

class _StorageState extends State<_Storage> {
  Map<String, _Usage> usage = {};
  bool scanning = false, pending = false, failed = false;
  @override
  void initState() {
    super.initState();
    scan();
  }

  @override
  void didUpdateWidget(_Storage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Refresh on chapter transitions, not every page notification.
    if (oldWidget.revision != widget.revision ||
        oldWidget.shelf != widget.shelf) {
      scan();
    }
  }

  Future<void> scan() async {
    if (scanning) {
      pending = true;
      return;
    }
    scanning = true;
    do {
      pending = false;
      final results = <String, _Usage>{};
      var error = false;
      final books = widget.shelf.items
          .where((item) => item.source != null)
          .toList();
      for (final book in books) {
        if (!mounted) return;
        try {
          results[book.id] = await _measure(book.id);
        } catch (_) {
          error = true;
        }
      }
      if (!mounted) return;
      setState(() {
        usage = results;
        failed = error;
      });
    } while (pending);
    scanning = false;
  }

  Future<void> showBook(Item item) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ChapterList(item, widget.shelf, widget.history, offlineOnly: true),
      ),
    );
    if (mounted) await scan();
  }

  @override
  Widget build(BuildContext context) {
    final sum = usage.values.fold(0, (n, u) => n + u.bytes);
    final complete = usage.values.fold(0, (n, u) => n + u.complete);
    final partial = usage.values.fold(0, (n, u) => n + u.partial);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'На устройстве',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: 'Обновить объём загрузок',
              onPressed: scan,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (scanning && usage.isEmpty) const LinearProgressIndicator(),
        Text(
          'Скачано глав · $complete     ${_size(sum)}',
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (partial > 0)
          Text(
            'Частично загружено · $partial. Размер включает эти файлы.',
            style: const TextStyle(color: Colors.white70),
          ),
        if (failed)
          const Text(
            'Не удалось подсчитать все файлы. Нажмите ↻ для повторной проверки.',
          ),
        const SizedBox(height: 10),
        for (final item in widget.shelf.items)
          if (usage[item.id] case final data?
              when data.complete + data.partial > 0)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: SizedBox(width: 42, height: 56, child: BookCover(item)),
              title: Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                'Готово · ${data.complete}${data.partial > 0 ? "   Частично · ${data.partial}" : ""}   ${_size(data.bytes)}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showBook(item),
            ),
      ],
    );
  }
}
