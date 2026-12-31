import 'dart:async';

import 'anime_shelf.dart';
import 'browse_controls.dart';
import 'catalog_screen.dart';
import 'global_search.dart';
import 'library_tools.dart';
import 'library_query.dart';
import 'media_sources.dart';
import 'discovery.dart';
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
import 'recent_reading.dart';

import 'package:file_selector/file_selector.dart';
import 'package:sembast/sembast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'library.dart';
import 'shelf.dart';
import 'saved_catalog.dart';

import 'style.dart';

const statuses = ['В планах', 'Читаю', 'Прочитано'];

enum _Section { library, catalog, updates, downloads }

class Books extends StatefulWidget {
  final Shelf shelf;
  final History history;
  final MangaApi mangaApi;
  final Discovery? discovery;
  const Books(
    this.shelf,
    this.history, {
    this.mangaApi = const MangaApi(),
    this.discovery,
    super.key,
  });
  @override
  State<Books> createState() => _BooksState();
}

class _BooksState extends State<Books> {
  String query = '';
  _Section tab = _Section.library;
  late MediaKind media = MediaKind.values.firstWhere(
    (kind) => kind.name == widget.history.settings?.getString('library.media'),
    orElse: () => MediaKind.books,
  );
  late final discovery =
      widget.discovery ?? Discovery(widget.history.settings, widget.mangaApi);
  late final preferences = discovery.preferences;
  late final catalog = discovery.catalog;
  late final bookView = ShelfView(MediaKind.books, widget.history.settings);
  late final animeView = ShelfView(MediaKind.anime, widget.history.settings);
  String get filter => bookView.status;
  String get order => bookView.order;
  bool get grid => bookView.grid;
  bool busy = false, fetching = false;
  Shelf get shelf => widget.shelf;
  AnimeLibrary get anime => shelf.anime;
  AnimeLink? animeStart;
  final animeSession = AnimeSession();
  late final AppLifecycleListener life;
  late final Timer timer;
  bool checking = false;
  bool active = true;
  @override
  void initState() {
    super.initState();
    final site = widget.history.settings?.getString('catalog.anime');
    if (site != null) anime.source = savedSource(AnimeSource.values, site);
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
    changeTab(_Section.updates);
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
    showAdded(MediaKind.books);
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
      builder: (_) => LinkDialog('', defaultKind: media),
    );
    if (data == null || !mounted) return;
    setState(() => fetching = true);
    final link = AnimeLink.match(data.$2);
    if (link != null) {
      if (link.catalog) {
        rememberAnimeSource(link.source);
        changeTab(_Section.catalog, kind: MediaKind.anime, initial: link);
        return;
      }
      try {
        final release = await anime.resolve(link);
        await anime.save(release);
        if (!mounted) return;
        rememberAnimeSource(link.source);
        showAdded(MediaKind.anime);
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
      showAdded(MediaKind.books);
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
    if (widget.discovery == null) discovery.dispose();
    bookView.dispose();
    animeView.dispose();
    search.dispose();
    super.dispose();
  }

  bool searching = false;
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
                  subtitle: Text(
                    mediaSources
                        .where((s) => s.kind == media)
                        .map((s) => s.label)
                        .join(', '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, 1),
                ),
                ListTile(
                  leading: const Icon(Icons.explore_outlined, color: accent),
                  title: const Text('Открыть каталог'),
                  subtitle: Text(media.label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, 3),
                ),
                if (media == MediaKind.books)
                  ListTile(
                    leading: const Icon(
                      Icons.folder_open_rounded,
                      color: accent,
                    ),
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
    if (action == 3 && mounted) {
      changeTab(_Section.catalog);
    } else if (action != null && mounted) {
      await guard(action == 1 ? addLink : importBook);
    }
  }

  void continueReading(Item item, ReadingPoint point) {
    if (item.bytes != null) {
      guard(() => read(item));
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChapterList(
          item,
          shelf,
          widget.history,
          resume: point.key,
          initialBranch: point.branch,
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
    final point = widget.history.resumeFor(item.id, pageCount: item.count);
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
                      if (fresh > 0)
                        Positioned(
                          top: 10,
                          left: 8,
                          child: ReleaseBadge(fresh, 'Новых глав'),
                        ),
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            const CircleAvatar(
                              radius: 15,
                              backgroundColor: Color(0xd91b1c25),
                            ),
                            menu(item),
                          ],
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
                Tooltip(
                  message: item.title,
                  excludeFromSemantics: true,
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
                        item.status,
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
                            point == null ? status : '$status · ${point.label}',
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

  void closeSearch() {
    FocusScope.of(context).unfocus();
    setState(() {
      searching = false;
      search.clear();
      query = '';
    });
  }

  Widget searchField() => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      controller: search,
      autofocus: true,
      textInputAction: TextInputAction.search,
      onChanged: (v) => setState(() => query = v),
      decoration: InputDecoration(
        prefixIcon: IconButton(
          tooltip: 'Закрыть поиск',
          onPressed: closeSearch,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        hintText: 'Название, жанр или сайт',
        hintStyle: const TextStyle(fontSize: 15, color: muted),
        suffixIcon: query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Очистить поиск',
                onPressed: () => setState(() {
                  search.clear();
                  query = '';
                }),
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    ),
  );

  Widget header() => Padding(
    padding: EdgeInsets.only(bottom: tab == _Section.library ? 2 : 12),
    child: Row(
      children: [
        Expanded(
          child: FittedBox(
            alignment: Alignment.centerLeft,
            fit: BoxFit.scaleDown,
            child: Text(
              destinations[tab.index].$1,
              style: const TextStyle(
                fontSize: 29,
                height: 1.2,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
              ),
            ),
          ),
        ),
        if (tab == _Section.library) ...[
          IconButton(
            tooltip: 'Поиск',
            onPressed: () => setState(() => searching = true),
            icon: const Icon(Icons.search_rounded, size: 26),
          ),
          const SizedBox(width: 4),
          IconButton.filled(
            tooltip: media == MediaKind.books
                ? 'Добавить книгу'
                : 'Добавить аниме',
            onPressed: busy ? null : addMenu,
            icon: const Icon(Icons.add_rounded, size: 26),
          ),
        ],
        if (tab == _Section.updates) ...[
          if (shelf.watched.isNotEmpty || anime.subscriptions.isNotEmpty)
            IconButton(
              tooltip: 'Проверить сейчас',
              onPressed: checking ? null : () => check(manual: true),
              icon: checking
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
          if (shelf.android)
            ListenableBuilder(
              listenable: appUpdates,
              builder: (_, _) => IconButton(
                tooltip: 'Настройки обновлений',
                onPressed: () => showUpdateSettings(context),
                icon: Badge(
                  isLabelVisible: appUpdates.failed,
                  child: const Icon(Icons.settings_outlined),
                ),
              ),
            ),
        ],
      ],
    ),
  );

  void searchSites([String input = '']) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GlobalSearch(
          shelf,
          widget.history,
          catalog,
          preferences,
          initial: tab == _Section.library ? query : input,
        ),
      ),
    );
  }

  Widget libraryHeader() {
    final filter = LibraryQuery(query);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (searching) searchField() else header(),
        MediaTabs(
          media,
          onChanged: changeMedia,
          counts: {
            MediaKind.books: filter.empty
                ? shelf.items.length
                : shelf.items.where((item) => item.matchesQuery(filter)).length,
            MediaKind.anime: filter.empty
                ? anime.items.length
                : anime.items.values
                      .where((item) => matchesAnime(item.release, filter))
                      .length,
          },
          onSearch: searching ? searchSites : null,
        ),
        if (fetching) const LinearProgressIndicator(),
      ],
    );
  }

  Widget library() => PopScope(
    canPop: !searching,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && searching) closeSearch();
    },
    child: media == MediaKind.books
        ? books()
        : AnimeShelf(
            anime,
            animeView,
            header: libraryHeader(),
            searching: searching,
            query: query,
            openCatalog: busy ? null : () => changeTab(_Section.catalog),
            addLink: busy ? null : () => guard(addLink),
          ),
  );

  Widget books() {
    final words = LibraryQuery(query);
    final origins = <String, String>{};
    final from = <Item, String>{};
    for (final item in shelf.items) {
      final source = item.source?.provider;
      final id = source?.id ?? (item.link == null ? 'local' : 'external');
      origins[id] =
          source?.label ??
          (item.link == null ? 'С устройства' : 'Другие ссылки');
      from[item] = id;
    }
    final origin = origins.containsKey(bookView.origin)
        ? bookView.origin
        : null;
    final tracked = {
      for (final entry in shelf.watched) entry.book: entry.fresh.length,
    };
    final buckets = ShelfCounts(
      bookView,
      statuses,
      subscriptions: tracked.isNotEmpty,
    );
    final counts = buckets.values;
    final items = <Item>[];
    for (final item in shelf.items) {
      if (origin != null && from[item] != origin) continue;
      if (!item.matchesQuery(words)) continue;
      if (buckets.include(item.status, fresh: tracked[item.id])) {
        items.add(item);
      }
    }
    if (order == 'Недавно читали') {
      final unread = {for (final item in items) item.id: item};
      items
        ..clear()
        ..addAll([
          for (final id in widget.history.recentBooks) ?unread.remove(id),
          ...unread.values,
        ]);
    }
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
      key: PageStorageKey('library-$filter-$origin-$grid-$searching'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              libraryHeader(),
              if (!searching && filter == 'Все')
                RecentReading(items, widget.history, continueReading),
              if (shelf.items.isNotEmpty)
                LibraryTools(bookView, counts, origins),
              if (items.isEmpty && (shelf.items.isNotEmpty || searching))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Column(
                      children: [
                        Text(
                          query.trim().isNotEmpty
                              ? 'Ничего не найдено'
                              : 'На этой полке пока нет книг',
                          style: const TextStyle(color: muted),
                        ),
                        if (filter != 'Все' && counts['Все']! > 0)
                          TextButton(
                            onPressed: () => bookView.selectStatus('Все'),
                            child: Text(
                              'Показать на всех полках · ${counts['Все']}',
                            ),
                          )
                        else if (filter != 'Все' || origin != null)
                          TextButton(
                            onPressed: bookView.reset,
                            child: const Text('Сбросить фильтры'),
                          ),
                      ],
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
                          onPressed: busy
                              ? null
                              : () => changeTab(_Section.catalog),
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

  void rememberAnimeSource(AnimeSource source) {
    anime.source = source;
    widget.history.settings?.setString('catalog.anime', source.id);
  }

  void showAdded(MediaKind kind) {
    (kind == MediaKind.books ? bookView : animeView).reset();
    closeSearch();
    changeTab(_Section.library, kind: kind);
  }

  void changeMedia(MediaKind kind) {
    if (kind == media) return;
    changeTab(tab, kind: kind);
  }

  void changeTab(_Section next, {MediaKind? kind, AnimeLink? initial}) {
    FocusScope.of(context).unfocus();
    setState(() {
      tab = next;
      if (kind != null && kind != media) {
        media = kind;
        widget.history.settings?.setString('library.media', media.name);
      }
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
    (
      'Обновления',
      Icons.notifications_none_rounded,
      Icons.notifications_rounded,
    ),
    ('Загрузки', Icons.download_outlined, Icons.download_rounded),
  ];

  static const shortLabels = ['Полка', 'Каталог', 'Новое', 'Загрузки'];

  Widget destinationIcon(int i) {
    final icon = Icon(destinations[i].$2);
    if (i == _Section.updates.index) {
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
    if (i != _Section.downloads.index) return icon;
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

  Widget catalogPage() {
    Widget tabs(String text) => MediaTabs(
      media,
      onChanged: changeMedia,
      onSearch: () => searchSites(text.contains('://') ? '' : text.trim()),
    );
    final paste = busy ? null : () => guard(addLink);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) changeTab(_Section.library);
      },
      child: media == MediaKind.books
          ? CatalogScreen(
              catalog,
              shelf,
              widget.history,
              preferences: preferences,
              tabs: tabs,
              paste: paste,
              adding: fetching,
              openSite: busy
                  ? null
                  : () => guard(() => external(catalog.site.page)),
            )
          : AnimeScreen(
              anime,
              tabs,
              key: ValueKey(animeStart),
              preferences: preferences,
              initial: animeStart,
              session: animeSession,
              paste: paste,
              openSite: busy
                  ? null
                  : () => guard(
                      () => external(Uri.https(anime.source.host, '/')),
                    ),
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
      selectedIndex: tab.index,
      onDestinationSelected: (i) => changeTab(_Section.values[i]),
      indicatorColor: const Color(0xff393050),
      selectedIconTheme: const IconThemeData(color: accent),
      unselectedIconTheme: const IconThemeData(color: muted),
      labelType: labels
          ? NavigationRailLabelType.all
          : NavigationRailLabelType.none,
      selectedLabelTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: extended ? 14 : 11,
        color: accent,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: extended ? 14 : 11,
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
    final short = size.width < MediaQuery.textScalerOf(context).scale(344);
    final extended =
        size.width >= 1100 && MediaQuery.textScalerOf(context).scale(16) <= 19;
    return Scaffold(
      bottomNavigationBar: useRail
          ? null
          : MediaQuery.withClampedTextScaling(
              maxScaleFactor: (size.width / (short ? 290 : 344))
                  .clamp(1.0, 1.4)
                  .toDouble(),
              child: NavigationBar(
                selectedIndex: tab.index,
                animationDuration: motion(context, 320),
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                onDestinationSelected: (i) => changeTab(_Section.values[i]),
                destinations: [
                  for (final (i, section) in destinations.indexed)
                    NavigationDestination(
                      icon: destinationIcon(i),
                      selectedIcon: Icon(section.$3),
                      tooltip: section.$1,
                      label: short ? shortLabels[i] : section.$1,
                    ),
                ],
              ),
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
                        bookView,
                        widget.history,
                        anime,
                      ]),
                      builder: (context, _) {
                        return Reveal(
                          key: ValueKey(tab),
                          child: switch (tab) {
                            _Section.library => library(),
                            _Section.catalog => catalogPage(),
                            _ => ListView(
                              key: PageStorageKey('tab$tab'),
                              padding: const EdgeInsets.only(bottom: 24),
                              children: [
                                header(),
                                if (fetching) const LinearProgressIndicator(),
                                if (tab == _Section.downloads)
                                  DownloadsView(shelf, widget.history)
                                else
                                  Updates(shelf, widget.history),
                              ],
                            ),
                          },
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
  final MediaKind defaultKind;
  const LinkDialog(
    this.initial, {
    this.defaultKind = MediaKind.books,
    super.key,
  });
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
  bool get animeInput =>
      anime || url.trim().isEmpty && widget.defaultKind == MediaKind.anime;
  String? error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(animeInput ? 'Ссылка на аниме' : 'Ссылка на книгу'),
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
          if (!animeInput)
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
                        ? 'Откроем расписание ${animeLink!.source.label} по дням недели.'
                        : 'Откроем каталог ${animeLink!.source.label} с поиском по названию.')
                  : '${animeLink!.source.label} · Добавим в библиотеку обложку, описание и опубликованные серии.',
            )
          else if (animeInput)
            const Text('Вставьте ссылку на аниме с поддерживаемого сайта.')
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
