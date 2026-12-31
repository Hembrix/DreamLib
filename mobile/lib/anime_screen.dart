import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anime_grid.dart';
import 'anime_library.dart';
import 'anime_providers.dart';
import 'anilibria.dart';
import 'browse_controls.dart';
import 'discovery.dart';
import 'online.dart' show SourceHttpException;
import 'saved_catalog.dart';
import 'source_picker.dart';
import 'style.dart';
import 'title_header.dart';

export 'anime_grid.dart' show AnimePoster;

void _message(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Only the visible screen owns the text field and its active request.
/// Completed pages survive switching between the catalog and either shelf.
class AnimeSession {
  final _feeds = <AnimeSource, _AnimeFeed>{};
}

class _AnimeFeed {
  final String input, term;
  final List<AnimeSummary> results;
  final AnimeCatalogPage? page;
  final AnimeSchedule? schedule;
  final int weekday;
  const _AnimeFeed(
    this.input,
    this.term,
    this.results,
    this.page,
    this.schedule,
    this.weekday,
  );
}

class AnimeScreen extends StatefulWidget {
  final AnimeLibrary library;
  final Widget Function(String) tabs;
  final SourcePreferences preferences;
  final VoidCallback? paste, openSite;
  final AnimeLink? initial;
  final AnimeSession? session;
  const AnimeScreen(
    this.library,
    this.tabs, {
    required this.preferences,
    this.paste,
    this.openSite,
    this.initial,
    this.session,
    super.key,
  });

  @override
  State<AnimeScreen> createState() => _AnimeScreenState();
}

class _AnimeScreenState extends State<AnimeScreen> {
  final search = TextEditingController();
  AnimeLibrary get library => widget.library;
  late final session = widget.session ?? AnimeSession();
  late AnimeSource source = widget.initial?.source ?? library.source;
  AnimeProvider get provider => library.providers[source];
  List<AnimeSummary>? results;
  String? failure, retryQuery;
  String term = '';
  int operation = 0;
  bool busy = false;
  AnimeCatalogPage? page;
  AnimeSchedule? schedule;
  int weekday = DateTime.now().weekday;

  @override
  void initState() {
    super.initState();
    if (widget.initial == null && restore()) return;
    final start = widget.initial?.page.toString() ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && operation == 0) browse(start);
    });
  }

  bool restore({String? query}) {
    final feed = session._feeds[source];
    if (feed == null || query != null && feed.term != query) return false;
    search.text = query ?? feed.input;
    term = feed.term;
    results = feed.results;
    page = feed.page;
    schedule = feed.schedule;
    weekday = feed.weekday;
    return true;
  }

  void remember() {
    if (results == null) return;
    session._feeds[source] = _AnimeFeed(
      search.text.contains('://') ? term : search.text,
      term,
      results!,
      page,
      schedule,
      weekday,
    );
  }

  @override
  void dispose() {
    remember();
    search.dispose();
    super.dispose();
  }

  void clear() {
    search.clear();
    browse('');
  }

  void changeSource(AnimeSource selected) {
    remember();
    source = selected;
    library.source = selected;
    widget.preferences.settings?.setString('catalog.anime', selected.id);
    operation++;
    busy = false;
    failure = null;
    results = null;
    term = '';
    page = null;
    schedule = null;
  }

  void choose(AnimeSource selected) {
    if (source == selected) return;
    final text = search.text.trim();
    final preserve = !text.contains('://') && text.isNotEmpty;
    FocusScope.of(context).unfocus();
    setState(() {
      changeSource(selected);
      if (!restore(query: preserve ? text : null)) {
        search.text = preserve ? text : '';
      }
    });
    if (results == null) browse();
  }

  Future<void> browse([String? direct]) async {
    final query = direct ?? search.text.trim();
    final isLink = query.contains('://');
    final link = isLink ? AnimeLink.match(Uri.tryParse(query)) : null;
    FocusScope.of(context).unfocus();
    if (link == null && (isLink || query.length > 150)) {
      operation++;
      setState(() {
        busy = false;
        retryQuery = null;
        failure = isLink
            ? 'Вставьте ссылку на релиз с поддерживаемого сайта'
            : 'Сократите запрос до 150 символов';
      });
      return;
    }
    setState(() {
      if (link != null && link.catalog && link.source != source) {
        changeSource(link.source);
      }
      busy = true;
      failure = null;
      retryQuery = query;
      if (link == null || link.catalog) {
        if (link != null) search.clear();
        final next = link == null ? query : '';
        if (next != term || (link?.schedule == true) != (schedule != null)) {
          results = null;
          page = null;
          schedule = null;
        }
        term = next;
      }
    });
    final request = ++operation;
    try {
      if (link?.schedule == true) {
        final days = await library.providers.schedule(source);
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
        setState(() {
          if (search.text.trim() == query) search.text = term;
          busy = false;
        });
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
        if (mounted && operation == request && results == null) {
          await browse(term);
        }
      } else {
        final first = await library.providers.search(source, term, 1);
        if (!mounted || operation != request) return;
        setState(() {
          page = first;
          results = first.items;
        });
      }
    } catch (error) {
      if (mounted && operation == request) {
        final site = (link?.source ?? source).label;
        final code = error is SourceHttpException
            ? ' (HTTP ${error.status})'
            : '';
        final retained = results != null && (link == null || link.catalog);
        setState(
          () => failure = [
            '$site не вернул данные$code.',
            if (retained) 'Показан предыдущий список.',
          ].join(' '),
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
      final next = await library.providers.search(source, term, page!.page + 1);
      if (!mounted || operation != request) return;
      final rows = {for (final item in results!) item.key: item};
      for (final item in next.items) {
        rows[item.key] = item;
      }
      setState(() {
        page = rows.length > results!.length ? next : null;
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

  void openSchedule() => browse(provider.schedulePage!.toString());

  String get heading {
    if (schedule != null) return animeWeekdays[weekday - 1];
    if (term.isEmpty) return provider.heading;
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
                  message: animeWeekdays[i],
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

  Widget tools() {
    final byTitle = search.text.trim().isNotEmpty;
    final calendar = schedule != null;
    final showOverview = !byTitle && !calendar && term.isEmpty;
    final primary = showOverview
        ? Text(
            provider.heading,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          )
        : TextButton.icon(
            onPressed: busy ? null : () => browse(),
            icon: Icon(
              byTitle ? Icons.search_rounded : Icons.explore_outlined,
              size: 18,
            ),
            label: Text(byTitle ? 'Найти' : provider.action),
          );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 54),
      child: Row(
        children: [
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: primary),
          ),
          if (provider.schedule != null)
            TextButton.icon(
              onPressed: busy ? null : openSchedule,
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: const Text('Расписание'),
              style: TextButton.styleFrom(
                foregroundColor: calendar ? accent : muted,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final cards =
          results ??
          (failure != null && retryQuery != null
              ? savedAnime(library, source, term)
              : const <AnimeSummary>[]);
      final local = results == null && cards.isNotEmpty;
      return RefreshIndicator(
        onRefresh: () async {
          if (!busy) {
            await browse(
              schedule == null ? term : provider.schedulePage.toString(),
            );
          }
        },
        child: CustomScrollView(
          key: PageStorageKey(
            'anime-search-${source.id}-${schedule == null ? term : weekday}',
          ),
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CatalogHeading(
                    source,
                    paste: widget.paste,
                    openSite: widget.openSite,
                  ),
                  widget.tabs(search.text),
                  SourceSearch<AnimeSource>(
                    sources: AnimeSource.values,
                    selected: source,
                    preferences: widget.preferences,
                    onSelect: choose,
                    controller: search,
                    hint: 'Название или ссылка',
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => browse(),
                    onClear: clear,
                  ),
                  tools(),
                  if (busy) const LinearProgressIndicator(),
                  if (failure != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        children: [
                          Text(failure!, textAlign: TextAlign.center),
                          if (retryQuery != null)
                            TextButton.icon(
                              onPressed: () => browse(retryQuery),
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Повторить'),
                            ),
                        ],
                      ),
                    ),
                  if (schedule != null) days(),
                  if (local)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Из библиотеки · ${cards.length}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
                    ),
                  if (results != null && (schedule != null || term.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 12),
                      child: Text(
                        heading,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  if (results != null && cards.isEmpty && !busy)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        schedule != null
                            ? 'В расписании на этот день пусто'
                            : 'Ничего не найдено',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: muted),
                      ),
                    ),
                ],
              ),
            ),
            if (cards.isNotEmpty)
              AnimeGrid(
                library,
                cards,
                online: !local,
                open: busy
                    ? null
                    : (info) {
                        final saved = library.items[info.key];
                        if (failure != null && saved != null) {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => AnimeDetail(
                                library,
                                saved.release,
                                cached: true,
                              ),
                            ),
                          );
                          return;
                        }
                        browse(info.page.toString());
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
  bool busy = false, inPlayer = false, reverse = false, hideWatched = false;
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
        title: const Text('Убрать аниме из библиотеки?'),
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
    return TitleAction(
      onPressed: busy ? null : () => play(episode),
      icon: Icons.play_arrow_rounded,
      label: '$label · Серия ${episode.number}',
      position: at == null || at.finished
          ? null
          : [
              videoTime(at.position ~/ 1000),
              if (at.length > 0) videoTime(at.length ~/ 1000),
            ].join(' из '),
    );
  }

  Widget header() {
    final info = data.info;
    final credits = [
      if (data.studio.isNotEmpty) data.studio,
      ...data.genres,
    ].join(' · ');
    return TitleHeader(
      title: info.title,
      cover: AnimePoster(
        info,
        bytes: library.items[id]?.cover,
        network: checked != null,
      ),
      details: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (info.english.isNotEmpty && info.english != info.title) ...[
            Text(
              info.english,
              style: const TextStyle(color: muted, fontSize: 13, height: 1.36),
            ),
            const SizedBox(height: 10),
          ],
          if (info.subtitle.isNotEmpty) ...[
            Text(
              info.subtitle,
              style: const TextStyle(
                color: accent,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            'Вышло серий · ${data.episodes.length}${data.total == null ? "" : " из ${data.total}"}',
            style: const TextStyle(color: muted, fontSize: 13),
          ),
          if (credits.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              credits,
              style: const TextStyle(color: muted, fontSize: 13, height: 1.45),
            ),
          ],
        ],
      ),
      actions: action(),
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
    builder: (context, _) {
      final episodes = hideWatched
          ? data.episodes
                .where((e) => library.position(id, e.id)?.finished != true)
                .toList()
          : data.episodes;
      final canFilter =
          hideWatched ||
          data.episodes.any(
            (e) => library.position(id, e.id)?.finished == true,
          );
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 4,
          title: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(site),
          ),
          actions: [
            TitleLookup.action(context, data.info.source, data.info.title),
            if (MediaQuery.sizeOf(context).width <
                MediaQuery.textScalerOf(context).scale(362))
              PopupMenuButton<String>(
                tooltip: 'Действия с аниме',
                onSelected: (action) {
                  if (action == 'refresh') {
                    guard(refresh);
                  } else {
                    external(data.info.page);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'site', child: Text('На сайте $site')),
                  PopupMenuItem(
                    value: 'refresh',
                    enabled: !busy,
                    child: const Text('Обновить серии'),
                  ),
                ],
              )
            else ...[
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
            ],
            IconButton(
              onPressed: busy ? null : bookmark,
              tooltip: saved ? 'Убрать из библиотеки' : 'В библиотеку',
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
                          Reveal(child: header()),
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
                            TitleDescription(
                              [
                                if (data.description.isNotEmpty)
                                  data.description,
                                if (data.dubbers.isNotEmpty)
                                  'Озвучили ${data.dubbers}',
                              ].join('\n\n'),
                              lines: 3,
                            ),
                            const SizedBox(height: 10),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  hideWatched
                                      ? 'Осталось · ${episodes.length}'
                                      : 'Серии  ·  ${episodes.length}',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              if (canFilter)
                                IconButton(
                                  tooltip: hideWatched
                                      ? 'Показать все серии'
                                      : 'Скрыть просмотренные',
                                  onPressed: () => setState(
                                    () => hideWatched = !hideWatched,
                                  ),
                                  icon: Icon(
                                    hideWatched
                                        ? Icons.visibility_off_rounded
                                        : Icons.visibility_outlined,
                                    color: hideWatched ? accent : muted,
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
                            )
                          else if (episodes.isEmpty) ...[
                            const Text(
                              'Все вышедшие серии просмотрены',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: muted),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => hideWatched = false),
                              child: const Text('Показать все серии'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
                    sliver: episodeList(episodes, target?.id),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget episodeList(List<AnimeEpisode> episodes, String? targetId) {
    Widget tile(int index) {
      final episode = episodes[reverse ? episodes.length - 1 - index : index];
      return KeyedSubtree(
        key: ValueKey(episode.id),
        child: episodeRow(episode, targetId),
      );
    }

    return SliverLayoutBuilder(
      builder: (context, box) {
        final pair =
            data.episodes.length >= 4 &&
            box.crossAxisExtent >= MediaQuery.textScalerOf(context).scale(630);
        return SliverList.builder(
          itemCount: pair ? (episodes.length + 1) ~/ 2 : episodes.length,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: pair
                ? IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: tile(2 * i)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: 2 * i + 1 < episodes.length
                              ? tile(2 * i + 1)
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  )
                : tile(i),
          ),
        );
      },
    );
  }
}
