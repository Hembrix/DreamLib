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

  Widget jobCard(DownloadJob job, {required bool canMove, Item? item}) {
    final queue = widget.shelf.queue;
    final active = queue.current?.key == job.key;
    final transfer = active ? queue.transfer : null;
    final retry = job.failed || job.paused;
    final progress = transfer == null || transfer.pages.isEmpty
        ? null
        : (transfer.ready / transfer.pages.length).clamp(0.0, 1.0).toDouble();
    final status = job.failed
        ? 'Ошибка загрузки'
        : job.paused
        ? 'На паузе'
        : queue.stopped
        ? 'Очередь на паузе'
        : !active
        ? null
        : transfer == null || progress == null
        ? 'Подготовка…'
        : 'Страниц ${transfer.ready} из ${transfer.pages.length}';
    return Card(
      key: ValueKey(job.key),
      color: active ? const Color(0xff29243b) : panel,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (item != null) ...[
                  SizedBox(width: 44, height: 60, child: BookCover(item)),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        job.entry.label,
                        style: const TextStyle(color: muted, fontSize: 13),
                      ),
                      if (status != null) ...[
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
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Убрать из очереди'),
                            SizedBox(height: 3),
                            Text(
                              'Скачанные страницы останутся на устройстве',
                              style: TextStyle(color: muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (active)
              Padding(
                padding: const EdgeInsets.only(top: 8, right: 10),
                child: progress == null
                    ? const LinearProgressIndicator()
                    : Row(
                        children: [
                          Expanded(child: AnimatedMeter(progress)),
                          const SizedBox(width: 12),
                          Text(
                            '${(progress * 100).floor()}%',
                            style: const TextStyle(
                              color: accent,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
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
        final storage = _Storage(
          shelf: widget.shelf,
          history: widget.history,
          revision: (
            queue.current?.key,
            jobs.length,
            queue.stopped,
            active?.failed,
            active?.paused,
          ),
        );
        final list = LayoutBuilder(
          builder: (context, box) {
            final narrow =
                box.maxWidth < MediaQuery.textScalerOf(context).scale(320);
            final covers = {
              if (!narrow)
                for (final item in widget.shelf.items) item.id: item,
            };
            final label = queue.stopped ? 'Возобновить' : 'Пауза для всех';
            final icon = Icon(
              queue.stopped ? Icons.play_arrow_rounded : Icons.pause_rounded,
            );
            final toggle = saving
                ? null
                : () => change(() => queue.setStopped(!queue.stopped));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Очередь · ${jobs.length}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    if (jobs.isNotEmpty || queue.stopped)
                      if (narrow)
                        IconButton(
                          tooltip: label,
                          onPressed: toggle,
                          icon: icon,
                          color: accent,
                        )
                      else
                        TextButton.icon(
                          onPressed: toggle,
                          icon: icon,
                          label: Text(label),
                        ),
                  ],
                ),
                const SizedBox(height: 8),
                if (active != null)
                  jobCard(active, canMove: false, item: covers[active.book]),
                for (final job in shown)
                  jobCard(
                    job,
                    canMove: job != shown.first,
                    item: covers[job.book],
                  ),
                if (jobs.length > visible + (active == null ? 0 : 1))
                  TextButton(
                    onPressed: () => setState(() => visible += 10),
                    child: const Text('Показать ещё'),
                  ),
                if (jobs.isEmpty)
                  const Text(
                    'Откройте список глав и выберите «Скачать главу» в меню ⋮.',
                    style: TextStyle(height: 1.45, color: muted),
                  ),
              ],
            );
          },
        );
        return AdaptiveColumns(list, storage);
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
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Обновить объём загрузок',
              onPressed: scan,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        if (scanning && usage.isEmpty) const LinearProgressIndicator(),
        Wrap(
          runSpacing: 4,
          spacing: 16,
          children: [
            Text(
              'Скачано глав · $complete',
              style: const TextStyle(color: muted),
            ),
            Text(
              _size(sum),
              style: const TextStyle(
                color: accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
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
        const SizedBox(height: 8),
        for (final item in widget.shelf.items)
          if (usage[item.id] case final data?
              when data.complete + data.partial > 0)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 3),
              leading: SizedBox(width: 42, height: 56, child: BookCover(item)),
              title: Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              subtitle: Text(
                'Готово · ${data.complete}${data.partial > 0 ? "   Частично · ${data.partial}" : ""}   ${_size(data.bytes)}',
                style: const TextStyle(color: muted, fontSize: 13),
              ),
              trailing: const Icon(Icons.chevron_right_rounded, color: muted),
              onTap: () => showBook(item),
            ),
      ],
    );
  }
}
