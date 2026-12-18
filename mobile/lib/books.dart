import 'package:image_size_getter/image_size_getter.dart' as img;

import 'package:archive/archive.dart';
import 'package:file_selector/file_selector.dart';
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
  const Books(this.shelf, this.history, this.demo, {super.key});
  @override
  State<Books> createState() => _BooksState();
}

class _BooksState extends State<Books> {
  String query = '', filter = 'Все';
  int tab = 0;
  bool busy = false;
  Shelf get shelf => widget.shelf;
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
        count: pages.length,
      ),
    );
  }

  Future<void> addLink() async {
    final data = await showDialog<(String, Uri)>(
      context: context,
      builder: (_) => const LinkDialog(),
    );
    if (data != null) result(await shelf.add(data.$1, link: data.$2));
  }

  Future<void> external(Uri url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      message('Браузер не открыл ссылку');
    }
  }

  Future<void> read(Item item) async {
    if (item.link != null) {
      await external(item.link!);
      return;
    }
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final pages = unpack(item.bytes!);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => Comic(item, pages, widget.history)),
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
          '«${item.title}» исчезнет из списка. Оригинал и позиция чтения сохранятся.',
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
    if (ok == true) await shelf.remove(item);
  }

  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Widget tile(Item item) {
    final page = widget.history.positions[item.id]?.toInt();
    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(
          item.link == null ? Icons.auto_stories_outlined : Icons.open_in_new,
          color: accent,
        ),
        title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '${item.status}  ·  ${item.link?.host ?? "CBZ  ·  ${(page ?? 0) + 1} / ${item.count}"}',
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
                  Text(
                    tab == 0 ? 'Библиотека' : 'Каталог',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (tab == 0) ...[
                    TextField(
                      controller: search,
                      onChanged: (v) => setState(() => query = v),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: 'Название или сайт',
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
                      'Выберите сайт, скопируйте ссылку на произведение и добавьте её в библиотеку. Чтение откроется на сайте.',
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
                    for (final item in items) tile(item),
                  ] else ...[
                    for (final pair in sources.entries)
                      Card(
                        color: panel,
                        child: ListTile(
                          title: Text(pair.key),
                          subtitle: Text(pair.value),
                          trailing: const Icon(Icons.open_in_new),
                          onTap: () =>
                              guard(() => external(Uri.https(pair.value, '/'))),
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
              );
            },
          ),
        ),
      ),
    ),
  );
}

class LinkDialog extends StatefulWidget {
  const LinkDialog({super.key});
  @override
  State<LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<LinkDialog> {
  String url = '', name = '';
  String? error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ссылка на книгу'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            autofocus: true,
            keyboardType: TextInputType.url,
            onChanged: (v) => url = v,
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
        child: const Text('Сохранить'),
      ),
    ],
  );
}

class Comic extends StatefulWidget {
  final Item item;
  final List<ArchiveFile> pages;
  final History history;
  const Comic(this.item, this.pages, this.history, {super.key});
  @override
  State<Comic> createState() => _ComicState();
}

class _ComicState extends State<Comic> {
  late int page = widget.history.positions[widget.item.id]?.toInt() ?? 0;
  late final controller = PageController(initialPage: page);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.history.save(widget.item.id, page.toDouble());
    });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: Text(widget.item.title)),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: controller,
              itemCount: widget.pages.length,
              onPageChanged: (i) {
                setState(() => page = i);
                widget.history.save(widget.item.id, i.toDouble());
              },
              itemBuilder: (_, i) => InteractiveViewer(
                maxScale: 5,
                child: Image.memory(
                  widget.pages[i].content,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Center(child: Text('Не удалось показать страницу')),
                ),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                tooltip: 'Назад',
                onPressed: page == 0
                    ? null
                    : () => controller.jumpToPage(page - 1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${page + 1} / ${widget.pages.length}'),
              IconButton(
                tooltip: 'Вперёд',
                onPressed: page + 1 == widget.pages.length
                    ? null
                    : () => controller.jumpToPage(page + 1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
