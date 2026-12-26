import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'catalog_filters.dart';
import 'catalog_session.dart';
import 'library.dart';
import 'manga_catalog.dart';
import 'shelf.dart';
import 'style.dart';
import 'title_page.dart';

class CatalogScreen extends StatefulWidget {
  final CatalogSession catalog;
  final Shelf shelf;
  final History history;
  final VoidCallback? paste;
  final VoidCallback? openSite;
  final bool adding;
  const CatalogScreen(
    this.catalog,
    this.shelf,
    this.history, {
    required this.paste,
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
    widget.history.settings?.setString('catalog.site', value.name);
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

  void open(CatalogTitle book, Item? saved) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => saved != null
            ? TitlePage(widget.shelf, saved.id, widget.history)
            : TitlePage(
                widget.shelf,
                book.key,
                widget.history,
                preview: book,
                api: catalog.api,
                previewCover: catalog.covers.request(book),
              ),
      ),
    );
  }

  Widget heading(BuildContext context, double width) {
    final compact = MediaQuery.textScalerOf(context).scale(16) > 20;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: const Text(
                'Каталог',
                style: TextStyle(
                  fontSize: 29,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                ),
              ),
            ),
          ),
          if (compact)
            IconButton(
              tooltip: 'Вставить ссылку',
              onPressed: widget.paste,
              icon: const Icon(Icons.add_link_rounded, color: accent),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width * .5),
              child: TextButton(
                onPressed: widget.paste,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (width >= 325) ...[
                      const Icon(Icons.add_link_rounded, size: 19),
                      const SizedBox(width: 6),
                    ],
                    const Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Вставить ссылку'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          IconButton(
            tooltip: 'Открыть ${catalog.site.label} в браузере',
            onPressed: widget.openSite,
            icon: const Icon(Icons.open_in_new_rounded),
          ),
        ],
      ),
    );
  }

  Widget platforms() => DecoratedBox(
    decoration: const BoxDecoration(color: panel, borderRadius: radius),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (final site in MangaSite.values)
            Expanded(
              child: Semantics(
                selected: site == catalog.site,
                button: true,
                child: Material(
                  animationDuration: motion(context, 150),
                  color: site == catalog.site ? accent : panel,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => select(site),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          site.label,
                          style: TextStyle(
                            fontSize: 15,
                            color: site == catalog.site ? ink : muted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget searchBar() => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: search,
            autocorrect: false,
            textInputAction: TextInputAction.search,
            onChanged: (v) {
              top();
              catalog.search(v);
            },
            onSubmitted: submit,
            decoration: InputDecoration(
              hintText: 'Поиск по названию',
              hintMaxLines: 1,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 14,
              ),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: catalog.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Очистить поиск',
                      onPressed: clear,
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        IconButton.filledTonal(
          tooltip: 'Фильтры каталога',
          style: IconButton.styleFrom(
            minimumSize: const Size(50, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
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
      ],
    ),
  );

  Widget sorting() => SingleChildScrollView(
    key: const PageStorageKey('catalog-sort'),
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final order in MangaOrder.values)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              showCheckmark: false,
              selected: catalog.order == order,
              label: Text(order.label),
              selectedColor: const Color(0xff3d335c),
              backgroundColor: panel,
              side: BorderSide.none,
              labelStyle: TextStyle(
                color: catalog.order == order ? const Color(0xffe6deff) : muted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              onSelected: (_) {
                if (catalog.order == order) return;
                FocusScope.of(context).unfocus();
                top();
                unawaited(catalog.sort(order));
              },
            ),
          ),
      ],
    ),
  );

  Widget queryBar(double width) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      heading(context, width),
      platforms(),
      searchBar(),
      const SizedBox(height: 8),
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
                  SliverToBoxAdapter(child: queryBar(box.maxWidth)),
                  if (feed.titles.isNotEmpty)
                    SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: gap,
                        mainAxisExtent: height,
                      ),
                      itemCount: feed.titles.length,
                      itemBuilder: (context, index) {
                        final book = feed.titles[index];
                        final item = saved[book.key];
                        return Reveal(
                          key: ValueKey(book.key),
                          order: index < 6 ? index : 0,
                          child: _Tile(
                            book,
                            coverHeight,
                            catalog.covers,
                            item,
                            () => open(book, item),
                          ),
                        );
                      },
                    ),
                  SliverToBoxAdapter(child: footer(feed)),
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
                    Hero(
                      tag: 'cover/${saved?.id ?? book.key}',
                      child: ColoredBox(
                        color: panel,
                        child: FutureBuilder<Uint8List?>(
                          future: saved?.cover == null
                              ? covers.request(book)
                              : null,
                          initialData: saved?.cover,
                          builder: (context, snapshot) {
                            final bytes = saved?.cover ?? snapshot.data;
                            const missing = Center(
                              child: Icon(
                                Icons.auto_stories_outlined,
                                size: 32,
                                color: muted,
                              ),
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
                    ),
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
