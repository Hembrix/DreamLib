import 'package:material_ui/material_ui.dart';

import 'anime_grid.dart';
import 'anime_library.dart';
import 'anime_screen.dart' show AnimeDetail;
import 'anilibria.dart';
import 'library_tools.dart';
import 'library_query.dart';
import 'resume_panel.dart';
import 'saved_catalog.dart';
import 'style.dart';

enum AnimeStatus {
  planned('В планах'),
  watching('Смотрю'),
  waiting('Жду продолжения'),
  finished('Просмотрено');

  const AnimeStatus(this.label);
  final String label;
}

AnimeStatus viewingStatus(AnimeLibrary library, AnimeRelease data) {
  if (data.episodes.isNotEmpty &&
      library.watched(data) == data.episodes.length) {
    return data.awaitingEpisodes ? AnimeStatus.waiting : AnimeStatus.finished;
  }
  return library.last(data) == null
      ? AnimeStatus.planned
      : AnimeStatus.watching;
}

/// The saved list never depends on a catalog request. Refreshing individual
/// releases is an explicit action and keeps each title on its original site.
class AnimeShelf extends StatefulWidget {
  final AnimeLibrary library;
  final ShelfView view;
  final Widget header;
  final bool searching;
  final String query;
  final VoidCallback? openCatalog;
  final VoidCallback? addLink;

  const AnimeShelf(
    this.library,
    this.view, {
    required this.header,
    this.searching = false,
    this.query = '',
    this.openCatalog,
    this.addLink,
    super.key,
  });

  @override
  State<AnimeShelf> createState() => _AnimeShelfState();
}

class _AnimeShelfState extends State<AnimeShelf> {
  AnimeLibrary get library => widget.library;
  bool refreshing = false, failed = false, stopping = false;
  int completed = 0, total = 0;

  @override
  void initState() {
    super.initState();
    if (!library.loaded) load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    try {
      await library.reload();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> refreshSaved(List<SavedAnime> items) async {
    if (!mounted || refreshing) return;
    if (!library.loaded) return load();
    if (items.isEmpty) return;
    setState(() {
      refreshing = true;
      stopping = false;
      completed = 0;
      total = items.length;
    });
    try {
      final failedItems = await library.refreshSaved(
        items,
        stopped: () => !mounted || stopping,
        progress: (n) {
          if (mounted) setState(() => completed = n);
        },
      );
      if (!mounted || failedItems.isEmpty || stopping) return;
      final sites = failedItems
          .map((item) => item.release.info.source.label)
          .toSet();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Не удалось обновить · ${failedItems.length} ('
            '${sites.length == 1 ? sites.single : "сайтов · ${sites.length}"})',
          ),
          action: SnackBarAction(
            label: 'Повторить',
            onPressed: () => refreshSaved(failedItems),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось перечитать библиотеку аниме'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  Widget refreshProgress() => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              stopping
                  ? 'Завершаем запросы…'
                  : 'Проверено · $completed из $total',
            ),
          ),
          IconButton(
            tooltip: 'Остановить обновление серий',
            icon: const Icon(Icons.stop_circle_outlined, color: accent),
            onPressed: stopping ? null : () => setState(() => stopping = true),
          ),
        ],
      ),
      LinearProgressIndicator(value: completed / total, borderRadius: radius),
      const SizedBox(height: 12),
    ],
  );

  void open(AnimeSummary info) {
    final item = library.items[info.key];
    if (item == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AnimeDetail(library, item.release, cached: true),
      ),
    );
  }

  Widget continueWatching(List<(SavedAnime, AnimeEpisode)> recent) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: ResumePanel<(SavedAnime, AnimeEpisode)>(
      items: recent,
      action: 'Продолжить просмотр',
      historyTitle: 'Недавно смотрели',
      describe: (entry) {
        final (item, episode) = entry;
        final info = item.release.info;
        final progress = library.position(info.key, episode.id);
        return (
          cover: AnimePoster(info, bytes: item.cover, network: false),
          title: info.title,
          source: info.source.label,
          position: progress == null
              ? episode.label
              : '${episode.label} · ${videoTime(progress.position ~/ 1000)}',
          progress: progress?.fraction,
        );
      },
      onResume: (entry) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AnimeDetail(
            library,
            entry.$1.release,
            cached: true,
            selected: entry.$2.id,
            playOnOpen: true,
          ),
        ),
      ),
    ),
  );

  Widget empty() => Material(
    color: panel,
    borderRadius: radius,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.live_tv_rounded, size: 42, color: accent),
          const SizedBox(height: 14),
          const Text(
            'Первое аниме',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'Выберите аниме в каталоге или добавьте его по ссылке. После первого просмотра оно сохранится здесь.',
            textAlign: TextAlign.center,
            style: TextStyle(height: 1.5, color: muted),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: widget.openCatalog,
            icon: const Icon(Icons.explore_outlined),
            label: const Text('Открыть каталог'),
          ),
          TextButton.icon(
            onPressed: widget.addLink,
            icon: const Icon(Icons.link_rounded),
            label: const Text('Добавить ссылку'),
          ),
        ],
      ),
    ),
  );

  Widget row(SavedAnime item, AnimeStatus status) {
    final data = item.release;
    final info = data.info;
    final fresh = library.subscriptions[info.key]?.fresh.length ?? 0;
    return Padding(
      key: ValueKey(info.key),
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: panel,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => open(info),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  height: 91,
                  child: AnimePoster(info, bytes: item.cover, network: false),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        info.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${info.source.label} · ${library.watched(data)} из ${data.episodes.length}',
                        style: const TextStyle(color: muted, fontSize: 13),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        status.label,
                        style: const TextStyle(color: accent, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (fresh > 0)
                  ReleaseBadge(fresh, 'Новых серий')
                else
                  const Icon(Icons.chevron_right_rounded, color: muted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([library, widget.view]),
    builder: (context, _) {
      final view = widget.view;
      final sources = <String, String>{
        for (final saved in library.items.values)
          saved.release.info.source.id: saved.release.info.source.label,
      };
      final origin = sources.containsKey(view.origin) ? view.origin : null;
      final lastViewed = <SavedAnime, int>{};
      final statuses = <SavedAnime, AnimeStatus>{};
      final buckets = ShelfCounts(
        view,
        AnimeStatus.values.map((status) => status.label),
        subscriptions: library.subscriptions.isNotEmpty,
      );
      final items = <SavedAnime>[];
      final words = LibraryQuery(widget.query);
      for (final item in library.items.values) {
        final data = item.release;
        if (origin != null && data.info.source.id != origin) continue;
        if (!matchesAnime(data, words)) {
          continue;
        }
        final status = viewingStatus(library, data);
        if (!buckets.include(
          status.label,
          fresh: library.subscriptions[data.info.key]?.fresh.length,
        )) {
          continue;
        }
        items.add(item);
        statuses[item] = status;
        lastViewed[item] = library.lastTime(data);
      }
      items.sort((a, b) {
        final recent = lastViewed[b]!.compareTo(lastViewed[a]!);
        return recent != 0 ? recent : b.added.compareTo(a.added);
      });
      final recent = [
        if (!widget.searching && view.status == 'Все')
          for (final item in items)
            if (lastViewed[item]! > 0)
              if (library.resume(item.release) case final episode?)
                (item, episode),
      ];
      if (view.order == 'По названию') {
        items.sort(
          (a, b) => a.release.info.title.toLowerCase().compareTo(
            b.release.info.title.toLowerCase(),
          ),
        );
      } else if (view.order == 'По статусу') {
        items.sort((a, b) => statuses[a]!.index.compareTo(statuses[b]!.index));
      } else if (view.order == 'Недавно добавленные') {
        items.sort((a, b) => b.added.compareTo(a.added));
      }
      return RefreshIndicator(
        onRefresh: () => refreshSaved(items),
        child: CustomScrollView(
          key: PageStorageKey(
            'anime-shelf-${view.status}-$origin-${view.grid}-${widget.searching}',
          ),
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  widget.header,
                  if (refreshing)
                    refreshProgress()
                  else if (!library.loaded && !failed)
                    const LinearProgressIndicator(),
                  if (failed && !library.loaded)
                    TextButton(
                      onPressed: load,
                      child: const Text('Не удалось открыть список. Повторить'),
                    ),
                  if (recent.isNotEmpty) continueWatching(recent),
                  if (library.items.isNotEmpty)
                    LibraryTools(view, buckets.values, sources),
                  if (library.loaded &&
                      library.items.isEmpty &&
                      !widget.searching)
                    empty()
                  else if (library.loaded && items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: [
                          Text(
                            widget.query.trim().isNotEmpty
                                ? 'Ничего не найдено'
                                : 'На этой полке пока нет аниме',
                            style: const TextStyle(color: muted),
                          ),
                          if (view.status != 'Все' || origin != null)
                            TextButton(
                              onPressed: view.reset,
                              child: const Text('Сбросить фильтры'),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (view.grid && items.isNotEmpty)
              AnimeGrid(library, [
                for (final item in items) item.release.info,
              ], open: open)
            else if (items.isNotEmpty)
              SliverList.builder(
                itemCount: items.length,
                itemBuilder: (_, i) => row(items[i], statuses[items[i]]!),
              ),
            if (items.isNotEmpty && !widget.searching)
              SliverToBoxAdapter(
                child: Center(
                  child: TextButton.icon(
                    onPressed: refreshing
                        ? (stopping
                              ? null
                              : () => setState(() => stopping = true))
                        : () => refreshSaved(items),
                    icon: Icon(
                      refreshing
                          ? Icons.stop_circle_outlined
                          : Icons.refresh_rounded,
                    ),
                    label: Text(
                      refreshing
                          ? 'Остановить · $completed из $total'
                          : origin != null || view.status != 'Все'
                          ? 'Обновить серии · ${items.length}'
                          : 'Обновить серии',
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      );
    },
  );
}
