import 'dart:async';

import 'catalog_screen.dart';
import 'catalog_session.dart';
import 'manga_catalog.dart';
import 'anime_library.dart';
import 'anime_screen.dart';
import 'anilibria.dart';
import 'updates.dart';
import 'android_updates.dart';
import 'app_updates.dart';
import 'title_source.dart';
import 'title_page.dart';
import 'chapter_list.dart';
import 'download.dart';
import 'downloads_view.dart';

import 'package:image_size_getter/image_size_getter.dart' as img;

import 'reader.dart';

import 'package:file_selector/file_selector.dart';
import 'package:sembast/sembast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'library.dart';
import 'shelf.dart';

import 'style.dart';

const statuses = ['В планах', 'Читаю', 'Прочитано'];

class Books extends StatefulWidget {
  final Shelf shelf;
  final History history;
  final MangaApi mangaApi;
  const Books(
    this.shelf,
    this.history, {
    this.mangaApi = const MangaApi(),
    super.key,
  });
  @override
  State<Books> createState() => _BooksState();
}

class _BooksState extends State<Books> {
  String query = '', filter = 'Все';
  int tab = 0;
  bool busy = false, fetching = false;
  Shelf get shelf => widget.shelf;
  AnimeLibrary get anime => shelf.anime;
  AnimeLink? animeStart;
  late final catalog = CatalogSession(
    api: widget.mangaApi,
    site: widget.history.settings?.getString('catalog.site') == 'mangalib'
        ? MangaSite.mangalib
        : MangaSite.remanga,
  );
  late final AppLifecycleListener life;
  late final Timer timer;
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
    if (shelf.watch != null) await shelf.reloadWatched();
    if (anime.watch != null) await anime.reload();
    if (mounted) await check();
  }

  void showUpdates() {
    if (!notificationOpen.value || !mounted) return;
    notificationOpen.value = false;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() => tab = 3);
    unawaited(shelf.reload());
    if (anime.watch != null) unawaited(anime.reload());
  }

  Future<void> check({bool manual = false}) async {
    if (!manual && shelf.android) unawaited(appUpdates.check());
    if (checking) return;
    if (shelf.watched.isEmpty && anime.subscriptions.isEmpty) return;
    setState(() => checking = true);
    try {
      if (anime.subscriptions.isNotEmpty) {
        try {
          await anime.check(force: manual);
        } catch (_) {
          if (manual) message('Не удалось проверить новые серии');
        }
      }
      if (shelf.watched.isNotEmpty) {
        try {
          await shelf.watch?.sync(force: manual);
          await shelf.reloadWatched();
        } catch (_) {
          if (manual) message('Не удалось проверить подписки');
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
      if (mounted) {
        setState(() {
          busy = false;
          fetching = false;
        });
      }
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
    if (file == null || !mounted) return;
    setState(() => fetching = true);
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

  Future<void> addLink() async {
    final data = await showDialog<(String, Uri)>(
      context: context,
      builder: (_) => const LinkDialog(''),
    );
    if (data == null || !mounted) return;
    setState(() => fetching = true);
    final link = AnimeLink.match(data.$2);
    if (link != null) {
      if (link.catalog) {
        anime.source = link.source;
        changeTab(2, initial: link);
        return;
      }
      try {
        final release = await anime.resolve(link);
        await anime.save(release);
        if (!mounted) return;
        anime.source = link.source;
        changeTab(2);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AnimeDetail(
              anime,
              release,
              selected: link.episode ? link.value : null,
            ),
          ),
        );
      } catch (_) {
        message(
          'Не удалось загрузить релиз ${link.source.label}. Проверьте ссылку и сеть.',
        );
      }
      return;
    }
    final title = TitleSource.match(data.$2);
    if (title != null) {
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
    result(await shelf.add(data.$1, link: data.$2));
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
        if (shelf.queue.current?.book == item.id ||
            Transfer.active?.folder.parent.path == root.path) {
          message('Сначала приостановите загрузку главы');
          return;
        }
        await shelf.queue.dropBook(item.id);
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
    catalog.dispose();
    search.dispose();
    super.dispose();
  }

  bool searching = false;
  late String order =
      widget.history.settings?.getString('library.order') ??
      'Недавно добавленные';
  Future<void> addMenu() async {
    final action = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Text(
                    'Добавить в библиотеку',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.link_rounded, color: accent),
                  title: const Text('По ссылке'),
                  subtitle: const Text(
                    'ReManga, MangaLib, AniLibria, Dream Cast',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, 1),
                ),
                ListTile(
                  leading: const Icon(Icons.folder_open_rounded, color: accent),
                  title: const Text('С устройства'),
                  subtitle: const Text('Архив CBZ или ZIP'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (action != null && mounted) {
      await guard(action == 1 ? addLink : importBook);
    }
  }

  Widget resumeCard() {
    final id = widget.history.last;
    if (id == null) return const SizedBox.shrink();
    final online = id.startsWith('online/');
    final item = shelf.items
        .where(
          (i) =>
              i.status != 'Прочитано' &&
              (online
                  ? id.startsWith('online/${i.id}/') && i.source != null
                  : i.id == id && i.bytes != null),
        )
        .firstOrNull;
    if (item == null) return const SizedBox.shrink();
    final meta = widget.history.settings?.getStringList('reader.lastOnline');
    final known =
        online && meta != null && meta.length == 3 && meta.first == id;
    final total = online
        ? (known ? int.tryParse(meta.last) : null)
        : item.count;
    final chapter = known ? 'Глава ${meta[1]} · ' : '';
    final current = (widget.history.positions[id] ?? 0).floor() + 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Material(
        clipBehavior: Clip.antiAlias,
        color: const Color(0xff242033),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          onTap: () {
            if (online) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      ChapterList(item, shelf, widget.history, resume: id),
                ),
              );
            } else {
              guard(() => read(item));
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                SizedBox(width: 68, height: 95, child: BookCover(item)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Продолжить чтение',
                        style: TextStyle(
                          fontSize: 12,
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '$chapterСтр. $current${total == null ? "" : " из $total"}',
                        style: const TextStyle(fontSize: 12, color: muted),
                      ),
                      if (total != null && total > 0) ...[
                        const SizedBox(height: 9),
                        AnimatedMeter(current / total),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const CircleAvatar(
                  radius: 20,
                  backgroundColor: accent,
                  child: Icon(Icons.play_arrow_rounded, color: ink, size: 26),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget menu(Item item) => PopupMenuButton<String>(
    tooltip: 'Статус и удаление',
    icon: const Icon(Icons.more_horiz_rounded, size: 21),
    onSelected: (v) => guard(() => change(item, v)),
    itemBuilder: (_) => [
      for (final s in [...statuses, 'Удалить'])
        PopupMenuItem(
          value: s,
          child: Row(
            children: [
              Icon(
                s == 'Удалить'
                    ? Icons.delete_outline_rounded
                    : s == item.status
                    ? Icons.check_circle_rounded
                    : Icons.circle_outlined,
                color: s == 'Удалить'
                    ? const Color(0xffff9a97)
                    : s == item.status
                    ? accent
                    : muted,
                size: 18,
              ),
              const SizedBox(width: 12),
              Text(s),
            ],
          ),
        ),
    ],
  );
  Widget bookTile(Item item, int index) {
    final cover = HeroMode(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: Hero(tag: 'cover/${item.id}', child: BookCover(item)),
    );
    final site = item.source?.site ?? item.link?.host ?? 'CBZ';
    final fresh = shelf.watchedBook(item.id)?.fresh.length ?? 0;
    final position = widget.history.positions[item.id];
    final status = '${item.status}${fresh > 0 ? " · +$fresh" : ""}';
    final content = grid
        ? InkWell(
            onTap: () => guard(() => read(item)),
            borderRadius: radius,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 0.72,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      cover,
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Material(
                          color: const Color(0xd91b1c25),
                          shape: const CircleBorder(),
                          child: SizedBox.square(
                            dimension: 36,
                            child: menu(item),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 7,
                        right: 7,
                        bottom: 7,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(7),
                              color: const Color(0xe5101116),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              child: Text(
                                site,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11,
                                  color: Colors.white,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(15) * 2.5,
                  child: Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      height: 1.25,
                      letterSpacing: -.2,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: item.status == 'Читаю'
                            ? accent
                            : item.status == 'Прочитано'
                            ? const Color(0xff70daba)
                            : muted,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 6),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: muted),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          )
        : Material(
            color: panel,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => guard(() => read(item)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                child: Row(
                  children: [
                    SizedBox(width: 60, height: 82, child: cover),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            site,
                            style: const TextStyle(
                              color: accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              height: 1.22,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            position == null
                                ? status
                                : '$status · Стр. ${position.floor() + 1}',
                            style: const TextStyle(fontSize: 12, color: muted),
                          ),
                        ],
                      ),
                    ),
                    menu(item),
                  ],
                ),
              ),
            ),
          );
    return Reveal(
      key: ValueKey(item.id),
      order: index < 6 ? index : 0,
      child: content,
    );
  }

  Widget toolbar(int count) => Row(
    children: [
      Expanded(
        child: Text(
          'Моя полка  ·  $count',
          style: const TextStyle(
            fontSize: 19,
            letterSpacing: -.4,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      PopupMenuButton<String>(
        initialValue: order,
        tooltip: 'Сортировка',
        icon: const Icon(Icons.sort_rounded, color: muted),
        onSelected: (s) {
          setState(() => order = s);
          widget.history.settings?.setString('library.order', s);
        },
        itemBuilder: (_) => [
          for (final s in ['Недавно добавленные', 'По названию', 'По статусу'])
            PopupMenuItem(value: s, child: Text(s)),
        ],
      ),
      IconButton(
        tooltip: grid ? 'Показать списком' : 'Показать обложки',
        icon: AnimatedSwitcher(
          duration: motion(context),
          child: Icon(
            grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
            key: ValueKey(grid),
            color: muted,
          ),
        ),
        onPressed: () {
          setState(() => grid = !grid);
          widget.history.settings?.setBool('library.grid', grid);
        },
      ),
    ],
  );

  Widget filters() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final s in ['Все', ...statuses])
          Padding(
            padding: const EdgeInsets.only(right: 7),
            child: Semantics(
              button: true,
              selected: filter == s,
              child: GestureDetector(
                onTap: () => setState(() => filter = s),
                child: AnimatedContainer(
                  duration: motion(context),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: filter == s ? accent : panel,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: motion(context),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: filter == s ? ink : const Color(0xffc7c7d3),
                    ),
                    child: Text(s),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget header() => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Row(
      children: [
        Expanded(
          child: Text(
            destinations[tab].$1,
            style: const TextStyle(
              fontSize: 29,
              height: 1.2,
              fontWeight: FontWeight.w800,
              letterSpacing: -1,
            ),
          ),
        ),
        if (tab == 0) ...[
          IconButton(
            tooltip: 'Поиск',
            onPressed: () {
              setState(() {
                searching = !searching;
                if (!searching) {
                  search.clear();
                  query = '';
                }
              });
            },
            icon: AnimatedSwitcher(
              duration: motion(context),
              child: Icon(
                searching ? Icons.close_rounded : Icons.search_rounded,
                key: ValueKey(searching),
                size: 26,
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton.filled(
            tooltip: 'Добавить книгу',
            onPressed: busy ? null : addMenu,
            icon: const Icon(Icons.add_rounded, size: 26),
          ),
        ],
      ],
    ),
  );

  Widget library(List<Item> items) {
    if (order == 'По названию') {
      items.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    }
    if (order == 'По статусу') {
      items.sort(
        (a, b) =>
            statuses.indexOf(a.status).compareTo(statuses.indexOf(b.status)),
      );
    }
    return CustomScrollView(
      key: PageStorageKey('library-$filter-$grid'),
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header(),
              MotionSize(
                duration: motion(context),
                alignment: Alignment.topCenter,
                child: searching
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: 18),
                        child: TextField(
                          controller: search,
                          autofocus: true,
                          onChanged: (v) => setState(() => query = v),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Название, жанр или сайт',
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (fetching) const LinearProgressIndicator(),
              if (!searching && filter == 'Все') resumeCard(),
              if (shelf.items.isNotEmpty) ...[
                filters(),
                const SizedBox(height: 12),
                toolbar(items.length),
                const SizedBox(height: 8),
              ],
              if (items.isEmpty && shelf.items.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      'На этой полке пока нет книг',
                      style: TextStyle(color: muted),
                    ),
                  ),
                ),
              if (shelf.items.isEmpty && !searching) ...[
                Material(
                  color: panel,
                  borderRadius: radius,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(
                          Icons.auto_stories_rounded,
                          size: 42,
                          color: accent,
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Первая книга',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Выберите мангу в каталоге, вставьте ссылку или откройте архив с устройства.',
                          textAlign: TextAlign.center,
                          style: TextStyle(height: 1.5, color: muted),
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: busy ? null : () => changeTab(1),
                          icon: const Icon(Icons.explore_outlined),
                          label: const Text('Открыть каталог'),
                        ),
                        TextButton.icon(
                          onPressed: busy ? null : () => guard(addLink),
                          icon: const Icon(Icons.link_rounded),
                          label: const Text('Добавить ссылку'),
                        ),
                        TextButton.icon(
                          onPressed: busy ? null : () => guard(importBook),
                          icon: const Icon(Icons.folder_open_rounded),
                          label: const Text('Открыть CBZ'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (items.isNotEmpty && grid)
          SliverLayoutBuilder(
            builder: (context, box) {
              final columns = (box.crossAxisExtent / 152).floor().clamp(2, 5);
              final width =
                  (box.crossAxisExtent - (columns - 1) * 14) / columns;
              return SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 20,
                  mainAxisExtent:
                      width / 0.72 +
                      MediaQuery.textScalerOf(context).scale(15) * 4.0 +
                      14,
                ),
                itemCount: items.length,
                itemBuilder: (_, i) => bookTile(items[i], i),
              );
            },
          )
        else if (items.isNotEmpty)
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: bookTile(items[i], i),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 26)),
      ],
    );
  }

  void changeTab(int i, {AnimeLink? initial}) {
    FocusScope.of(context).unfocus();
    setState(() {
      tab = i;
      animeStart = initial;
    });
  }

  static const destinations = [
    (
      'Библиотека',
      Icons.collections_bookmark_outlined,
      Icons.collections_bookmark_rounded,
    ),
    ('Каталог', Icons.explore_outlined, Icons.explore_rounded),
    ('Аниме', Icons.smart_display_outlined, Icons.smart_display_rounded),
    (
      'Обновления',
      Icons.notifications_none_rounded,
      Icons.notifications_rounded,
    ),
    ('Загрузки', Icons.download_outlined, Icons.download_rounded),
  ];

  Widget destinationIcon(int i) {
    final icon = Icon(destinations[i].$2);
    if (i == 3) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          shelf,
          anime,
          if (shelf.android) appUpdates,
        ]),
        builder: (_, _) {
          final count =
              (shelf.android && appUpdates.available ? 1 : 0) +
              anime.fresh +
              shelf.watched.fold<int>(0, (n, w) => n + w.fresh.length);
          return Badge.count(
            count: count,
            isLabelVisible: count > 0,
            backgroundColor: accent,
            textColor: ink,
            child: icon,
          );
        },
      );
    }
    if (i != 4) return icon;
    return ListenableBuilder(
      listenable: shelf.queue,
      builder: (_, _) => Badge.count(
        count: shelf.queue.items.length,
        isLabelVisible: !shelf.queue.empty,
        backgroundColor: accent,
        textColor: ink,
        child: icon,
      ),
    );
  }

  Widget navigationRail(bool extended) {
    final labels =
        !extended && MediaQuery.textScalerOf(context).scale(11) <= 12;
    return NavigationRail(
      extended: extended,
      scrollable: true,
      minWidth: 92,
      minExtendedWidth: 210,
      backgroundColor: panel,
      selectedIndex: tab,
      onDestinationSelected: changeTab,
      indicatorColor: const Color(0xff393050),
      selectedIconTheme: const IconThemeData(color: accent),
      unselectedIconTheme: const IconThemeData(color: muted),
      labelType: labels
          ? NavigationRailLabelType.all
          : NavigationRailLabelType.none,
      selectedLabelTextStyle: const TextStyle(
        fontFamily: 'Roboto',
        fontSize: 11,
        color: accent,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: const TextStyle(
        fontFamily: 'Roboto',
        fontSize: 11,
        color: muted,
        fontWeight: FontWeight.w500,
      ),
      leading: Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_stories_rounded, size: 31, color: accent),
            if (extended)
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: Text(
                  'DreamLib',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.6,
                  ),
                ),
              ),
          ],
        ),
      ),
      destinations: [
        for (final (i, section) in destinations.indexed)
          NavigationRailDestination(
            icon: Tooltip(
              message: section.$1,
              excludeFromSemantics: true,
              child: destinationIcon(i),
            ),
            selectedIcon: Icon(section.$3),
            label: Text(section.$1),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final useRail = size.width >= 600;
    final extended =
        size.width >= 1100 && MediaQuery.textScalerOf(context).scale(16) <= 19;
    return Scaffold(
      bottomNavigationBar: useRail
          ? null
          : NavigationBar(
              selectedIndex: tab,
              animationDuration: motion(context, 320),
              labelBehavior:
                  size.width < 385 ||
                      MediaQuery.textScalerOf(context).scale(11) > 12
                  ? NavigationDestinationLabelBehavior.onlyShowSelected
                  : NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: changeTab,
              destinations: [
                for (final (i, section) in destinations.indexed)
                  NavigationDestination(
                    icon: destinationIcon(i),
                    selectedIcon: Icon(section.$3),
                    label: section.$1,
                  ),
              ],
            ),
      body: SafeArea(
        bottom: useRail,
        child: Row(
          children: [
            if (useRail) navigationRail(extended),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 980),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        shelf,
                        widget.history,
                        anime,
                      ]),
                      builder: (context, _) {
                        final items = shelf.items
                            .where(
                              (i) =>
                                  i.matches(query) &&
                                  (filter == 'Все' || filter == i.status),
                            )
                            .toList();
                        return Reveal(
                          key: ValueKey(tab),
                          child: tab == 0
                              ? library(items)
                              : tab == 1
                              ? CatalogScreen(
                                  catalog,
                                  shelf,
                                  widget.history,
                                  paste: busy ? null : () => guard(addLink),
                                  openSite: busy
                                      ? null
                                      : () => guard(
                                          () => external(catalog.site.page),
                                        ),
                                  adding: fetching,
                                )
                              : tab == 2
                              ? AnimeScreen(
                                  anime,
                                  header(),
                                  initial: animeStart,
                                )
                              : ListView(
                                  key: PageStorageKey('tab$tab'),
                                  padding: const EdgeInsets.only(bottom: 24),
                                  children: [
                                    header(),
                                    if (fetching)
                                      const LinearProgressIndicator(),
                                    if (tab == 4)
                                      DownloadsView(shelf, widget.history)
                                    else
                                      Updates(
                                        shelf,
                                        widget.history,
                                        checking
                                            ? null
                                            : () => check(manual: true),
                                      ),
                                  ],
                                ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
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
  TitleSource? get title =>
      TitleSource.match(Uri.tryParse(url.trim()) ?? Uri());
  AnimeLink? get animeLink => AnimeLink.match(Uri.tryParse(url.trim()));
  bool get anime => animeLink != null;
  String? error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(anime ? 'Ссылка на аниме' : 'Ссылка на книгу'),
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
          if (!anime)
            TextField(
              onChanged: (v) => name = v,
              decoration: const InputDecoration(
                labelText: 'Название (необязательно)',
              ),
            ),
          const SizedBox(height: 16),
          if (anime)
            Text(
              animeLink!.catalog
                  ? (animeLink!.schedule
                        ? 'Откроем расписание Dream Cast по дням недели.'
                        : 'Откроем каталог Dream Cast с поиском по названию.')
                  : '${animeLink!.source.label} · Добавим в «Мои аниме» обложку, описание и опубликованные серии.',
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
            Navigator.pop(context, (name, parseLink(url)));
          } on FormatException catch (e) {
            setState(() => error = e.message);
          }
        },
        child: Text(
          animeLink?.catalog == true
              ? 'Открыть'
              : title != null || anime
              ? 'Добавить'
              : 'Сохранить',
        ),
      ),
    ],
  );
}
