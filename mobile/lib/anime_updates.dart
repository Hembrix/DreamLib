import 'package:material_ui/material_ui.dart';

import 'anime_library.dart';
import 'anime_models.dart';
import 'anime_screen.dart';
import 'anime_watch.dart';
import 'style.dart';
import 'subscription_header.dart';

class AnimeUpdates extends StatefulWidget {
  final AnimeLibrary library;
  final bool onlyFresh;
  const AnimeUpdates(this.library, {this.onlyFresh = false, super.key});
  @override
  State<AnimeUpdates> createState() => _AnimeUpdatesState();
}

class _AnimeUpdatesState extends State<AnimeUpdates> {
  int limit = 5;
  final expanded = <String>{};
  AnimeLibrary get library => widget.library;

  void open(AnimeWatchState state, [AnimeEpisode? episode]) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AnimeDetail(
          library,
          state.release,
          cached: true,
          selected: episode?.id,
        ),
      ),
    );
  }

  Future<void> dismiss(AnimeWatchState state, [AnimeEpisode? episode]) async {
    try {
      await library.dismiss(
        state.key,
        episode == null ? state.fresh : [episode.id],
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось убрать отметку о новой серии'),
          ),
        );
      }
    }
  }

  String status(AnimeWatchState row) {
    final release = row.release;
    final subtitle = row.failed
        ? 'Не удалось обновить'
        : row.fresh.isNotEmpty
        ? 'Новых серий · ${row.fresh.length}'
        : library.caughtUp(release)
        ? 'Ждём продолжения'
        : 'Вышло · ${release.episodes.length}${release.total == null ? "" : " из ${release.total}"}';
    return subtitle;
  }

  Widget tile(AnimeWatchState row) {
    final fresh = row.release.episodes
        .where((e) => row.fresh.contains(e.id))
        .toList();
    final all = expanded.contains(row.key);
    return Padding(
      key: ValueKey(row.key),
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        borderRadius: radius,
        color: panel,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SubscriptionHeader(
              cover: AnimePoster(
                row.release.info,
                bytes: library.items[row.key]?.cover,
                network: false,
              ),
              title: row.release.info.title,
              subtitle: row.release.info.source.label,
              detail: widget.onlyFresh && !row.failed ? null : status(row),
              failed: row.failed,
              onOpen: () => open(row),
            ),
            if (fresh.isNotEmpty) ...[
              const Divider(height: 1, indent: 16, endIndent: 16),
              for (final episode in fresh.take(all ? fresh.length : 3))
                ListTile(
                  onTap: () => open(row, episode),
                  contentPadding: const EdgeInsets.only(left: 16, right: 4),
                  minLeadingWidth: 18,
                  horizontalTitleGap: 10,
                  leading: const Icon(
                    Icons.play_circle_outline_rounded,
                    size: 19,
                    color: accent,
                  ),
                  title: Text(
                    episode.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: episode.name.isEmpty
                      ? null
                      : Text(
                          episode.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: IconButton(
                    tooltip: 'Убрать из новых · ${episode.label}',
                    onPressed: () => dismiss(row, episode),
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ),
              if (fresh.length > 1)
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    if (fresh.length > 3)
                      TextButton(
                        onPressed: () => setState(() {
                          if (all) {
                            expanded.remove(row.key);
                          } else {
                            expanded.add(row.key);
                          }
                        }),
                        child: Text(
                          all ? 'Свернуть' : 'Все новые · ${fresh.length}',
                        ),
                      ),
                    TextButton(
                      onPressed: () => dismiss(row),
                      child: const Text('Убрать все из новых'),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (_, _) {
      int rank(AnimeWatchState state) => state.fresh.isNotEmpty
          ? 0
          : state.failed
          ? 1
          : 2;
      final rows =
          library.subscriptions.values
              .where((row) => !widget.onlyFresh || row.fresh.isNotEmpty)
              .toList()
            ..sort((a, b) {
              final compare = rank(a).compareTo(rank(b));
              return compare != 0 ? compare : b.checked.compareTo(a.checked);
            });
      if (rows.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.onlyFresh
                ? 'Новые серии · ${library.fresh}'
                : 'Аниме · ${rows.length}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          for (final row in rows.take(limit)) tile(row),
          if (limit < rows.length)
            TextButton(
              onPressed: () => setState(() => limit += 5),
              child: const Text('Показать ещё аниме'),
            ),
          const SizedBox(height: 8),
        ],
      );
    },
  );
}
