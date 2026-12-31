import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'shelf.dart';
import 'discovery.dart';
import 'title_source.dart';
import 'title_header.dart';
import 'chapter_list.dart';
import 'library.dart';
import 'manga_catalog.dart';
import 'style.dart';

const _white = Color(0xfff5f4fb);
const _section = TextStyle(
  color: _white,
  fontWeight: FontWeight.w700,
  fontSize: 19,
  letterSpacing: -.3,
);

class BookCover extends StatelessWidget {
  final Item item;
  const BookCover(this.item, {super.key});
  @override
  Widget build(BuildContext context) {
    final data = item.cover;
    final fallback = ColoredBox(
      color: const Color(0xff282533),
      child: Center(
        child: Icon(
          item.link == null
              ? Icons.auto_stories_outlined
              : Icons.bookmark_outline,
          size: 42,
          color: accent,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: data == null
          ? fallback
          : Image.memory(
              data,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class TitlePage extends StatefulWidget {
  final Shelf shelf;
  final String id;
  final History history;
  final CatalogTitle? preview;
  final Future<Uint8List?>? previewCover;
  final MangaApi api;
  const TitlePage(
    this.shelf,
    this.id,
    this.history, {
    super.key,
    this.preview,
    this.previewCover,
    this.api = const MangaApi(),
  });
  @override
  State<TitlePage> createState() => _TitlePageState();
}

class _TitlePageState extends State<TitlePage> {
  bool busy = false;
  bool saving = false, previewError = false;
  Item? draft;
  Future<void>? pending;

  @override
  void initState() {
    super.initState();
    final title = widget.preview;
    if (title != null) {
      draft = Item(
        title.key,
        title.title,
        link: title.source.page,
        info: TitleInfo(
          title.title,
          '',
          title.genres,
          const [],
          null,
          title.cover,
        ),
      );
      pending = loadPreview(title);
    }
  }

  Future<void> loadPreview(CatalogTitle title) async {
    busy = true;
    previewError = false;
    final cover = widget.previewCover;
    if (cover != null) {
      cover.then((bytes) {
        if (!mounted || bytes == null || draft == null) return;
        final item = draft!;
        setState(
          () => draft = Item(
            item.id,
            item.title,
            link: item.link,
            info: item.info,
            cover: bytes,
          ),
        );
      });
    }
    try {
      final info = await widget.api.details(title);
      if (!mounted) return;
      draft = Item(
        title.key,
        info.name,
        link: title.source.page,
        info: info,
        cover: draft?.cover,
      );
    } catch (_) {
      previewError = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<Item?> savePreview() async {
    if (saving || draft == null) return null;
    setState(() => saving = true);
    try {
      await pending;
      if (!mounted) return null;
      final item = draft!;
      final bytes = item.cover ?? await widget.previewCover;
      if (!mounted) return null;
      final saved = await widget.shelf.saveTitle(
        item.source!,
        info: item.info,
        cover: bytes,
      );
      if (mounted && saved != null) setState(() => draft = null);
      return saved;
    } catch (_) {
      message('Не удалось добавить книгу. Попробуйте ещё раз.');
      return null;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> refresh(TitleSource source) async {
    if (draft != null) {
      setState(() {
        pending = loadPreview(widget.preview!);
      });
      return pending!;
    }
    setState(() => busy = true);
    try {
      final info = await source.fetch();
      final cover = await source.cover(info.image);
      await widget.shelf.saveTitle(
        source,
        info: info,
        cover: cover,
        refreshId: widget.id,
      );
      message('Карточка обновлена');
    } catch (_) {
      message('Не удалось обновить. Сохранённые данные доступны.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> open(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    message('Не удалось открыть браузер');
  }

  bool allGenres = false;

  Future<void> chooseStatus(Item item) async {
    const choices = {
      'В планах': Icons.bookmark_border_rounded,
      'Читаю': Icons.auto_stories_rounded,
      'Прочитано': Icons.task_alt_rounded,
    };
    final next = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('Статус чтения', style: _section),
              ),
              for (final choice in choices.entries)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: Icon(choice.value),
                  selected: item.status == choice.key,
                  selectedColor: accent,
                  title: Text(choice.key),
                  trailing: item.status == choice.key
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(ctx, choice.key),
                ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
    if (!mounted || next == null || next == item.status) return;
    try {
      await widget.shelf.status(item, next);
    } catch (_) {
      message('Не удалось сохранить статус');
    }
  }

  Future<void> read(Item item, {Uri? uri, ReadingPoint? resume}) async {
    final book = draft == null ? item : await savePreview();
    if (book == null || !mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChapterList(
          book,
          widget.shelf,
          widget.history,
          requested: uri,
          resume: resume?.key,
          initialBranch: resume?.branch,
        ),
      ),
    );
  }

  Widget heading(Item item) {
    final info = item.info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (info != null && info.name != item.title) ...[
          Text(
            info.name,
            style: const TextStyle(color: muted, fontSize: 14, height: 1.35),
          ),
          const SizedBox(height: 8),
        ],
        if (widget.preview?.summary.isNotEmpty == true) ...[
          Text(
            widget.preview!.summary,
            style: const TextStyle(color: muted, height: 1.45),
          ),
          const SizedBox(height: 10),
        ],
        if (draft != null)
          OutlinedButton.icon(
            onPressed: saving
                ? null
                : () async {
                    if (await savePreview() != null) {
                      message('Добавлено в библиотеку');
                    }
                  },
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            ),
            icon: const Icon(Icons.bookmark_add_outlined, size: 19),
            label: Text(
              saving ? 'Сохранение…' : 'В библиотеку',
              textAlign: TextAlign.center,
            ),
          )
        else
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: accent,
              backgroundColor: const Color(0xff211f2d),
              side: const BorderSide(color: Color(0xff403755)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            onPressed: () => chooseStatus(item),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: AnimatedSwitcher(
                    duration: motion(context),
                    child: Text(
                      item.status,
                      key: ValueKey(item.status),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 19),
              ],
            ),
          ),
      ],
    );
  }

  Widget actions(Item item) {
    final point = draft == null && item.status != 'Прочитано'
        ? widget.history.resumeFor(item.id)
        : null;
    final primary = TitleAction(
      onPressed: saving ? null : () => read(item, resume: point),
      icon: point == null ? Icons.menu_book_rounded : Icons.play_arrow_rounded,
      label: point == null ? 'Читать главы' : 'Продолжить чтение',
      position: point?.label,
    );
    if (point == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          primary,
          if (draft != null) ...[
            const SizedBox(height: 8),
            const Text(
              'При открытии глав книга сохранится в библиотеке.',
              style: TextStyle(color: muted, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        if (box.maxWidth < scaler.scale(318)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              primary,
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => read(item),
                icon: const Icon(Icons.format_list_bulleted_rounded, size: 20),
                label: const Text('Читать главы', textAlign: TextAlign.center),
              ),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: primary),
            const SizedBox(width: 10),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: softPanel,
                foregroundColor: accent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 64),
              ),
              onPressed: () => read(item),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.format_list_bulleted_rounded, size: 21),
                  SizedBox(height: 4),
                  Text('Читать главы', style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget header(Item item) => TitleHeader(
    title: item.title,
    cover: Hero(tag: 'cover/${item.id}', child: BookCover(item)),
    details: heading(item),
    actions: actions(item),
  );

  Widget tags(List<String> labels, bool wide) {
    final limit = wide ? 7 : 4;
    Widget chip(String label, {bool interactive = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: interactive ? accent : const Color(0xffd0cfd9),
        ),
      ),
    );
    return MotionSize(
      duration: motion(context),
      alignment: Alignment.topLeft,
      curve: Curves.easeOutCubic,
      child: Wrap(
        spacing: 7,
        runSpacing: 7,
        children: [
          for (final genre in labels.take(allGenres ? labels.length : limit))
            Material(
              color: panel,
              borderRadius: BorderRadius.circular(18),
              child: chip(genre),
            ),
          if (labels.length > limit)
            Material(
              color: const Color(0xff29243a),
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => setState(() => allGenres = !allGenres),
                child: chip(
                  allGenres ? 'Свернуть' : '+${labels.length - limit}',
                  interactive: true,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget description(String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('О произведении', style: _section),
      const SizedBox(height: 10),
      TitleDescription(value),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.shelf, widget.history]),
    builder: (context, _) {
      final item =
          widget.shelf.items.where((i) => i.id == widget.id).firstOrNull ??
          draft;
      final source = item?.source;
      if (item == null || source == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Карточка удалена')),
        );
      }
      final info = item.info;
      final chapters = <String, Uri>{};
      void add(Uri uri) {
        if (TitleSource.match(uri)?.key == source.key) chapters[uri.path] = uri;
      }

      final first = info?.first == null ? null : Uri.tryParse(info!.first!);
      if (first != null) add(first);
      if (source.chapter != null) add(source.original);
      for (final link in item.chapters) {
        add(link);
      }
      final entries = chapters.values.toList()
        ..sort((a, b) => orderKey(a.path).compareTo(orderKey(b.path)));
      return Scaffold(
        backgroundColor: background,
        appBar: AppBar(
          backgroundColor: background,
          foregroundColor: _white,
          surfaceTintColor: Colors.transparent,
          titleSpacing: 4,
          title: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              source.site,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          actions: [
            TitleLookup.action(
              context,
              source.provider,
              item.info?.name ?? item.title,
            ),
            PopupMenuButton<Uri>(
              tooltip: 'Открыть на сайте',
              icon: const Icon(Icons.language_rounded),
              onSelected: open,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: source.page,
                  child: const Text('Страница произведения'),
                ),
                PopupMenuItem(
                  value: source.contents,
                  child: Text('Главы на ${source.site}'),
                ),
              ],
            ),
            IconButton(
              tooltip: 'Обновить карточку',
              onPressed: busy || saving ? null : () => refresh(source),
              icon: AnimatedSwitcher(
                duration: motion(context),
                child: busy
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          color: accent,
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded),
              ),
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 640;
                  final padding = wide ? 30.0 : 18.0;
                  return ListView(
                    padding: EdgeInsets.fromLTRB(padding, 16, padding, 44),
                    children: [
                      header(item),
                      const SizedBox(height: 16),
                      if (previewError && draft != null)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: Text(
                            'Описание недоступно. Нажмите ↻ для повторной загрузки.',
                            style: TextStyle(color: muted),
                          ),
                        ),
                      if (info == null)
                        const Text(
                          'Ссылка сохранена. Нажмите ↻, чтобы загрузить описание и обложку.',
                          style: TextStyle(color: muted, height: 1.5),
                        ),
                      if (info != null && info.genres.isNotEmpty) ...[
                        Reveal(order: 1, child: tags(info.genres, wide)),
                        const SizedBox(height: 24),
                      ],
                      if (info != null && info.description.isNotEmpty)
                        Reveal(order: 2, child: description(info.description)),
                      if (info != null && info.branches.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        const Text('Перевод', style: _section),
                        const SizedBox(height: 10),
                        for (final b in info.branches)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.translate_rounded,
                                  size: 18,
                                  color: accent,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    b,
                                    style: const TextStyle(
                                      color: muted,
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      if (entries.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        const Text('Ссылки на главы', style: _section),
                        const SizedBox(height: 12),
                        for (final uri in entries)
                          Card(
                            color: panel,
                            elevation: 0,
                            clipBehavior: Clip.antiAlias,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: const Icon(
                                Icons.bookmark_border_rounded,
                                color: accent,
                              ),
                              title: Text(
                                first?.path == uri.path
                                    ? 'Первая глава'
                                    : TitleSource.match(uri)!.chapter ??
                                          'Глава',
                                style: const TextStyle(
                                  color: _white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              trailing: IconButton(
                                tooltip: 'На сайте',
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  color: muted,
                                  size: 19,
                                ),
                                onPressed: () => open(uri),
                              ),
                              onTap: () => read(item, uri: uri),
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
    },
  );
}
