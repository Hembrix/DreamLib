import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'shelf.dart';
import 'title_source.dart';
import 'chapter_list.dart';
import 'library.dart';

class BookCover extends StatelessWidget {
  final Item item;
  const BookCover(this.item, {super.key});
  @override
  Widget build(BuildContext context) {
    final data = item.cover;
    final fallback = ColoredBox(
      color: const Color(0xff223044),
      child: Center(
        child: Icon(
          item.feed != null
              ? Icons.rss_feed
              : item.link == null
              ? Icons.auto_stories_outlined
              : Icons.bookmark_outline,
          size: 42,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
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
  const TitlePage(this.shelf, this.id, this.history, {super.key});
  @override
  State<TitlePage> createState() => _TitlePageState();
}

class _TitlePageState extends State<TitlePage> {
  bool busy = false, expanded = false;

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> refresh(TitleSource source) async {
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.shelf,
    builder: (context, _) {
      final item = widget.shelf.items
          .where((i) => i.id == widget.id)
          .firstOrNull;
      final source = item?.source;
      if (item == null || source == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Карточка удалена')),
        );
      }
      final info = item.info;
      final text = Theme.of(context).textTheme;
      final chapters = <String, Uri>{};
      void add(Uri uri) {
        if (TitleSource.match(uri)?.key == source.key) chapters[uri.path] = uri;
      }

      if (info?.first != null) add(Uri.parse(info!.first!));
      if (source.chapter != null) add(source.original);
      for (final link in item.chapters) {
        add(link);
      }
      final entries = chapters.values.toList()
        ..sort((a, b) => orderKey(a.path).compareTo(orderKey(b.path)));
      return Scaffold(
        appBar: AppBar(
          title: Text(source.site),
          actions: [
            IconButton(
              tooltip: 'Обновить карточку',
              onPressed: busy ? null : () => refresh(source),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                children: [
                  if (busy) const LinearProgressIndicator(),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: MediaQuery.sizeOf(context).width >= 600
                            ? 192
                            : 116,
                        child: AspectRatio(
                          aspectRatio: 0.7,
                          child: BookCover(item),
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: text.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (info != null && info.name != item.title)
                              Text(info.name, style: text.bodyMedium),
                            const SizedBox(height: 14),
                            DropdownButton<String>(
                              value: item.status,
                              isExpanded: true,
                              underline: const SizedBox(),
                              items: [
                                for (final s in const [
                                  'В планах',
                                  'Читаю',
                                  'Прочитано',
                                ])
                                  DropdownMenuItem(value: s, child: Text(s)),
                              ],
                              onChanged: (s) async {
                                if (s != null) {
                                  try {
                                    await widget.shelf.status(item, s);
                                  } catch (_) {
                                    message('Не удалось сохранить статус');
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            ChapterList(item, widget.shelf, widget.history),
                      ),
                    ),
                    icon: const Icon(Icons.menu_book_rounded),
                    label: const Text('Читать главы'),
                  ),
                  TextButton.icon(
                    onPressed: () => open(source.contents),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text('Главы на ${source.site}'),
                  ),
                  TextButton(
                    onPressed: () => open(source.page),
                    child: const Text('Открыть страницу произведения'),
                  ),
                  if (info == null)
                    const Text(
                      'Ссылка сохранена. Нажмите ↻, чтобы загрузить описание и обложку.',
                    ),
                  if (info != null && info.genres.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final genre in info.genres)
                          Container(
                            decoration: BoxDecoration(
                              color: const Color(0xff233338),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Text(
                              genre,
                              style: text.labelMedium?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (info != null && info.description.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text(
                      info.description,
                      maxLines: expanded ? null : 6,
                      overflow: expanded
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: const TextStyle(height: 1.55),
                    ),
                    if (info.description.length > 100)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(() => expanded = !expanded),
                          child: Text(
                            expanded ? 'Свернуть' : 'Полное описание',
                          ),
                        ),
                      ),
                  ],
                  if (info != null && info.branches.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text('Перевод', style: text.titleMedium),
                    for (final b in info.branches)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(b),
                      ),
                  ],
                  const SizedBox(height: 24),
                  Text('Ссылки на главы', style: text.titleLarge),
                  const SizedBox(height: 8),
                  const Text(
                    'Нажмите на главу для чтения или на стрелку, чтобы открыть сайт.',
                    style: TextStyle(color: Colors.white70, height: 1.5),
                  ),
                  for (final uri in entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        info?.first != null &&
                                Uri.parse(info!.first!).path == uri.path
                            ? 'Первая глава'
                            : TitleSource.match(uri)!.chapter ?? 'Глава',
                      ),
                      trailing: IconButton(
                        tooltip: 'На сайте',
                        icon: const Icon(Icons.open_in_new, size: 18),
                        onPressed: () => open(uri),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ChapterList(
                            item,
                            widget.shelf,
                            widget.history,
                            requested: uri,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
