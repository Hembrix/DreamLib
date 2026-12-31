import 'package:material_ui/material_ui.dart';

import 'anime_screen.dart';
import 'browse_controls.dart';
import 'catalog_screen.dart';
import 'catalog_search.dart';
import 'catalog_session.dart';
import 'library.dart';
import 'media_sources.dart';
import 'shelf.dart';
import 'saved_catalog.dart';
import 'search_sites.dart';
import 'source_picker.dart';
import 'style.dart';

enum _Scope {
  all('Все', null),
  books('Книги', MediaKind.books),
  anime('Аниме', MediaKind.anime);

  const _Scope(this.label, this.kind);
  final String label;
  final MediaKind? kind;
}

class GlobalSearch extends StatefulWidget {
  final Shelf shelf;
  final History history;
  final CatalogSession catalog;
  final SourcePreferences preferences;
  final String initial;
  final MediaSource? exclude;

  const GlobalSearch(
    this.shelf,
    this.history,
    this.catalog,
    this.preferences, {
    this.initial = '',
    this.exclude,
    super.key,
  });

  @override
  State<GlobalSearch> createState() => _GlobalSearchState();
}

class _GlobalSearchState extends State<GlobalSearch> {
  late final field = TextEditingController(text: widget.initial);
  late final search = CatalogSearch(
    widget.catalog.api,
    widget.shelf.anime.providers,
  );
  final scroll = ScrollController();
  final shown = <String, int>{};
  late _Scope scope = _Scope.values.firstWhere(
    (s) => s.kind == widget.exclude?.kind,
  );
  bool pinnedOnly = false;
  String? issue;
  String? opening;
  bool saving = false;

  List<MediaSource> get sources => widget.preferences
      .ordered(mediaSources)
      .where(
        (site) =>
            widget.preferences.searchable(site) &&
            site != widget.exclude &&
            (scope.kind == null || site.kind == scope.kind) &&
            (!pinnedOnly || widget.preferences.pinned(site)),
      )
      .toList();

  @override
  void initState() {
    super.initState();
    widget.preferences.addListener(selectionChanged);
  }

  @override
  void didUpdateWidget(GlobalSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preferences != oldWidget.preferences) {
      oldWidget.preferences.removeListener(selectionChanged);
      widget.preferences.addListener(selectionChanged);
      selectionChanged();
    }
  }

  void selectionChanged() {
    final prefs = widget.preferences;
    if (!mediaSources.any(prefs.pinned)) pinnedOnly = false;
    search.restrictTo(mediaSources.where(prefs.searchable));
    shown.removeWhere((id, _) => !search.groups.any((g) => g.source.id == id));
    setState(() {
      issue = null;
      checkSelection();
    });
  }

  Future<void> choose() async {
    FocusScope.of(context).unfocus();
    final sites = await chooseSearchSites(context, widget.preferences);
    if (sites == null || !mounted) return;
    setState(() => saving = true);
    try {
      await widget.preferences.selectSearchSites(mediaSources, sites);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось сохранить выбор сайтов')),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void checkSelection() {
    // A wider selection requires an explicit submission before the
    // title can be sent to a new site.
    if (search.term.isNotEmpty &&
        sources.any(
          (source) => !search.groups.any((group) => group.source == source),
        )) {
      search.clear();
      shown.clear();
    }
  }

  @override
  void dispose() {
    widget.preferences.removeListener(selectionChanged);
    field.dispose();
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  void top() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void reset() {
    field.clear();
    setState(() {
      issue = null;
      shown.clear();
      search.clear();
    });
    top();
  }

  void filter(_Scope value, bool starred) {
    if (value == scope && starred == pinnedOnly) return;
    setState(() {
      scope = value;
      pinnedOnly = starred;
      issue = null;
      checkSelection();
    });
    top();
  }

  void submit() {
    if (saving) return;
    final selected = sources;
    final error = titleProblem(field.text);
    setState(() {
      issue = selected.isEmpty ? 'Выберите сайты для поиска' : error;
      if (issue == null) {
        FocusScope.of(context).unfocus();
        shown.clear();
        search.submit(field.text, selected);
      }
    });
    top();
  }

  Future<void> open(TitleMatch hit, Item? saved) async {
    if (opening != null) return;
    if (hit is BookMatch) {
      openCatalogTitle(
        context,
        widget.shelf,
        widget.history,
        widget.catalog,
        hit.book,
        saved,
      );
      return;
    }
    final info = (hit as AnimeMatch).info;
    final library = widget.shelf.anime;
    final item = library.items[info.key];
    final term = search.term;
    setState(() => opening = hit.key);
    try {
      final release = item?.release ?? await library.refresh(info);
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          search.term != term ||
          !sources.contains(hit.source)) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => AnimeDetail(library, release, cached: item != null),
        ),
      );
    } catch (_) {
      if (mounted && search.term == term && sources.contains(hit.source)) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Не удалось открыть аниме на ${info.source.label}'),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => opening = null);
    }
  }

  Widget form(BuildContext context, double width) {
    final compact = width < MediaQuery.textScalerOf(context).scale(334);
    final hasStars = mediaSources.any(widget.preferences.pinned);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                autofocus: widget.initial.isEmpty,
                controller: field,
                autocorrect: false,
                minLines: 1,
                maxLines: 2,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => submit(),
                onChanged: (_) => setState(() => issue = null),
                decoration: InputDecoration(
                  prefixIcon: compact ? null : const Icon(Icons.search_rounded),
                  hintText: 'Название',
                  hintMaxLines: 1,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  suffixIcon: field.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить поиск',
                          onPressed: reset,
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (compact)
              IconButton.filled(
                onPressed: submit,
                tooltip: 'Найти',
                icon: const Icon(Icons.search_rounded),
              )
            else
              FilledButton(
                onPressed: submit,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(86, 50),
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                ),
                child: const Text('Найти'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SectionSwitch<_Scope>(
                options: _Scope.values,
                selected: scope,
                label: (s) => s.label,
                onSelect: (s) => filter(s, pinnedOnly),
              ),
            ),
            if (hasStars) ...[
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Только избранные сайты',
                isSelected: pinnedOnly,
                selectedIcon: const Icon(Icons.star_rounded, color: accent),
                icon: const Icon(Icons.star_border_rounded, color: muted),
                onPressed: () => filter(scope, !pinnedOnly),
              ),
            ],
          ],
        ),
        if (issue != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              issue!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget intro(List<MediaSource> sites) => Material(
    color: panel,
    borderRadius: radius,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Источники · ${sites.length}',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
          ),
          if (sites.isEmpty) ...[
            const SizedBox(height: 8),
            Text(
              pinnedOnly
                  ? 'Здесь нет избранных сайтов для поиска. Отключите фильтр со звездой или измените выбор.'
                  : 'Нет других сайтов для поиска в этом разделе. Измените выбор или откройте другой раздел.',
            ),
            TextButton(
              onPressed: saving ? null : choose,
              child: const Text('Выбрать сайты'),
            ),
          ],
          for (final kind in MediaKind.values)
            if (sites.any((s) => s.kind == kind)) ...[
              const SizedBox(height: 14),
              Text(
                kind.label,
                style: const TextStyle(
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                sites
                    .where((s) => s.kind == kind)
                    .map((s) => s.label)
                    .join('  ·  '),
              ),
            ],
          if (sites.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text(
              'Сайты получат только введённое название после нажатия «Найти».',
              style: TextStyle(color: muted, height: 1.4),
            ),
          ],
        ],
      ),
    ),
  );

  Widget row(TitleMatch hit, Item? saved, {required bool online}) {
    final anime = widget.shelf.anime.items[hit.key];
    final inLibrary = hit is BookMatch ? saved != null : anime != null;
    final cover = switch (hit) {
      BookMatch() => CatalogCover(hit.book, widget.catalog.covers, saved),
      AnimeMatch() => AnimePoster(
        hit.info,
        bytes: anime?.cover,
        network: online,
      ),
    };
    return InkWell(
      key: ValueKey(hit.key),
      onTap: opening == null ? () => open(hit, saved) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(width: 46, height: 64, child: cover),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hit.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  if (hit.caption.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      hit.caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: muted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            if (opening == hit.key)
              const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (inLibrary)
              const Icon(
                Icons.bookmark_rounded,
                size: 20,
                color: accent,
                semanticLabel: 'В библиотеке',
              )
            else
              const Icon(Icons.chevron_right_rounded, color: muted),
          ],
        ),
      ),
    );
  }

  Widget groupCard(SearchGroup group, Map<String, Item> saved) {
    final source = group.source;
    final limit = shown[source.id] ?? 2;
    final offline = group.failed && group.page == 0;
    final hits = !offline
        ? group.items
        : switch (source) {
            MangaSite() => savedBooks(
              saved.values,
              source,
              group.term,
            ).map(BookMatch.new).toList(),
            AnimeSource() => savedAnime(
              widget.shelf.anime,
              source,
              group.term,
            ).map(AnimeMatch.new).toList(),
            _ => const <TitleMatch>[],
          };
    final extra = hits.length > limit;
    final count = hits.length;
    return Material(
      key: ValueKey(source.id),
      color: panel,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
            child: Row(
              children: [
                Icon(
                  source.kind == MediaKind.books
                      ? Icons.menu_book_rounded
                      : Icons.smart_display_outlined,
                  semanticLabel: source.kind.label,
                  color: accent,
                  size: 21,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    source.label,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (widget.preferences.pinned(source))
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Icon(Icons.star_rounded, color: accent, size: 18),
                  ),
                if (count > 0)
                  Text(
                    group.more ? '$count+' : '$count',
                    style: const TextStyle(
                      color: muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
          if (offline && count > 0)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                'Из библиотеки',
                style: TextStyle(color: accent, fontWeight: FontWeight.w600),
              ),
            ),
          for (final hit in hits.take(limit))
            row(hit, saved[hit.key], online: !offline),
          if (group.loading)
            const LinearProgressIndicator()
          else if (group.failed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    group.items.isEmpty
                        ? 'Сайт недоступен'
                        : 'Не удалось загрузить ещё',
                    style: const TextStyle(color: muted),
                  ),
                  TextButton(
                    onPressed: () => search.request(group),
                    child: const Text('Повторить'),
                  ),
                ],
              ),
            )
          else if (count == 0)
            const Padding(
              padding: EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: Text('Ничего не найдено', style: TextStyle(color: muted)),
            ),
          if (extra || (group.more && !group.loading && !group.failed))
            TextButton(
              onPressed: () {
                setState(() => shown[source.id] = limit + 5);
                if (!extra) search.request(group);
              },
              child: Text(
                extra
                    ? 'Показать ещё · ${count - limit}'
                    : 'Следующая страница',
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      actions: [
        IconButton(
          tooltip: 'Сайты для поиска',
          onPressed: saving ? null : choose,
          icon: Badge(
            isLabelVisible: !mediaSources.every(widget.preferences.searchable),
            backgroundColor: accent,
            child: const Icon(Icons.tune_rounded),
          ),
        ),
        const SizedBox(width: 4),
      ],
      title: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          widget.exclude == null ? 'Поиск по сайтам' : 'На других сайтах',
        ),
      ),
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: ListenableBuilder(
            listenable: Listenable.merge([
              search,
              widget.shelf,
              widget.shelf.anime,
            ]),
            builder: (context, _) => LayoutBuilder(
              builder: (context, box) {
                final sites = sources;
                final groups = search.groups
                    .where((g) => sites.contains(g.source))
                    .toList();
                final saved = <String, Item>{
                  for (final item in widget.shelf.items)
                    if (item.source case final source?) source.key: item,
                };
                final columns =
                    box.maxWidth >= MediaQuery.textScalerOf(context).scale(660)
                    ? 2
                    : 1;
                return CustomScrollView(
                  controller: scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            form(context, box.maxWidth - 32),
                            if (groups.isEmpty)
                              intro(sites)
                            else
                              Text(
                                'Результаты для «${search.term}»',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: muted),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      sliver: SliverList.builder(
                        itemCount: (groups.length / columns).ceil(),
                        itemBuilder: (_, index) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (int i = 0; i < columns; i++) ...[
                                if (i != 0) const SizedBox(width: 12),
                                Expanded(
                                  child: index * columns + i >= groups.length
                                      ? const SizedBox.shrink()
                                      : groupCard(
                                          groups[index * columns + i],
                                          saved,
                                        ),
                                ),
                              ],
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
    ),
  );
}
