import 'dart:async';

import 'feeds.dart';
import 'updates.dart';
import 'android_updates.dart';
import 'title_source.dart';
import 'title_page.dart';
import 'chapter_list.dart';
import 'download.dart';

import 'package:image_size_getter/image_size_getter.dart' as img;

import 'reader.dart';

import 'package:file_selector/file_selector.dart';
import 'package:sembast/sembast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'library.dart';
import 'shelf.dart';

const accent = Color(0xffa6ecd6);
const panel = Color(0xff1a2030);
const statuses = ['В планах', 'Читаю', 'Прочитано'];

class Books extends StatefulWidget {
  final Shelf shelf;
  final History history;
  final Widget demo;
  final List<Chapter> chapters;
  const Books(this.shelf, this.history, this.demo, this.chapters, {super.key});
  @override
  State<Books> createState() => _BooksState();
}

class _BooksState extends State<Books> {
  String query = '', filter = 'Все';
  int tab = 0;
  bool busy = false;
  Shelf get shelf => widget.shelf;
  late final AppLifecycleListener life;
  late final Timer timer;
  final failed = <String>{};
  bool checking = false;
  bool active = true;
  late bool grid = widget.history.settings?.getBool('library.grid') ?? true;
  @override
  void initState() {
    super.initState();
    notificationOpen.addListener(showUpdates);
    life = AppLifecycleListener(
      onResume: () {
        active = true;
        resume();
      },
      onInactive: () => active = false,
    );
    timer = Timer.periodic(const Duration(minutes: 15), (_) {
      if (active) check();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        showUpdates();
        check();
      }
    });
  }

  Future<void> resume() async {
    if (shelf.subscriptions != null) await shelf.reload();
    if (mounted) await check();
  }

  void showUpdates() {
    if (!notificationOpen.value || !mounted) return;
    notificationOpen.value = false;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() => tab = 2);
    unawaited(shelf.reload());
  }

  Future<void> check({bool manual = false}) async {
    if (checking) return;
    final due = shelf.items
        .where(
          (i) =>
              i.feed != null &&
              (manual ||
                  DateTime.now().difference(i.feed!.checked) >=
                      const Duration(hours: 6)),
        )
        .toList();
    if (due.isEmpty) return;
    setState(() => checking = true);
    try {
      for (final item in due) {
        if (!mounted) break;
        try {
          final source = Webtoon.match(item.link!);
          if (source == null) throw const FormatException();
          await shelf.refresh(source);
          failed.remove(item.id);
        } catch (_) {
          failed.add(item.id);
        }
      }
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> guard(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } on FormatException catch (e) {
      message(e.message);
    } catch (_) {
      message(
        'Не удалось выполнить действие. Проверьте файл и свободное место.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void result(bool added) {
    if (!mounted) return;
    setState(() {
      tab = 0;
      filter = 'Все';
      query = '';
      search.clear();
    });
    message(added ? 'Добавлено в библиотеку' : 'Уже есть в библиотеке');
  }

  Future<void> importBook() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'CBZ',
          extensions: ['cbz', 'zip'],
          uniformTypeIdentifiers: [
            'public.archive',
            'public.zip-archive',
            'public.data',
          ],
          mimeTypes: [
            'application/zip',
            'application/vnd.comicbook+zip',
            'application/x-cbz',
            'application/octet-stream',
          ],
        ),
      ],
    );
    if (file == null) return;
    if (await file.length() > maxArchive) {
      throw const FormatException('Архив больше 32 МБ');
    }
    final bytes = await file.readAsBytes();
    final pages = unpack(bytes);
    for (final page in pages) {
      final size = img.ImageSizeGetter.getSizeResult(
        img.MemoryInput(page.content),
      ).size;
      if (size.width <= 0 ||
          size.height <= 0 ||
          size.width * size.height > 24000000) {
        throw const FormatException(
          'Некорректный размер страницы или больше 24 мегапикселей',
        );
      }
    }
    result(
      await shelf.add(
        file.name.replaceFirst(
          RegExp(r'\.(cbz|zip)$', caseSensitive: false),
          '',
        ),
        bytes: bytes,
        cover: await thumbnail(pages.first.content),
        count: pages.length,
      ),
    );
  }

  Future<void> addLink([String initial = ""]) async {
    final data = await showDialog<(String, Uri, bool)>(
      context: context,
      builder: (_) => LinkDialog(initial),
    );
    if (data == null) return;
    final title = TitleSource.match(data.$2);
    if (title != null && data.$3) {
      TitleInfo? info;
      try {
        info = await title.fetch();
      } catch (_) {
        // Keep a useful link even when the network or page is unavailable.
      }
      final item = await shelf.saveTitle(
        title,
        alias: data.$1,
        info: info,
        cover: await title.cover(info?.image),
      );
      if (!mounted || item == null) return;
      setState(() {
        tab = 0;
        filter = 'Все';
        query = '';
        search.clear();
      });
      if (info == null) message('Карточка недоступна. Ссылка сохранена.');
      await read(item);
      return;
    }
    final source = Webtoon.match(data.$2);
    if (source != null && data.$3) {
      try {
        result(await shelf.subscribe(source, data.$1));
      } catch (_) {
        message(
          'Не удалось получить RSS. Попробуйте позже или сохраните ссылку без подписки.',
        );
      }
    } else {
      result(await shelf.add(data.$1, link: data.$2));
    }
  }

  Future<void> external(Uri url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      message('Браузер не открыл ссылку');
    }
  }

  Future<void> read(Item item) async {
    if (item.source != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TitlePage(shelf, item.id, widget.history),
        ),
      );
      return;
    }
    if (item.feed != null) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => SeriesPage(shelf, item.id)),
      );
      return;
    }
    if (item.link != null) {
      await external(item.link!);
      return;
    }
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final pages = unpack(item.bytes!);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            Reader.archive(item.id, item.title, pages, widget.history),
      ),
    );
    if (item.status == 'В планах') await shelf.status(item, 'Читаю');
  }

  Future<void> change(Item item, String choice) async {
    if (choice != 'Удалить') {
      await shelf.status(item, choice);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Убрать из библиотеки?'),
        content: Text(
          item.source == null
              ? '«${item.title}» исчезнет из списка. Оригинал и позиция чтения сохранятся.'
              : '«${item.title}» и скачанные главы будут удалены с устройства. Позиция чтения сохранится.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Убрать'),
          ),
        ],
      ),
    );
    if (ok == true) {
      if (item.source != null) {
        final root = await bookFolder(item.id);
        if (Transfer.active?.folder.parent.path == root.path) {
          message('Сначала приостановите загрузку главы');
          return;
        }
        if (await root.exists()) await root.delete(recursive: true);
        await chapterCache.record(item.id).delete(shelf.db);
      }
      await shelf.remove(item);
    }
  }

  final search = TextEditingController();
  @override
  void dispose() {
    notificationOpen.removeListener(showUpdates);
    life.dispose();
    timer.cancel();
    search.dispose();
    super.dispose();
  }

  Widget resumeCard() {
    final id = widget.history.last;
    if (id == null) return const SizedBox.shrink();
    if (id.startsWith('online/')) {
      final item = shelf.items
          .where(
            (i) =>
                id.startsWith('online/${i.id}/') &&
                i.source != null &&
                i.status != 'Прочитано',
          )
          .firstOrNull;
      if (item == null) return const SizedBox.shrink();
      return Card(
        color: const Color(0xff183632),
        margin: const EdgeInsets.only(bottom: 16),
        child: ListTile(
          leading: const Icon(Icons.menu_book_rounded, color: accent),
          title: const Text(
            'Продолжить чтение',
            style: TextStyle(color: accent, fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            '${item.title} · Стр. ${(widget.history.positions[id] ?? 0).floor() + 1}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  ChapterList(item, shelf, widget.history, resume: id),
            ),
          ),
        ),
      );
    }
    final index = widget.chapters.indexWhere((c) => c.id == id);
    final file = shelf.items
        .where((i) => i.id == id && i.bytes != null && i.status != 'Прочитано')
        .firstOrNull;
    if (index < 0 && file == null) return const SizedBox.shrink();
    final total = file?.count ?? widget.chapters[index].pages.length;
    final current = (widget.history.positions[id] ?? 0).floor() + 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: const Color(0xff183632),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (file != null) {
              guard(() => read(file));
              return;
            }
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => Reader(widget.chapters, index, widget.history),
              ),
            );
          },
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.menu_book_rounded, color: accent),
                title: const Text(
                  'Продолжить чтение',
                  style: TextStyle(color: accent, fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  '${file?.title ?? "Море огней · гл. $id"} · $current / $total',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
              ),
              LinearProgressIndicator(
                value: current / total,
                minHeight: 3,
                color: accent,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget coverGrid(List<Item> items) => LayoutBuilder(
    builder: (context, box) {
      final columns = (box.maxWidth / 158).floor().clamp(2, 5);
      final width = (box.maxWidth - 14 * (columns - 1)) / columns;
      final height = width / 0.7;
      final scaler = MediaQuery.textScalerOf(context);
      return GridView.builder(
        shrinkWrap: true,
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 18),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 14,
          mainAxisSpacing: 18,
          mainAxisExtent:
              height + scaler.scale(15) * 2.8 + scaler.scale(12) * 1.6 + 14,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final site =
              item.source?.site ??
              (item.feed != null ? 'WEBTOON' : item.link?.host ?? 'CBZ');
          return InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => guard(() => read(item)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      BookCover(item),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Material(
                          color: Colors.black54,
                          shape: const CircleBorder(),
                          child: PopupMenuButton<String>(
                            tooltip: 'Статус и удаление',
                            icon: const Icon(Icons.more_vert, size: 20),
                            onSelected: (v) => guard(() => change(item, v)),
                            itemBuilder: (_) => [
                              for (final s in [...statuses, 'Удалить'])
                                PopupMenuItem(value: s, child: Text(s)),
                            ],
                          ),
                        ),
                      ),
                      if ((item.feed?.fresh ?? 0) > 0)
                        Positioned(
                          left: 8,
                          bottom: 8,
                          child: Badge.count(count: item.feed!.fresh),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    height: 1.28,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$site · ${item.status}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          );
        },
      );
    },
  );

  Widget tile(Item item) {
    final page = widget.history.positions[item.id]?.toInt();
    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: item.cover != null
            ? SizedBox(width: 42, height: 56, child: BookCover(item))
            : Icon(
                item.feed != null
                    ? Icons.rss_feed
                    : item.link == null
                    ? Icons.auto_stories_outlined
                    : Icons.open_in_new,
                color: accent,
              ),
        title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          item.feed != null
              ? '${item.status} · WEBTOON · новых ${item.feed!.fresh}'
              : '${item.status}  ·  ${item.link?.host ?? "CBZ  ·  ${(page ?? 0) + 1} / ${item.count}"}',
        ),
        onTap: () => guard(() => read(item)),
        trailing: PopupMenuButton<String>(
          tooltip: 'Статус и удаление',
          onSelected: (v) => guard(() => change(item, v)),
          itemBuilder: (_) => [
            for (final s in [...statuses, 'Удалить'])
              PopupMenuItem(value: s, child: Text(s)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (i) => setState(() => tab = i),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.collections_bookmark_outlined),
          label: 'Библиотека',
        ),
        NavigationDestination(
          icon: Icon(Icons.explore_outlined),
          label: 'Каталог',
        ),
        NavigationDestination(
          icon: Icon(Icons.notifications_none),
          label: 'Обновления',
        ),
      ],
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: ListenableBuilder(
            listenable: Listenable.merge([shelf, widget.history]),
            builder: (context, _) {
              final items = shelf.items
                  .where(
                    (i) =>
                        i.matches(query) &&
                        (filter == 'Все' || filter == i.status),
                  )
                  .toList();
              final demo =
                  filter == 'Все' &&
                  'море огней'.contains(query.trim().toLowerCase());
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                children: [
                  const Row(
                    children: [
                      Icon(Icons.auto_stories_rounded, color: accent),
                      SizedBox(width: 10),
                      Text(
                        'DreamLib',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          ['Библиотека', 'Каталог', 'Обновления'][tab],
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (tab == 0)
                        IconButton(
                          tooltip: grid
                              ? 'Показать списком'
                              : 'Показать обложки',
                          icon: Icon(
                            grid
                                ? Icons.view_list_outlined
                                : Icons.grid_view_rounded,
                          ),
                          onPressed: () {
                            setState(() => grid = !grid);
                            widget.history.settings?.setBool(
                              'library.grid',
                              grid,
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (tab == 2)
                    Updates(
                      shelf,
                      checking ? null : () => check(manual: true),
                      failed,
                    )
                  else ...[
                    if (tab == 0) ...[
                      if (query.isEmpty && filter == 'Все') resumeCard(),
                      TextField(
                        controller: search,
                        onChanged: (v) => setState(() => query = v),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          hintText: 'Название, жанр или сайт',
                          filled: true,
                          fillColor: panel,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide.none,
                          ),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.close),
                                  onPressed: () {
                                    search.clear();
                                    setState(() => query = '');
                                  },
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final s in ['Все', ...statuses])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(s),
                                  selected: filter == s,
                                  showCheckmark: false,
                                  onSelected: (_) => setState(() => filter = s),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ] else
                      const Text(
                        'Вставьте ссылку на произведение или главу ReManga и MangaLib. Для WEBTOON доступны подписки на выпуски.',
                        style: TextStyle(height: 1.55),
                      ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: busy ? null : () => guard(importBook),
                            icon: const Icon(Icons.file_open_outlined),
                            label: const Text('Открыть CBZ'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: busy ? null : () => guard(addLink),
                            icon: const Icon(Icons.link),
                            label: const Text('Ссылка'),
                          ),
                        ),
                      ],
                    ),
                    if (busy) const LinearProgressIndicator(),
                    const SizedBox(height: 20),
                    if (tab == 0) ...[
                      if (items.isEmpty && !demo)
                        const Text(
                          'Ничего не найдено. Измените поиск или фильтр.',
                        ),
                      if (grid && items.isNotEmpty)
                        coverGrid(items)
                      else
                        for (final item in items) tile(item),
                    ] else ...[
                      Card(
                        color: panel,
                        child: ListTile(
                          leading: const Icon(Icons.rss_feed, color: accent),
                          title: const Text('WEBTOON Now'),
                          subtitle: const Text('Пример подписки на выпуски'),
                          trailing: const Icon(Icons.add_circle_outline),
                          onTap: () => guard(() => addLink(exampleSeries)),
                        ),
                      ),
                      for (final pair in sources.entries)
                        Card(
                          color: panel,
                          child: ListTile(
                            title: Text(pair.key),
                            subtitle: Text(pair.value),
                            trailing: pair.key == 'WEBTOON'
                                ? const Icon(Icons.open_in_new)
                                : TextButton(
                                    onPressed: () => guard(
                                      () => addLink(
                                        pair.key == 'ReManga'
                                            ? 'https://remanga.org/manga/%3C17.06.2026%3Egenius-mushroom-trainer/main'
                                            : 'https://mangalib.me/ru/manga/2706--oemojisangjuui',
                                      ),
                                    ),
                                    child: const Text('Пример'),
                                  ),
                            onTap: () => guard(
                              () => external(Uri.https(pair.value, '/')),
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),
                    ],
                    if (demo || tab == 1)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: Material(
                          color: panel,
                          child: InkWell(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => widget.demo),
                            ),
                            child: Row(
                              children: [
                                Image.asset(
                                  'assets/1-1.png',
                                  width: 112,
                                  height: 164,
                                  fit: BoxFit.cover,
                                ),
                                const Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.all(14),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'В приложении',
                                          style: TextStyle(color: accent),
                                        ),
                                        SizedBox(height: 6),
                                        Text(
                                          'Море огней',
                                          style: TextStyle(
                                            fontSize: 21,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        SizedBox(height: 6),
                                        Text('2 главы · офлайн'),
                                      ],
                                    ),
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.only(right: 12),
                                  child: Icon(Icons.chevron_right),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

class LinkDialog extends StatefulWidget {
  final String initial;
  const LinkDialog(this.initial, {super.key});
  @override
  State<LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<LinkDialog> {
  late String url = widget.initial;
  String name = '';
  bool subscribe = true;
  TitleSource? get title =>
      TitleSource.match(Uri.tryParse(url.trim()) ?? Uri());
  bool get available =>
      Webtoon.match(Uri.tryParse(url.trim()) ?? Uri()) != null;
  String? error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ссылка на книгу'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            initialValue: url,
            autofocus: widget.initial.isEmpty,
            keyboardType: TextInputType.url,
            onChanged: (v) => setState(() {
              url = v;
              error = null;
            }),
            decoration: InputDecoration(
              labelText: 'https://…',
              errorText: error,
            ),
          ),
          TextField(
            onChanged: (v) => name = v,
            decoration: const InputDecoration(
              labelText: 'Название (необязательно)',
            ),
          ),
          const SizedBox(height: 16),
          if (available)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Следить за выпусками'),
              subtitle: const Text(
                'Загружать названия и ссылки из RSS WEBTOON',
              ),
              value: subscribe,
              onChanged: (v) => setState(() => subscribe = v),
            )
          else if (title != null)
            Text(
              '${title!.site} · Загрузим обложку и описание. ${title!.chapter == null ? "" : "Сохраним главу в карточке. "}Доступные главы можно читать в DreamLib.',
            )
          else
            const Text('Ссылка откроется в браузере. Главы не скачиваются.'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: () {
          try {
            Navigator.pop(context, (
              name,
              parseLink(url),
              title != null || available && subscribe,
            ));
          } on FormatException catch (e) {
            setState(() => error = e.message);
          }
        },
        child: Text(
          title != null
              ? 'Добавить'
              : available && subscribe
              ? 'Подписаться'
              : 'Сохранить',
        ),
      ),
    ],
  );
}
