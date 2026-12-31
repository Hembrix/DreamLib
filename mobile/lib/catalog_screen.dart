import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'browse_controls.dart';
import 'catalog_filters.dart';
import 'catalog_session.dart';
import 'library.dart';
import 'manga_catalog.dart';
import 'shelf.dart';
import 'saved_catalog.dart';
import 'source_picker.dart';
import 'style.dart';
import 'title_page.dart';

class CatalogScreen extends StatefulWidget {
  final CatalogSession catalog;
  final Shelf shelf;
  final History history;
  final VoidCallback? paste;
  final VoidCallback? openSite;
  final bool adding;
  final SourcePreferences preferences;
  final Widget Function(String) tabs;
  const CatalogScreen(
    this.catalog,
    this.shelf,
    this.history, {
    required this.paste,
    required this.preferences,
    required this.tabs,
    required this.openSite,
    this.adding = false,
    super.key,
  });
  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  CatalogSession get catalog => widget.catalog;
  late final search = TextEditingController(text: catalog.text);
  late final scroll = ScrollController(
    initialScrollOffset: catalog.feed.offset,
    keepScrollOffset: false,
  )..addListener(nearEnd);
  late bool showUp = catalog.feed.offset > 680;

  @override
  void initState() {
    super.initState();
    unawaited(catalog.start());
  }

  @override
  void dispose() {
    if (scroll.hasClients) {
      catalog.feed.offset = scroll.offset.clamp(0.0, double.infinity);
    }
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  void nearEnd() {
    if (!scroll.hasClients) return;
    final pos = scroll.position;
    if (!pos.outOfRange) catalog.feed.offset = pos.pixels;
    if ((pos.pixels > 680) != showUp) setState(() => showUp = !showUp);
    if (pos.extentAfter < 440 && pos.pixels > 0 && !pos.outOfRange) {
      unawaited(catalog.next());
    }
  }

  void top() {
    if (scroll.hasClients && scroll.offset != 0) scroll.jumpTo(0);
  }

  void select(MangaSite value) {
    if (catalog.site == value) return;
    FocusScope.of(context).unfocus();
    if (scroll.hasClients) {
      catalog.feed.offset = scroll.offset.clamp(0.0, double.infinity);
    }
    unawaited(catalog.select(value));
    widget.history.settings?.setString('catalog.site', value.id);
    final offset = catalog.feed.offset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && catalog.site == value && scroll.hasClients) {
        scroll.jumpTo(offset.clamp(0.0, scroll.position.maxScrollExtent));
      }
    });
  }

  void clear() {
    search.clear();
    top();
    catalog.search('');
  }

  void submit(String value) {
    FocusScope.of(context).unfocus();
    top();
    catalog.search(value, submit: true);
  }

  Future<void> filters() async {
    FocusScope.of(context).unfocus();
    final selected = await showCatalogFilters(context, catalog);
    if (!mounted || selected == null) return;
    top();
    await catalog.apply(selected);
  }

  Widget searchBar() => SourceSearch<MangaSite>(
    sources: MangaSite.values,
    selected: catalog.site,
    preferences: widget.preferences,
    onSelect: select,
    controller: search,
    hint:
        MediaQuery.sizeOf(context).width <
            MediaQuery.textScalerOf(context).scale(310)
        ? 'Поиск манги'
        : 'Поиск по названию',
    onChanged: (v) {
      top();
      catalog.search(v);
    },
    onSubmitted: submit,
    onClear: clear,
    action: IconButton.filledTonal(
      tooltip: 'Фильтры каталога',
      style: IconButton.styleFrom(
        minimumSize: const Size(50, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: catalog.filtered ? accent : softPanel,
        foregroundColor: catalog.filtered ? ink : accent,
      ),
      onPressed: filters,
      icon: Badge.count(
        count: catalog.feed.filter.count,
        isLabelVisible: catalog.filtered,
        backgroundColor: ink,
        textColor: Colors.white,
        child: const Icon(Icons.tune_rounded),
      ),
    ),
  );

  Widget sorting() => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final compact = box.maxWidth < scaler.scale(338);
      final twoRows = box.maxWidth < scaler.scale(274);
      Widget choice(MangaOrder order) {
        final active = catalog.order == order;
        final label = switch (order) {
          MangaOrder.popular when compact && !twoRows => 'Топ',
          MangaOrder.rating => 'Рейтинг',
          _ => order.label,
        };
        return Semantics(
          selected: active,
          button: true,
          label: order.label,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              if (active) return;
              FocusScope.of(context).unfocus();
              top();
              unawaited(catalog.sort(order));
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 46),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 9),
                  ExcludeSemantics(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        style: TextStyle(
                          color: active ? accent : muted,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  AnimatedContainer(
                    duration: motion(context, 180),
                    height: 3,
                    width: active ? 28 : 0,
                    decoration: const BoxDecoration(
                      color: accent,
                      borderRadius: radius,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      if (twoRows) {
        return Wrap(
          children: [
            for (final order in MangaOrder.values)
              SizedBox(width: box.maxWidth / 2, child: choice(order)),
          ],
        );
      }
      return Row(
        children: [
          for (final order in MangaOrder.values)
            Expanded(
              flex: switch (order) {
                MangaOrder.popular => compact ? 6 : 11,
                MangaOrder.updates => 11,
                _ => 9,
              },
              child: choice(order),
            ),
        ],
      );
    },
  );

  Widget queryBar() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CatalogHeading(
        catalog.site,
        paste: widget.paste,
        openSite: widget.openSite,
      ),
      widget.tabs(search.text),
      searchBar(),
      const SizedBox(height: 6),
      sorting(),
      if (catalog.filtered)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: filters,
                  style: TextButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: EdgeInsets.zero,
                  ),
                  child: Text(
                    catalog.feed.filter.labels.join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Сбросить фильтры',
                onPressed: () {
                  top();
                  unawaited(catalog.apply(const CatalogFilter()));
                },
                icon: const Icon(Icons.close_rounded, color: muted),
              ),
            ],
          ),
        ),
      if (widget.adding) const LinearProgressIndicator(),
      const SizedBox(height: 10),
    ],
  );

  Widget message(
    IconData icon,
    String title,
    String? action,
    VoidCallback? onTap,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
    child: Column(
      children: [
        Icon(icon, size: 35, color: accent),
        const SizedBox(height: 12),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        if (action != null) ...[
          const SizedBox(height: 12),
          OutlinedButton(onPressed: onTap, child: Text(action)),
        ],
      ],
    ),
  );

  Widget footer(CatalogFeed feed) {
    if (feed.loading || catalog.waiting) {
      return const Padding(
        padding: EdgeInsets.all(22),
        child: Center(
          child: SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (feed.error != null) {
      return message(
        Icons.cloud_off_rounded,
        feed.error!,
        'Повторить',
        catalog.retry,
      );
    }
    if (feed.more) {
      return Center(
        child: TextButton(
          onPressed: catalog.next,
          child: const Text('Показать ещё'),
        ),
      );
    }
    if (feed.limited) {
      return message(
        Icons.info_outline_rounded,
        'Сайт ограничил список. Уточните поиск или выберите фильтры.',
        'Фильтры',
        filters,
      );
    }
    if (feed.titles.isEmpty) {
      final reset = catalog.filtered || catalog.text.isNotEmpty;
      return message(
        Icons.search_off_rounded,
        reset ? 'По вашему запросу ничего не нашлось' : 'Список пока пуст',
        reset ? 'Сбросить поиск и фильтры' : 'Обновить',
        () {
          top();
          if (reset) {
            search.clear();
            unawaited(catalog.reset());
          } else {
            unawaited(catalog.refresh());
          }
        },
      );
    }
    return const Padding(
      padding: EdgeInsets.all(22),
      child: Text(
        'Все результаты загружены',
        textAlign: TextAlign.center,
        style: TextStyle(color: muted),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([catalog, widget.shelf]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final feed = catalog.feed;
        final saved = <String, Item>{
          for (final item in widget.shelf.items)
            if (item.source case final source?) source.key: item,
        };
        final local =
            feed.error != null && feed.titles.isEmpty && !catalog.filtered
            ? savedBooks(saved.values, catalog.site, catalog.text)
            : const <CatalogTitle>[];
        final titles = local.isEmpty ? feed.titles : local;
        final columns = (box.maxWidth / 158).round().clamp(2, 6);
        const gap = 12.0;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        final scale = MediaQuery.textScalerOf(context);
        final coverHeight = width * 1.41;
        final height =
            coverHeight + scale.scale(14) * 2.65 + scale.scale(12) * 1.4 + 16;
        return Stack(
          children: [
            RefreshIndicator(
              onRefresh: catalog.refresh,
              child: CustomScrollView(
                controller: scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(child: queryBar()),
                  if (local.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              feed.error!,
                              style: const TextStyle(color: muted),
                            ),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  'Из библиотеки · ${local.length}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 17,
                                  ),
                                ),
                                TextButton(
                                  onPressed: catalog.retry,
                                  child: const Text('Повторить'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (titles.isNotEmpty)
                    SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: gap,
                        mainAxisExtent: height,
                      ),
                      itemCount: titles.length,
                      itemBuilder: (context, index) {
                        final book = titles[index];
                        final item = saved[book.key];
                        return Reveal(
                          key: ValueKey(book.key),
                          order: index < 6 ? index : 0,
                          child: _Tile(
                            book,
                            coverHeight,
                            catalog.covers,
                            item,
                            () => openCatalogTitle(
                              context,
                              widget.shelf,
                              widget.history,
                              catalog,
                              book,
                              item,
                            ),
                          ),
                        );
                      },
                    ),
                  if (local.isEmpty) SliverToBoxAdapter(child: footer(feed)),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            ),
            if (showUp)
              Positioned(
                right: 4,
                bottom: 14,
                child: FloatingActionButton.small(
                  heroTag: null,
                  tooltip: 'В начало каталога',
                  onPressed: () {
                    if (motion(context) == Duration.zero) {
                      top();
                    } else {
                      scroll.animateTo(
                        0,
                        duration: motion(context, 320),
                        curve: Curves.easeOutCubic,
                      );
                    }
                  },
                  child: const Icon(Icons.keyboard_arrow_up_rounded),
                ),
              ),
          ],
        );
      },
    ),
  );
}

void openCatalogTitle(
  BuildContext context,
  Shelf shelf,
  History history,
  CatalogSession catalog,
  CatalogTitle book,
  Item? saved,
) {
  FocusScope.of(context).unfocus();
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => saved != null
          ? TitlePage(shelf, saved.id, history)
          : TitlePage(
              shelf,
              book.key,
              history,
              preview: book,
              api: catalog.api,
              previewCover: catalog.covers.request(book),
            ),
    ),
  );
}

class CatalogCover extends StatelessWidget {
  final CatalogTitle book;
  final CatalogCovers covers;
  final Item? saved;
  const CatalogCover(this.book, this.covers, this.saved, {super.key});

  @override
  Widget build(BuildContext context) => Hero(
    tag: 'cover/${saved?.id ?? book.key}',
    child: ColoredBox(
      color: panel,
      child: FutureBuilder<Uint8List?>(
        future: saved?.cover == null ? covers.request(book) : null,
        initialData: saved?.cover,
        builder: (context, snapshot) {
          final bytes = saved?.cover ?? snapshot.data;
          const missing = Center(
            child: Icon(Icons.auto_stories_outlined, size: 32, color: muted),
          );
          if (bytes == null) return missing;
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => missing,
          );
        },
      ),
    ),
  );
}

class _Tile extends StatelessWidget {
  final CatalogTitle book;
  final double height;
  final CatalogCovers covers;
  final Item? saved;
  final VoidCallback open;
  const _Tile(this.book, this.height, this.covers, this.saved, this.open);

  @override
  Widget build(BuildContext context) => Semantics(
    label: [
      book.title,
      book.summary,
      if (saved != null) 'В библиотеке',
    ].join(', '),
    button: true,
    onTap: open,
    excludeSemantics: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: open,
        borderRadius: radius,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: height,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CatalogCover(book, covers, saved),
                    if (book.rating != null)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0xe9101116),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.star_rounded,
                                  size: 15,
                                  color: Color(0xffffd681),
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  book.rating!.toStringAsFixed(1),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (saved != null)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: const Icon(
                            Icons.bookmark_rounded,
                            size: 16,
                            color: ink,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                height: 1.27,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              book.caption.isEmpty ? book.source.site : book.caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: muted, height: 1.3),
            ),
          ],
        ),
      ),
    ),
  );
}
