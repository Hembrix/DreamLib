import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anime_library.dart';
import 'anilibria.dart';
import 'dream_cast.dart';
import 'style.dart';

const _example =
    'https://aniliberty.top/anime/releases/sakurasou-no-pet-na-kanojo';

void _message(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

class _Poster extends StatelessWidget {
  final AnimeSummary info;
  final Uint8List? bytes;
  final bool network;
  const _Poster(this.info, {this.bytes, this.network = true});
  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: softPanel,
      child: Center(child: Icon(Icons.movie_outlined, size: 38, color: accent)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: bytes != null
          ? Image.memory(
              bytes!,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => placeholder,
            )
          : !network || info.poster == null
          ? placeholder
          : Image.network(
              info.poster!.toString(),
              headers: {'Referer': '${info.page.origin}/'},
              cacheWidth: 340,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              alignment: Alignment.topCenter,
              frameBuilder: (_, image, frame, _) =>
                  frame == null ? placeholder : image,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

class AnimeScreen extends StatefulWidget {
  final AnimeLibrary library;
  final Widget header;
  final AnimeLink? initial;
  const AnimeScreen(this.library, this.header, {this.initial, super.key});

  @override
  State<AnimeScreen> createState() => _AnimeScreenState();
}

class _AnimeScreenState extends State<AnimeScreen> {
  final search = TextEditingController();
  AnimeLibrary get library => widget.library;
  AnimeSource get source => library.source;
  bool get dream => source == AnimeSource.dreamCast;
  List<AnimeSummary>? results;
  String? failure, term;
  int operation = 0;
  bool busy = false, refreshing = false;
  DreamPage? page;
  Map<int, List<AnimeSummary>>? schedule;
  int weekday = DateTime.now().weekday;

  @override
  void initState() {
    super.initState();
    load();
    if (widget.initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) browse(widget.initial!.page.toString());
      });
    }
  }

  Future<void> load() async {
    try {
      await library.reload();
    } catch (_) {
      if (mounted) setState(() => failure = 'Не удалось открыть список аниме');
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void clear() {
    operation++;
    search.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      results = null;
      busy = false;
      failure = null;
      term = null;
      page = null;
      schedule = null;
    });
  }

  void choose(AnimeSource selected) {
    if (source == selected) return;
    final text = search.text.trim();
    final preserve = !text.contains('://');
    clear();
    setState(() {
      library.source = selected;
      if (preserve) search.text = text;
    });
    browse();
  }

  Future<void> browse([String? direct]) async {
    final query = direct ?? search.text.trim();
    final request = ++operation;
    final isLink = query.contains('://');
    final link = isLink ? AnimeLink.match(Uri.tryParse(query)) : null;
    FocusScope.of(context).unfocus();
    if (isLink && link == null) {
      setState(() {
        busy = false;
        failure = 'Вставьте ссылку на релиз Dream Cast или AniLibria';
      });
      return;
    }
    if (query.length > 150 && link == null) {
      setState(() {
        busy = false;
        failure = 'Сократите запрос до 150 символов';
      });
      return;
    }
    setState(() {
      busy = true;
      failure = null;
      if (link == null || link.catalog) {
        if (link != null) search.clear();
        term = link == null ? query : '';
        results = null;
        page = null;
        schedule = null;
      }
      if (link != null && (results == null || link.catalog)) {
        library.source = link.source;
      }
    });
    try {
      if (link?.schedule == true) {
        final days = await library.dream.schedule();
        if (!mounted || operation != request) return;
        setState(() {
          schedule = days;
          if (!days.containsKey(weekday)) weekday = days.keys.first;
          results = days[weekday]!;
        });
      } else if (link != null && !link.catalog) {
        final data = await library.resolve(link);
        if (!mounted || operation != request) return;
        if (library.items.containsKey(data.info.key)) {
          await library.save(data, refresh: true);
          if (!mounted || operation != request) return;
        }
        setState(() => busy = false);
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AnimeDetail(
              library,
              data,
              selected: link.episode ? link.value : null,
            ),
          ),
        );
      } else if (dream) {
        final first = await library.dream.search(term!);
        if (mounted && operation == request) {
          setState(() {
            page = first;
            results = first.items;
          });
        }
      } else {
        final list = await library.api.search(query);
        if (mounted && operation == request) setState(() => results = list);
      }
    } catch (_) {
      if (mounted && operation == request) {
        setState(
          () => failure =
              'Не удалось получить данные ${(link?.source ?? source).label}. Проверьте сеть и повторите.',
        );
      }
    } finally {
      if (mounted && operation == request) setState(() => busy = false);
    }
  }

  Future<void> more() async {
    if (busy || page?.hasMore != true) return;
    final request = ++operation;
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      final next = await library.dream.search(term!, page: page!.page + 1);
      if (!mounted || operation != request) return;
      final rows = {for (final item in results!) item.key: item};
      for (final item in next.items) {
        rows[item.key] = item;
      }
      setState(() {
        page = next;
        results = rows.values.toList();
      });
    } catch (_) {
      if (mounted && operation == request) {
        _message(context, 'Не удалось загрузить страницу. Попробуйте ещё раз.');
      }
    } finally {
      if (mounted && operation == request) setState(() => busy = false);
    }
  }

  void openSchedule() => browse('https://dreamerscast.com/home/schedule');

  Future<void> refreshSaved() async {
    if (refreshing || busy) return;
    if (results != null) {
      await browse(
        schedule == null ? term : 'https://dreamerscast.com/home/schedule',
      );
      return;
    }
    setState(() => refreshing = true);
    var errors = 0;
    for (final item in library.items.values.toList()) {
      if (!mounted) break;
      try {
        final latest = await library.refresh(item.release.info);
        await library.save(latest, refresh: true);
      } catch (_) {
        errors++;
      }
    }
    if (!mounted) return;
    setState(() => refreshing = false);
    if (errors > 0) _message(context, 'Не удалось обновить релизов: $errors');
  }

  void open(AnimeSummary info) {
    final item = library.items[info.key];
    if (item != null && results == null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AnimeDetail(library, item.release, cached: true),
        ),
      );
    } else {
      browse(info.page.toString());
    }
  }

  String get heading {
    if (schedule != null) return dreamDays[weekday - 1];
    if (term == '') return dream ? 'Каталог Dream Cast' : 'Новинки AniLibria';
    return 'Результаты  ·  ${page?.total ?? results!.length}';
  }

  Widget days() => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Material(
      borderRadius: radius,
      color: panel,
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          for (final (i, day) in const [
            'Пн',
            'Вт',
            'Ср',
            'Чт',
            'Пт',
            'Сб',
            'Вс',
          ].indexed)
            Expanded(
              child: Semantics(
                selected: weekday == i + 1,
                button: true,
                child: Tooltip(
                  message: dreamDays[i],
                  child: InkWell(
                    onTap: !schedule!.containsKey(i + 1)
                        ? null
                        : () => setState(() {
                            weekday = i + 1;
                            results = schedule![weekday]!;
                          }),
                    child: AnimatedContainer(
                      duration: motion(context),
                      alignment: Alignment.center,
                      height: 42,
                      margin: const EdgeInsets.all(3),
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: weekday == i + 1 ? accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          day,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: weekday == i + 1
                                ? ink
                                : !schedule!.containsKey(i + 1)
                                ? muted.withValues(alpha: .5)
                                : muted,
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
  Widget poster(AnimeSummary info, int index) {
    final item = library.items[info.key];
    final data = item?.release;
    final seen = data == null ? 0 : library.watched(data);
    final fresh = library.subscriptions[info.key]?.fresh.length ?? 0;
    return Reveal(
      order: index < 5 ? index : 0,
      key: ValueKey(info.key),
      child: InkWell(
        borderRadius: radius,
        onTap: busy ? null : () => open(info),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: .71,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _Poster(info, bytes: item?.cover, network: results != null),
                  if (fresh > 0)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Badge(
                        backgroundColor: accent,
                        textColor: ink,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        label: Text('+$fresh'),
                      ),
                    ),
                  if (data != null || info.published != null)
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xeb17181f),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              child: Text(
                                data != null
                                    ? '$seen / ${data.episodes.length}'
                                    : '${info.published}${info.planned == null ? " сер." : " из ${info.planned}"}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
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
            const SizedBox(height: 10),
            Tooltip(
              message: info.title,
              excludeFromSemantics: true,
              child: Text(
                info.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  height: 1.23,
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              results == null
                  ? '${info.source.label}${data != null && library.caughtUp(data)
                        ? " · Ждём"
                        : info.year.isNotEmpty
                        ? " · ${info.year}"
                        : ""}'
                  : info.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget continueWatching(SavedAnime item) {
    final data = item.release;
    final episode = library.resume(data);
    if (episode == null) return const SizedBox.shrink();
    final progress = library.position(data.info.key, episode.id);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Material(
        color: const Color(0xff242033),
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AnimeDetail(
                library,
                data,
                cached: true,
                selected: episode.id,
                playOnOpen: true,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                SizedBox(
                  width: 68,
                  height: 95,
                  child: _Poster(data.info, bytes: item.cover, network: false),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Продолжить просмотр',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: accent,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        data.info.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${episode.label}${progress == null ? "" : " · ${videoTime(progress.position ~/ 1000)}"}',
                        style: const TextStyle(fontSize: 12, color: muted),
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: 8),
                        AnimatedMeter(progress.fraction),
                      ],
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(
                    Icons.play_circle_fill_rounded,
                    color: accent,
                    size: 42,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final items = library.items.values.toList()
        ..sort((a, b) {
          final compare = library
              .lastTime(b.release)
              .compareTo(library.lastTime(a.release));
          return compare != 0 ? compare : b.added.compareTo(a.added);
        });
      final recent = items
          .where(
            (s) =>
                library.last(s.release) != null &&
                library.resume(s.release) != null,
          )
          .firstOrNull;
      final cards = results ?? [for (final item in items) item.release.info];
      final browsing = results != null || term != null;
      final calendar = schedule != null && search.text.trim().isEmpty;
      final alternate = FilledButton.styleFrom(
        backgroundColor: softPanel,
        foregroundColor: Colors.white,
      );
      return PopScope(
        canPop: !browsing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && browsing) clear();
        },
        child: RefreshIndicator(
          onRefresh: refreshSaved,
          child: CustomScrollView(
            key: PageStorageKey(
              results == null
                  ? 'anime-shelf'
                  : 'anime-search-${source.name}-${schedule == null ? term : weekday}',
            ),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: widget.header),
                        if (browsing)
                          TextButton(
                            onPressed: clear,
                            child: const Text('Мои аниме'),
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final provider in AnimeSource.values)
                          ChoiceChip(
                            label: Text(provider.label),
                            selected: provider == source,
                            onSelected: (_) => choose(provider),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: search,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => browse(),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Название или ссылка',
                        hintStyle: const TextStyle(fontSize: 14, color: muted),
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Очистить поиск',
                                onPressed: clear,
                                icon: const Icon(Icons.close_rounded),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: busy ? null : () => browse(),
                          style: calendar ? alternate : null,
                          icon: Icon(
                            search.text.trim().isEmpty
                                ? Icons.explore_outlined
                                : Icons.search_rounded,
                            size: 19,
                          ),
                          label: Text(
                            search.text.trim().isEmpty
                                ? dream
                                      ? 'Каталог'
                                      : 'Новые серии'
                                : 'Найти',
                          ),
                        ),
                        if (dream)
                          FilledButton.icon(
                            onPressed: busy ? null : openSchedule,
                            style: calendar ? null : alternate,
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 16,
                            ),
                            label: const Text('Расписание'),
                          ),
                        if (!browsing && items.isEmpty && !dream)
                          TextButton(
                            onPressed: busy ? null : () => browse(_example),
                            child: const Text('Пример'),
                          ),
                      ],
                    ),
                    if (busy ||
                        refreshing ||
                        (!library.loaded && failure == null))
                      const Padding(
                        padding: EdgeInsets.only(top: 14),
                        child: LinearProgressIndicator(),
                      ),
                    if (failure != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(failure!),
                      ),
                    if (schedule != null) days(),
                    if (results == null && recent != null)
                      continueWatching(recent),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            results == null
                                ? 'Мои аниме  ·  ${items.length}'
                                : heading,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (results == null && items.isNotEmpty)
                          IconButton(
                            onPressed: busy || refreshing ? null : refreshSaved,
                            tooltip: 'Обновить серии',
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (cards.isEmpty && !busy && library.loaded)
                      Material(
                        color: panel,
                        borderRadius: radius,
                        child: Padding(
                          padding: const EdgeInsets.all(22),
                          child: Column(
                            children: [
                              const Icon(
                                Icons.live_tv_rounded,
                                size: 42,
                                color: accent,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                results == null
                                    ? 'Выберите первое аниме'
                                    : schedule != null
                                    ? 'В расписании на этот день пусто'
                                    : 'Ничего не найдено',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 18,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                results == null
                                    ? 'Введите название или вставьте ссылку на серию. После первого просмотра аниме появится здесь.'
                                    : schedule != null
                                    ? 'Выберите другой день недели.'
                                    : 'Попробуйте другое название или ссылку на релиз.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: muted,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SliverLayoutBuilder(
                builder: (context, box) {
                  final columns = (box.crossAxisExtent / 155).floor().clamp(
                    2,
                    5,
                  );
                  final width =
                      (box.crossAxisExtent - (columns - 1) * 14) / columns;
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 14,
                      mainAxisExtent:
                          width / .71 +
                          MediaQuery.textScalerOf(context).scale(15) * 4 +
                          16,
                    ),
                    itemCount: cards.length,
                    itemBuilder: (_, i) => poster(cards[i], i),
                  );
                },
              ),
              if (page?.hasMore == true)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : more,
                      icon: busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.expand_more),
                      label: Text(
                        'Показать ещё · ${cards.length} из ${page!.total}',
                      ),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      );
    },
  );
}

class AnimeDetail extends StatefulWidget {
  final AnimeLibrary library;
  final AnimeRelease release;
  final String? selected;
  final bool cached, playOnOpen;
  const AnimeDetail(
    this.library,
    this.release, {
    this.selected,
    this.cached = false,
    this.playOnOpen = false,
    super.key,
  });
  @override
  State<AnimeDetail> createState() => _AnimeDetailState();
}

class _AnimeDetailState extends State<AnimeDetail> {
  late AnimeRelease data = widget.release;
  late String? requested = widget.selected;
  late DateTime? checked = widget.cached ? null : DateTime.now();
  AnimeLibrary get library => widget.library;
  String get id => data.info.key;
  String get site => data.info.source.label;
  bool get saved => library.items.containsKey(id);
  bool get following => library.subscriptions.containsKey(id);
  bool busy = false, inPlayer = false, expanded = false, reverse = false;
  bool get stale =>
      checked == null ||
      DateTime.now().difference(checked!) > const Duration(minutes: 10);
  @override
  void initState() {
    super.initState();
    library.addListener(updated);
    if (widget.playOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final e = target;
        if (e != null) play(e);
      });
    }
  }

  void updated() {
    final latest = library.subscriptions[id]?.release;
    if (!mounted ||
        busy ||
        latest == null ||
        latest.episodes.length <= data.episodes.length) {
      return;
    }
    setState(() {
      data = latest;
      checked = null;
    });
  }

  @override
  void dispose() {
    library.removeListener(updated);
    super.dispose();
  }

  AnimeEpisode? get target =>
      data.episodes.where((e) => e.id == requested).firstOrNull ??
      library.resume(data) ??
      data.episodes.firstOrNull;

  Future<void> guard(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (_) {
      if (mounted) {
        _message(
          context,
          'Не удалось выполнить действие. Проверьте подключение и повторите.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    final release = await library.refresh(data.info);
    if (!mounted) return;
    setState(() {
      data = release;
      checked = DateTime.now();
    });
    if (saved) await library.save(release, refresh: true);
  }

  Future<void> play(AnimeEpisode selected) => guard(() async {
    if (stale) await refresh();
    if (!mounted) return;
    final episode = data.episodes.where((e) => e.id == selected.id).firstOrNull;
    if (episode == null) {
      _message(context, 'Список изменился. Выберите серию ещё раз.');
      return;
    }
    if (data.blocked || episode.streams.isEmpty) {
      _message(context, 'Серия недоступна во встроенном плеере');
      return;
    }
    if (!saved) await library.save(data);
    if (!mounted) return;
    requested = null;
    setState(() => inPlayer = true);
    try {
      await library.play(data, episode);
    } finally {
      // Refresh expiring stream addresses on the next playback request.
      checked = null;
      if (mounted) setState(() => inPlayer = false);
    }
  });

  Future<void> bookmark() => guard(() async {
    if (!saved) {
      await library.save(data);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Убрать из «Моих аниме»?'),
        content: Text(
          'Список серий и обложка будут удалены. ${following ? "Подписка на новые серии отключится. " : ""}История просмотра сохранится.',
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
    if (ok == true) await library.remove(id);
  });

  Future<void> follow() => guard(() async {
    if (following) {
      await library.unfollow(id);
      if (mounted) _message(context, 'Проверка новых серий отключена');
      return;
    }
    if (stale) await refresh();
    if (!mounted) return;
    await library.follow(data);
    if (mounted) _message(context, 'Новые серии появятся в «Обновлениях»');
  });

  Future<void> external(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) _message(context, 'Не удалось открыть браузер');
  }

  Widget action() {
    if (inPlayer) {
      return FilledButton.icon(
        onPressed: null,
        icon: const Icon(Icons.picture_in_picture_alt_rounded),
        label: const Text('Видео открыто в плеере'),
      );
    }
    if (requested == null &&
        !data.blocked &&
        data.awaitingEpisodes &&
        (data.episodes.isEmpty || library.caughtUp(data))) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            data.episodes.isEmpty ? 'Ждём первую серию' : 'Ждём продолжения',
            textAlign: TextAlign.center,
            style: const TextStyle(color: accent, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: busy ? null : () => guard(refresh),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Проверить новые серии'),
          ),
        ],
      );
    }
    final episode = target;
    if (episode == null ||
        data.blocked ||
        (!stale && episode.streams.isEmpty)) {
      return OutlinedButton.icon(
        onPressed: () => external(episode?.page ?? data.info.page),
        icon: const Icon(Icons.open_in_new),
        label: const Text('Открыть на сайте'),
      );
    }
    final at = library.position(id, episode.id);
    final label = at == null
        ? 'Смотреть'
        : at.finished
        ? 'Заново'
        : 'Продолжить';
    return FilledButton.icon(
      onPressed: busy ? null : () => play(episode),
      icon: const Icon(Icons.play_arrow_rounded),
      label: Text(
        '$label · Серия ${episode.number}',
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget header(BuildContext context, double width) {
    final info = data.info;
    final wide = width >= 580;
    final posterWidth = wide ? 174.0 : (width * .34).clamp(84.0, 126.0);
    final titleStyle = Theme.of(context).textTheme.titleLarge!.copyWith(
      fontSize: wide ? 28 : 20,
      height: 1.16,
      fontWeight: FontWeight.w800,
      letterSpacing: -.45,
    );
    // Measure with the current accessibility settings. A long release name gets
    // the whole width instead of a narrow, truncated column beside the poster.
    final measure = TextPainter(
      text: TextSpan(text: info.title, style: titleStyle),
      maxLines: 4,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: (width - posterWidth - 16).clamp(1.0, double.infinity));
    final above = measure.didExceedMaxLines;
    measure.dispose();
    final title = Text(info.title, style: titleStyle);
    final details = [
      if (data.studio.isNotEmpty) data.studio,
      ...data.genres,
    ].join(' · ');
    final credits = Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        details,
        style: const TextStyle(color: muted, fontSize: 13, height: 1.45),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (above) ...[title, const SizedBox(height: 14)],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: posterWidth,
              height: posterWidth / .71,
              child: _Poster(
                info,
                bytes: library.items[id]?.cover,
                network: checked != null,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!above) title,
                  if (info.english.isNotEmpty && info.english != info.title)
                    Padding(
                      padding: EdgeInsets.only(top: above ? 0 : 6),
                      child: Text(
                        info.english,
                        style: const TextStyle(
                          color: muted,
                          fontSize: 13,
                          height: 1.36,
                        ),
                      ),
                    ),
                  if (info.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      info.subtitle,
                      style: const TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    'Вышло серий · ${data.episodes.length}${data.total == null ? "" : " из ${data.total}"}',
                    style: const TextStyle(color: muted, fontSize: 13),
                  ),
                  if ((wide || above) && details.isNotEmpty) credits,
                  if (wide) ...[const SizedBox(height: 18), action()],
                ],
              ),
            ),
          ],
        ),
        if (!wide && !above && details.isNotEmpty) credits,
      ],
    );
  }

  Widget episodeRow(AnimeEpisode episode, String? targetId) {
    final viewed = library.position(id, episode.id);
    final finished = viewed?.finished == true;
    final online = !data.blocked && (stale || episode.streams.isNotEmpty);
    final selected = targetId == episode.id;
    final fresh = library.subscriptions[id]?.fresh.contains(episode.id) == true;
    final time = viewed != null && !finished
        ? '${videoTime(viewed.position ~/ 1000)} / ${videoTime(viewed.length ~/ 1000)}'
        : episode.duration > 0
        ? videoTime(episode.duration)
        : '';
    return Material(
      color: selected ? const Color(0xff262139) : panel,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy
            ? null
            : () => online ? play(episode) : external(episode.page),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 13, 4, 13),
          child: Row(
            children: [
              Icon(
                !online
                    ? Icons.open_in_new
                    : finished
                    ? Icons.check_circle_rounded
                    : Icons.play_circle_outline_rounded,
                color: finished ? const Color(0xff70daba) : accent,
                size: 27,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fresh ? '${episode.label}  ·  Новая' : episode.label,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    if (episode.name.isNotEmpty)
                      Text(
                        episode.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          color: muted,
                        ),
                      ),
                    if (time.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          time,
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                      ),
                    if (viewed != null && !finished) ...[
                      const SizedBox(height: 8),
                      AnimatedMeter(viewed.fraction),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                enabled: !busy,
                tooltip: 'Действия · ${episode.label}',
                onSelected: (s) {
                  if (s == 'site') {
                    external(episode.page);
                    return;
                  }
                  guard(() async {
                    if (!saved) await library.save(data);
                    await library.mark(data, episode, !finished);
                  });
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'seen',
                    child: Text(
                      finished ? 'Снять отметку' : 'Отметить просмотренной',
                    ),
                  ),
                  PopupMenuItem(value: 'site', child: Text('На сайте $site')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(site),
        ),
        actions: [
          IconButton(
            onPressed: () => external(data.info.page),
            tooltip: 'На сайте $site',
            icon: const Icon(Icons.language_rounded),
          ),
          IconButton(
            onPressed: busy ? null : () => guard(refresh),
            tooltip: 'Обновить серии',
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            onPressed: busy ? null : bookmark,
            tooltip: saved ? 'Убрать из моих аниме' : 'В мои аниме',
            icon: AnimatedSwitcher(
              duration: motion(context),
              child: Icon(
                saved ? Icons.bookmark : Icons.bookmark_border_rounded,
                color: saved ? accent : muted,
                key: ValueKey(saved),
              ),
            ),
          ),
        ],
        bottom: busy && !inPlayer
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 850),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Reveal(
                          child: LayoutBuilder(
                            builder: (context, box) => Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                header(context, box.maxWidth),
                                if (box.maxWidth < 580) ...[
                                  const SizedBox(height: 16),
                                  action(),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (data.blocked ||
                            checked != null &&
                                data.episodes.isNotEmpty &&
                                data.episodes.every((e) => e.streams.isEmpty))
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              data.blocked
                                  ? '$site ограничивает доступ к просмотру этого релиза.'
                                  : 'Ссылки на видео недоступны. Откройте релиз на сайте $site.',
                              style: const TextStyle(color: muted),
                            ),
                          ),
                        if (data.description.isNotEmpty ||
                            data.dubbers.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          MotionSize(
                            duration: motion(context),
                            alignment: Alignment.topLeft,
                            child: Text(
                              [
                                if (data.description.isNotEmpty)
                                  data.description,
                                if (data.dubbers.isNotEmpty)
                                  'Озвучили ${data.dubbers}',
                              ].join('\n\n'),
                              maxLines: expanded ? null : 3,
                              overflow: expanded
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: muted,
                                height: 1.45,
                              ),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () =>
                                  setState(() => expanded = !expanded),
                              label: Text(expanded ? 'Свернуть' : 'Описание'),
                              icon: AnimatedRotation(
                                turns: expanded ? .5 : 0,
                                duration: motion(context),
                                child: const Icon(Icons.expand_more),
                              ),
                            ),
                          ),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Серии  ·  ${data.episodes.length}',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (library.watch != null &&
                                (data.awaitingEpisodes || following))
                              IconButton(
                                tooltip: following
                                    ? 'Не следить за сериями'
                                    : 'Следить за сериями',
                                onPressed: busy ? null : follow,
                                icon: AnimatedSwitcher(
                                  duration: motion(context),
                                  child: Icon(
                                    following
                                        ? Icons.notifications_active_rounded
                                        : Icons.notifications_none_rounded,
                                    key: ValueKey(following),
                                    color: following ? accent : muted,
                                  ),
                                ),
                              ),
                            IconButton(
                              onPressed: () =>
                                  setState(() => reverse = !reverse),
                              tooltip: reverse
                                  ? 'Сначала первые'
                                  : 'Сначала новые',
                              icon: const Icon(Icons.swap_vert_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (data.episodes.isEmpty)
                          const Text(
                            'Опубликованных серий пока нет',
                            style: TextStyle(color: muted),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
                  sliver: SliverList.builder(
                    itemCount: data.episodes.length,
                    itemBuilder: rows(target?.id),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  IndexedWidgetBuilder rows(String? targetId) => (_, i) {
    final e = data.episodes[reverse ? data.episodes.length - 1 - i : i];
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: episodeRow(e, targetId),
    );
  };
}
