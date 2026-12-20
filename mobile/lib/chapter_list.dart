import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast.dart';
import 'package:url_launcher/url_launcher.dart';

import 'download.dart';
import 'library.dart';
import 'online.dart';
import 'reader.dart';
import 'shelf.dart';

final chapterCache = stringMapStoreFactory.store('chapter_cache');

class ChapterList extends StatefulWidget {
  final Item item;
  final Shelf shelf;
  final History history;
  final String? resume;
  final Uri? requested;
  const ChapterList(
    this.item,
    this.shelf,
    this.history, {
    this.resume,
    this.requested,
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
  String selection = '', query = '';
  bool busy = true, descending = false, offline = false;
  String? warning;
  final saved = <int>{}, partial = <int>{};
  final scroll = ScrollController();
  String? folderPath;
  List<EpisodeRef> get current => lists[selection] ?? const [];

  @override
  void initState() {
    super.initState();
    Transfer.changes.addListener(changed);
    init();
  }

  @override
  void dispose() {
    Transfer.changes.removeListener(changed);
    scroll.dispose();
    super.dispose();
  }

  void changed() {
    if (!mounted) return;
    if (Transfer.active == null) {
      scan();
    } else {
      setState(() {});
    }
  }

  Future<void> scan() async {
    final folder = await root;
    folderPath = folder.path;
    final completed = <int>{}, incomplete = <int>{};
    if (await folder.exists()) {
      await for (final d in folder.list(followLinks: false)) {
        final id = int.tryParse(
          d.uri.pathSegments.where((s) => s.isNotEmpty).last,
        );
        if (d is! Directory || id == null) continue;
        if (await File('${d.path}/done').exists()) {
          completed.add(id);
        } else {
          incomplete.add(id);
        }
      }
    }
    if (mounted) {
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
        teams = Map<String, String>.from(row['teams'] as Map);
        selection = row['selection'] as String;
        final data = jsonDecode(row['lists'] as String) as Map;
        for (final key in data.keys) {
          lists[key] = [for (final e in data[key]) EpisodeRef.unpack(e)];
        }
      }
      if (!mounted) return;
      if (current.isEmpty) {
        await refresh();
      } else {
        setState(() => busy = false);
      }
      final target = widget.resume;
      final link = widget.requested;
      if (!mounted || (target == null && link == null)) return;
      for (final list in lists.entries) {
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
          await open(entry);
          return;
        }
      }
      if (mounted && link != null) {
        notify(
          'Глава не найдена в этом переводе. Выберите её в списке или откройте на сайте.',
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
      'lists': jsonEncode({
        for (final e in lists.entries)
          e.key: [for (final row in e.value) row.pack()],
      }),
    });
  }

  Future<void> refresh([String? choice]) async {
    setState(() {
      busy = true;
      warning = null;
    });
    try {
      if (source.remanga) {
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
        lists[id] = loaded;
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

  Future<void> open(EpisodeRef entry, {bool download = false}) async {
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
        final folder = await location(row);
        final active = Transfer.active;
        var data = active?.folder.path == folder.path
            ? active
            : await Transfer.saved(folder);
        if (data == null) {
          data = Transfer(folder, await api.pages(row), source.page.origin);
          await data.restore();
        }
        if (!mounted) return;
        if (download && !data.complete && !data.running) {
          if (Transfer.active != null) {
            notify('Сначала завершите текущую загрузку');
            return;
          }
          unawaited(data.start());
        }
        download = false;
        if (book.status == 'В планах') {
          final latest = widget.shelf.items
              .where((i) => i.id == book.id)
              .firstOrNull;
          if (latest?.status == 'В планах') {
            await widget.shelf.status(book, 'Читаю');
          }
        }
        if (!mounted) return;
        final chapter = data;
        final next = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => Reader.online(
              row.positionKey(book.id),
              row.label,
              book.id,
              chapter,
              widget.history,
              more: index + 1 < current.length && !current[index + 1].locked,
            ),
          ),
        );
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
      await folder.delete(recursive: true);
      await scan();
    }
  }

  Widget tile(EpisodeRef entry) {
    final id = entry.positionKey(book.id);
    final position = widget.history.positions[id];
    final local = saved.contains(entry.id);
    final started = partial.contains(entry.id);
    final active = Transfer.active;
    final pending =
        active != null && active.folder.path == '$folderPath/${entry.id}';
    final detail = [
      if (entry.name.isNotEmpty) entry.name,
      if (entry.team.isNotEmpty) entry.team,
      if (position != null) 'Стр. ${position.floor() + 1}',
      if (pending)
        'Загрузка ${active.ready}/${active.pages.length}'
      else if (local)
        'Офлайн'
      else if (started)
        'Загружено частично',
      if (entry.locked) 'На сайте',
    ].join(' · ');
    return ListTile(
      leading: Icon(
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
      onTap: busy ? null : () => open(entry),
      trailing: PopupMenuButton<String>(
        tooltip: 'Действия с главой',
        enabled: !busy,
        itemBuilder: (_) => [
          if (!entry.locked && !local && !pending)
            PopupMenuItem(
              value: 'download',
              child: Text(started ? 'Продолжить загрузку' : 'Скачать главу'),
            ),
          if (pending)
            const PopupMenuItem(value: 'pause', child: Text('Приостановить')),
          if ((local || started) && !pending)
            const PopupMenuItem(
              value: 'remove',
              child: Text('Удалить загрузку'),
            ),
          const PopupMenuItem(value: 'site', child: Text('На сайте')),
        ],
        onSelected: (action) {
          if (action == 'download') open(entry, download: true);
          if (action == 'pause') active?.pause();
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
              (!offline || saved.contains(e.id)) &&
              ('${e.label} ${e.name} ${e.team}'.toLowerCase().contains(query)),
        )
        .toList();
    final rows = descending ? filtered.reversed.toList() : filtered;
    return Scaffold(
      appBar: AppBar(
        title: Text(book.title),
        actions: [
          IconButton(
            onPressed: busy ? null : () => refresh(),
            tooltip: 'Обновить главы',
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            onPressed: () => web(source.contents),
            tooltip: 'Главы на сайте',
            icon: const Icon(Icons.open_in_new),
          ),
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
                            onChanged: busy ? null : choose,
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
                        Row(
                          children: [
                            FilterChip(
                              label: const Text('Офлайн'),
                              selected: offline,
                              onSelected: (v) => setState(() => offline = v),
                            ),
                            const Spacer(),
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
