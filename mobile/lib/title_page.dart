import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'shelf.dart';
import 'title_source.dart';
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
  bool busy = false, expanded = false;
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

  Future<void> read(Item item, [Uri? uri]) async {
    final book = draft == null ? item : await savePreview();
    if (book == null || !mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ChapterList(book, widget.shelf, widget.history, requested: uri),
      ),
    );
  }

  Widget heading(Item item, {required bool wide}) {
    final info = item.info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.title,
          style: TextStyle(
            fontSize: wide ? 34 : 23,
            height: 1.13,
            letterSpacing: -.55,
            fontWeight: FontWeight.w800,
            color: _white,
          ),
        ),
        if (info != null && info.name != item.title) ...[
          const SizedBox(height: 7),
          Text(
            info.name,
            style: const TextStyle(color: muted, fontSize: 14, height: 1.35),
          ),
        ],
        if (widget.preview?.summary.isNotEmpty == true) ...[
          const SizedBox(height: 10),
          Text(
            widget.preview!.summary,
            style: const TextStyle(color: muted, height: 1.45),
          ),
        ],
        const SizedBox(height: 16),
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

  Widget actions(Item item, TitleSource source) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: ink,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          onPressed: saving ? null : () => read(item),
          icon: const Icon(Icons.menu_book_rounded, size: 21),
          label: const Text(
            'Читать главы',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        if (draft != null) ...[
          const SizedBox(height: 8),
          const Text(
            'При открытии глав книга сохранится в библиотеке.',
            style: TextStyle(color: muted, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: muted),
          onPressed: () => open(source.contents),
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: Text('Главы на ${source.site}'),
        ),
      ],
    );
  }

  Widget header(Item item, TitleSource source, double width) {
    final wide = width >= 580;
    final stacked =
        width < 288 ||
        (!wide && MediaQuery.textScalerOf(context).scale(23) > 30);
    final cover = Hero(
      tag: 'cover/${item.id}',
      child: SizedBox(
        width: stacked
            ? 150
            : wide
            ? 222
            : (width * .43).clamp(124, 182).toDouble(),
        child: AspectRatio(aspectRatio: .7, child: BookCover(item)),
      ),
    );
    final details = heading(item, wide: wide);
    final controls = actions(item, source);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stacked) ...[
          Center(child: cover),
          const SizedBox(height: 20),
          details,
        ] else
          Row(
            children: [
              cover,
              SizedBox(width: wide ? 32 : 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    details,
                    if (wide) ...[const SizedBox(height: 24), controls],
                  ],
                ),
              ),
            ],
          ),
        if (!wide) ...[const SizedBox(height: 20), controls],
      ],
    );
  }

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

  Widget description(String value) {
    const style = TextStyle(
      fontSize: 15,
      height: 1.54,
      color: Color(0xffd2d1db),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(
            text: value,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: Directionality.of(context),
          maxLines: 5,
        )..layout(maxWidth: box.maxWidth);
        final more = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('О произведении', style: _section),
            const SizedBox(height: 10),
            MotionSize(
              duration: motion(context),
              alignment: Alignment.topLeft,
              curve: Curves.easeOutCubic,
              child: Text(
                value,
                style: style,
                maxLines: expanded ? null : 5,
                overflow: expanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
            ),
            if (more)
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: accent,
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => setState(() => expanded = !expanded),
                icon: AnimatedRotation(
                  turns: expanded ? .5 : 0,
                  duration: motion(context),
                  child: const Icon(Icons.expand_more_rounded),
                ),
                label: Text(expanded ? 'Свернуть' : 'Полное описание'),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.shelf,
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
          title: Text(
            source.site,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              tooltip: 'Открыть страницу произведения',
              icon: const Icon(Icons.language_rounded),
              onPressed: () => open(source.page),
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
                      header(item, source, box.maxWidth - padding * 2),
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
                              onTap: () => read(item, uri),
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
