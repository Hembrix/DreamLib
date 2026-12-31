import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast.dart';
import 'package:url_launcher/url_launcher.dart';

import 'download.dart';
import 'download_queue.dart';
import 'library.dart';
import 'online.dart';
import 'reader.dart';
import 'shelf.dart';
import 'style.dart';

final chapterCache = stringMapStoreFactory.store('chapter_cache');

class ChapterList extends StatefulWidget {
  final Item item;
  final Shelf shelf;
  final History history;
  final String? resume;
  final Uri? requested;
  final bool offlineOnly;
  final String? initialBranch;
  const ChapterList(
    this.item,
    this.shelf,
    this.history, {
    this.resume,
    this.requested,
    this.offlineOnly = false,
    this.initialBranch,
    super.key,
  });
  @override
  State<ChapterList> createState() => _ChapterListState();
}

class _ChapterListState extends State<ChapterList> {
  Item get book => widget.item;
  late final source = book.source!;
  late final api = Online(source);
  late final record = chapterCache.record(book.id);
  late final root = bookFolder(book.id);
  Map<String, String> teams = {};
  final lists = <String, List<EpisodeRef>>{};
  final checked = <String, int>{};
  bool get following => widget.shelf.watchedBook(book.id)?.branch == selection;
  String selection = '', query = '';
  bool busy = true, descending = false, selecting = false;
  late bool offline = widget.offlineOnly;
  final selected = <int>{};
  DownloadQueue get queue => widget.shelf.queue;
  DownloadJob job(EpisodeRef row) =>
      DownloadJob(book.id, book.title, source, row);
  String? warning;
  final saved = <int>{}, partial = <int>{};
  final scroll = ScrollController();
  int revision = 0;
  List<EpisodeRef> get current => lists[selection] ?? const [];

  @override
  void initState() {
    super.initState();
    queue.addListener(changed);
    init();
  }

  @override
  void dispose() {
    queue.removeListener(changed);
    scroll.dispose();
    super.dispose();
  }

  void changed() {
    if (!mounted) return;
    if (queue.current == null) {
      scan();
    } else {
      setState(() {});
    }
  }

  Future<void> scan() async {
    final scanId = ++revision;
    final folder = await root;
    final completed = <int>{}, incomplete = <int>{};
    if (await folder.exists()) {
      await for (final d in folder.list(followLinks: false)) {
        if (!mounted || scanId != revision) return;
        final id = int.tryParse(
          d.uri.pathSegments.where((s) => s.isNotEmpty).last,
        );
        if (d is! Directory || id == null) continue;
        if (saved.contains(id) && await File('${d.path}/done').exists() ||
            await Transfer.saved(d) != null) {
          completed.add(id);
        } else {
          incomplete.add(id);
        }
      }
    }
    if (mounted && scanId == revision) {
      setState(() {
        saved
          ..clear()
          ..addAll(completed);
        partial
          ..clear()
          ..addAll(incomplete);
      });
    }
  }

  Future<void> init() async {
    try {
      await scan();
      final row = await record.get(widget.shelf.db);
      if (row != null) {
        checked.addAll(
          Map<String, int>.from(row['checked'] as Map? ?? const {}),
        );
        teams = Map<String, String>.from(row['teams'] as Map);
        selection = row['selection'] as String;
        final data = jsonDecode(row['lists'] as String) as Map;
        for (final key in data.keys) {
          lists[key] = [for (final e in data[key]) EpisodeRef.unpack(e)];
        }
      }
      if (!mounted) return;
      final watch = widget.shelf.watchedBook(book.id);
      if (watch != null &&
          watch.checked.millisecondsSinceEpoch > (checked[watch.branch] ?? 0)) {
        lists[watch.branch] = retainLocal(watch.branch, watch.entries);
        teams[watch.branch] = watch.team;
        checked[watch.branch] = watch.checked.millisecondsSinceEpoch;
        await persist();
      }
      if (!mounted) return;
      final preferred = widget.initialBranch;
      if (preferred != null &&
          (lists.isEmpty ||
              lists.containsKey(preferred) ||
              book.info?.translations.containsKey(preferred) == true)) {
        selection = preferred;
      }
      if (offline && !current.any(stored)) {
        selection =
            lists.entries.where((l) => l.value.any(stored)).firstOrNull?.key ??
            selection;
      }
      if (current.isEmpty) {
        await refresh();
      } else {
        setState(() => busy = false);
      }
      final target = widget.resume;
      final link = widget.requested;
      if (!mounted || (target == null && link == null)) return;
      for (final list in [
        if (lists.containsKey(selection)) MapEntry(selection, current),
        ...lists.entries.where((l) => l.key != selection),
      ]) {
        final entry = list.value
            .where(
              (e) => target != null
                  ? e.positionKey(book.id) == target
                  : e.link(source).path == link!.path &&
                        (link.queryParameters['bid'] ?? selection) == list.key,
            )
            .firstOrNull;
        if (entry != null) {
          setState(() => selection = list.key);
          if (target != null && entry.locked) {
            notify(
              'Глава теперь доступна только на сайте. Выберите другую главу или перевод.',
            );
            return;
          }
          await open(entry, resuming: target != null);
          return;
        }
      }
      if (mounted && warning == null) {
        notify(
          target != null
              ? 'Сохранённая глава не найдена. Обновите список или выберите другую главу.'
              : 'Глава не найдена в этом переводе. Выберите её в списке или откройте на сайте.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          warning = 'Не удалось открыть список. Обновите его.';
        });
      }
    }
  }

  Future<void> persist() async {
    if (!mounted) return;
    await record.put(widget.shelf.db, {
      'teams': teams,
      'selection': selection,
      'checked': checked,
      'lists': jsonEncode({
        for (final e in lists.entries)
          e.key: [for (final row in e.value) row.pack()],
      }),
    });
  }

  bool stored(EpisodeRef e) => saved.contains(e.id) || partial.contains(e.id);
  List<EpisodeRef> retainLocal(String branch, List<EpisodeRef> fresh) {
    final keys = fresh.map((e) => e.id).toSet();
    return [
      ...fresh,
      for (final e in lists[branch] ?? const <EpisodeRef>[])
        if (!keys.contains(e.id) &&
            (stored(e) || queue.find(e.positionKey(book.id)) != null))
          e,
    ];
  }

  Future<void> toggleFollow() async {
    final service = widget.shelf.watch;
    if (service == null || busy || current.isEmpty) return;
    final old = widget.shelf.watchedBook(book.id);
    final remove = following;
    if (old != null) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            remove ? 'Перестать следить за главами?' : 'Сменить перевод?',
          ),
          content: Text(
            remove ? 'Книга и загрузки останутся в библиотеке.' : 'Будем проверять только выбранный перевод. Отметки новых глав прошлого перевода сбросятся.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(remove ? 'Отписаться' : 'Сменить'),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return;
    }
    setState(() => busy = true);
    try {
      if (remove) {
        await service.unfollow(book.id);
      } else {
        await service.follow(
          book.id,
          book.title,
          source,
          selection,
          teams[selection] ?? source.site,
          current,
        );
      }
      await widget.shelf.reloadWatched();
      notify(
        remove ? 'Подписка отключена' : 'Новые главы появятся в «Обновлениях»',
      );
    } catch (_) {
      notify('Не удалось изменить подписку');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh([String? choice]) async {
    setState(() {
      busy = true;
      warning = null;
    });
    try {
      if (source.provider.chaptersByBranch) {
        var available = book.info?.translations ?? const <String, String>{};
        if (available.isEmpty) available = (await source.fetch()).translations;
        if (available.isEmpty) throw invalidChapter;
        final id =
            choice ??
            (available.containsKey(selection)
                ? selection
                : available.keys.first);
        final loaded = await api.chapters(id);
        if (loaded.isEmpty) throw invalidChapter;
        lists[id] = retainLocal(id, loaded);
        checked[id] = DateTime.now().millisecondsSinceEpoch;
        teams = {...teams, ...available};
        selection = id;
      } else {
        final loaded = await api.chapters('0');
        final groups = <String, List<EpisodeRef>>{};
        final names = <String, String>{};
        for (final r in loaded) {
          (groups[r.branch] ??= []).add(r);
          names[r.branch] = r.branch == '0'
              ? 'Основной перевод'
              : r.team.isEmpty
              ? 'Перевод ${r.branch}'
              : r.team;
        }
        if (groups.isEmpty) throw invalidChapter;
        for (final key in {...lists.keys, ...groups.keys}) {
          final combined = retainLocal(key, groups[key] ?? []);
          if (combined.isEmpty) continue;
          groups[key] = combined;
          names[key] ??= teams[key] ?? 'Перевод $key';
          checked[key] = DateTime.now().millisecondsSinceEpoch;
        }
        lists
          ..clear()
          ..addAll(groups);
        teams = names;
        if (!groups.containsKey(selection)) selection = groups.keys.first;
      }
      await persist();
    } catch (_) {
      warning = 'Список не обновился. Проверьте сеть или откройте сайт.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose(String? id) async {
    if (id == null || busy) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    if (!lists.containsKey(id)) {
      await refresh(id);
      return;
    }
    setState(() {
      selection = id;
      warning = null;
    });
    await persist();
  }

  void notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> web(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    notify('Не удалось открыть браузер');
  }

  Future<Directory> location(EpisodeRef entry) async =>
      Directory('${(await root).path}/${entry.id}');

  Future<void> addToQueue(Iterable<EpisodeRef> rows) async {
    final chosen = rows
        .where((r) => !saved.contains(r.id) && !r.locked)
        .map(job)
        .toList();
    try {
      final n = await queue.enqueue(chosen);
      if (!mounted) return;
      setState(() {
        selecting = false;
        selected.clear();
      });
      notify(n == 0 ? 'Эти главы уже добавлены' : 'Добавлено в очередь: $n');
    } catch (_) {
      notify('Не удалось сохранить очередь');
    }
  }

  void select(EpisodeRef r) {
    if (busy ||
        r.locked ||
        saved.contains(r.id) ||
        queue.find(r.positionKey(book.id)) != null) {
      return;
    }
    setState(() {
      selecting = true;
      if (!selected.add(r.id)) selected.remove(r.id);
    });
  }

  Future<void> open(EpisodeRef entry, {bool resuming = false}) async {
    if (busy) return;
    if (entry.locked) {
      await web(entry.link(source));
      return;
    }
    setState(() => busy = true);
    try {
      var index = current.indexOf(entry);
      while (mounted && index >= 0 && index < current.length) {
        final row = current[index];
        Transfer chapter;
        try {
          chapter = await queue.open(job(row));
        } catch (_) {
          final prefix = await Transfer.saved(
            await location(row),
            allowPartial: true,
          );
          if (prefix == null) rethrow;
          chapter = prefix;
        }
        if (!mounted) return;
        final key = row.positionKey(book.id);
        if (chapter.prefix &&
            resuming &&
            (widget.history.positions[key] ?? 0) >= chapter.pages.length) {
          notify(
            'Сохранённая страница ещё не загружена. Продолжите загрузку главы или откройте её с интернетом.',
          );
          return;
        }
        if (book.status == 'В планах') {
          final latest = widget.shelf.items
              .where((i) => i.id == book.id)
              .firstOrNull;
          if (latest?.status == 'В планах') {
            await widget.shelf.status(book, 'Читаю');
          }
        }
        if (!mounted) return;
        if (following) {
          try {
            await widget.shelf.watch?.mark(book.id, row.id);
            await widget.shelf.reloadWatched();
          } catch (_) {
            notify('Не удалось сохранить отметку о прочтении');
          }
        }
        if (!mounted) return;
        await widget.history.describeChapter(
          book.id,
          key,
          row.number,
          row.branch,
          chapter.prefix ? null : chapter.pages.length,
        );
        if (!mounted) return;
        final next = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => Reader.online(
              key,
              row.label,
              book.id,
              chapter,
              widget.history,
              more:
                  !chapter.prefix &&
                  index + 1 < current.length &&
                  !current[index + 1].locked,
            ),
          ),
        );
        if (chapter.failed && !chapter.running && !chapter.queued) {
          queue.forget(row.positionKey(book.id));
        }
        if (next != true) break;
        index++;
      }
    } catch (_) {
      notify(
        'Не удалось открыть главу. Проверьте сеть или выберите «На сайте».',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(EpisodeRef row) async {
    final folder = await location(row);
    if (!mounted || Transfer.active?.folder.path == folder.path) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить загрузку?'),
        content: Text('${row.label}. Позиция чтения сохранится.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok == true && await folder.exists()) {
      if (queue.current?.key == row.positionKey(book.id)) return;
      final scheduled = queue.find(row.positionKey(book.id));
      if (scheduled != null) await queue.cancel(scheduled);
      queue.forget(row.positionKey(book.id));
      await folder.delete(recursive: true);
      await scan();
    }
  }

  Widget tile(EpisodeRef entry) {
    final id = entry.positionKey(book.id);
    final position = widget.history.positions[id];
    final local = saved.contains(entry.id);
    final started = partial.contains(entry.id);
    final active = queue.transfer;
    final scheduled = queue.find(id);
    final pending = queue.current?.key == id;
    final detail = [
      if (entry.name.isNotEmpty) entry.name,
      if (entry.team.isNotEmpty) entry.team,
      if (position != null) 'Стр. ${position.floor() + 1}',
      if (pending && active != null)
        'Загрузка ${active.ready}/${active.pages.length}'
      else if (scheduled != null)
        scheduled.failed
            ? 'Ошибка загрузки'
            : scheduled.paused || queue.stopped
            ? 'На паузе'
            : 'В очереди'
      else if (local)
        'Офлайн'
      else if (started)
        'Загружено частично',
      if (entry.locked) 'На сайте',
    ].join(' · ');
    return ListTile(
      selected: selected.contains(entry.id),
      leading: selecting
          ? Checkbox(
              value: selected.contains(entry.id),
              onChanged: entry.locked || local || scheduled != null
                  ? null
                  : (_) => select(entry),
            )
          : Icon(
              entry.locked
                  ? Icons.lock_outline
                  : local
                  ? Icons.offline_pin_outlined
                  : position != null
                  ? Icons.bookmark
                  : Icons.menu_book_outlined,
              color: local || position != null
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
      title: Text(entry.label),
      subtitle: detail.isEmpty
          ? null
          : Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: busy ? null : () => selecting ? select(entry) : open(entry),
      onLongPress: () => select(entry),
      trailing: selecting
          ? null
          : PopupMenuButton<String>(
              tooltip: 'Действия с главой',
              enabled: !busy,
              itemBuilder: (_) => [
                if (!entry.locked && !local && !pending && scheduled == null)
                  PopupMenuItem(
                    value: 'download',
                    child: Text(
                      started ? 'Продолжить загрузку' : 'Скачать главу',
                    ),
                  ),
                if (scheduled != null && !scheduled.paused && !scheduled.failed)
                  const PopupMenuItem(
                    value: 'pause',
                    child: Text('Приостановить'),
                  ),
                if (scheduled != null && (scheduled.paused || scheduled.failed))
                  const PopupMenuItem(
                    value: 'resume',
                    child: Text('Продолжить загрузку'),
                  ),
                if (scheduled != null)
                  const PopupMenuItem(
                    value: 'cancel',
                    child: Text('Убрать из очереди'),
                  ),
                if ((local || started) && !pending)
                  const PopupMenuItem(
                    value: 'remove',
                    child: Text('Удалить загрузку'),
                  ),
                const PopupMenuItem(value: 'site', child: Text('На сайте')),
              ],
              onSelected: (action) {
                if (action == 'download') addToQueue([entry]);
                if (action == 'pause' && scheduled != null) {
                  queue.setPaused(scheduled, true);
                }
                if (action == 'resume' && scheduled != null) {
                  queue.setPaused(scheduled, false);
                }
                if (action == 'cancel' && scheduled != null) {
                  queue.cancel(scheduled);
                }
                if (action == 'remove') remove(entry);
                if (action == 'site') web(entry.link(source));
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = current
        .where(
          (e) =>
              (!offline || saved.contains(e.id) || partial.contains(e.id)) &&
              ('${e.label} ${e.name} ${e.team}'.toLowerCase().contains(query)),
        )
        .toList();
    final rows = descending ? filtered.reversed.toList() : filtered;
    return Scaffold(
      bottomNavigationBar: !selecting
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                child: FilledButton.icon(
                  onPressed: selected.isEmpty
                      ? null
                      : () => addToQueue(
                          current.where((e) => selected.contains(e.id)),
                        ),
                  icon: const Icon(Icons.download),
                  label: Text('Скачать выбранные · ${selected.length}'),
                ),
              ),
            ),
      appBar: AppBar(
        title: Text(selecting ? 'Выбор глав' : book.title),
        actions: [
          IconButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    selecting = !selecting;
                    selected.clear();
                    offline = false;
                  }),
            tooltip: selecting ? 'Отменить выбор' : 'Выбрать главы',
            icon: Icon(selecting ? Icons.close : Icons.checklist),
          ),
          if (selecting)
            TextButton(
              onPressed: () => setState(() {
                final ids = filtered
                    .where(
                      (e) =>
                          !e.locked &&
                          !saved.contains(e.id) &&
                          queue.find(e.positionKey(book.id)) == null,
                    )
                    .take(100)
                    .map((e) => e.id)
                    .toList();
                if (ids.every(selected.contains)) {
                  selected.removeAll(ids);
                } else {
                  selected.addAll(ids);
                }
              }),
              child: Text(filtered.length > 100 ? 'Первые 100' : 'Все'),
            )
          else ...[
            if (widget.shelf.watch != null)
              IconButton(
                tooltip: following
                    ? 'Отписаться от глав'
                    : 'Следить за главами',
                onPressed: busy || current.isEmpty ? null : toggleFollow,
                icon: AnimatedSwitcher(
                  duration: motion(context),
                  child: Icon(
                    following
                        ? Icons.notifications_active_rounded
                        : Icons.notifications_none_rounded,
                    key: ValueKey(following),
                    color: following ? accent : null,
                  ),
                ),
              ),
            IconButton(
              onPressed: busy ? null : () => refresh(),
              tooltip: 'Обновить главы',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Главы · ${rows.length}',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        if (teams.length > 1)
                          DropdownButton<String>(
                            isExpanded: true,
                            value: teams.containsKey(selection)
                                ? selection
                                : null,
                            hint: const Text('Перевод'),
                            items: [
                              for (final t in teams.entries)
                                DropdownMenuItem(
                                  value: t.key,
                                  child: Text(
                                    t.value,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: busy || selecting ? null : choose,
                          ),
                        const SizedBox(height: 12),
                        TextField(
                          onChanged: (value) => setState(
                            () => query = value.trim().toLowerCase(),
                          ),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Номер, название или команда',
                            filled: true,
                            border: OutlineInputBorder(
                              borderSide: BorderSide.none,
                              borderRadius: BorderRadius.all(
                                Radius.circular(16),
                              ),
                            ),
                          ),
                        ),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            FilterChip(
                              label: const Text('На устройстве'),
                              selected: offline,
                              onSelected: selecting
                                  ? null
                                  : (v) => setState(() => offline = v),
                            ),
                            TextButton.icon(
                              onPressed: () =>
                                  setState(() => descending = !descending),
                              icon: Icon(
                                descending
                                    ? Icons.arrow_downward
                                    : Icons.arrow_upward,
                              ),
                              label: Text(
                                descending ? 'Сначала новые' : 'Сначала первые',
                              ),
                            ),
                          ],
                        ),
                        if (warning != null) Text(warning!),
                        if (busy) const LinearProgressIndicator(),
                        if (!busy && rows.isEmpty && warning == null)
                          Text(
                            offline ? 'Скачанных глав нет' : 'Главы не найдены',
                          ),
                      ],
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) => tile(rows[i]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
