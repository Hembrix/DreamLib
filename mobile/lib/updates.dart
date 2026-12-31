import 'package:material_ui/material_ui.dart';

import 'shelf.dart';
import 'android_updates.dart';
import 'app_update_card.dart';
import 'app_updates.dart';
import 'anime_updates.dart';
import 'library.dart';
import 'chapter_list.dart';
import 'watched_updates.dart';
import 'style.dart';

import 'browse_controls.dart';
import 'title_page.dart';

Future<void> showUpdateSettings(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: background,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Настройки обновлений',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 21,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppUpdateCard(appUpdates),
              const SizedBox(height: 14),
              const AndroidControls(),
            ],
          ),
        ),
      ),
    );

class Updates extends StatefulWidget {
  final Shelf shelf;
  final History history;
  const Updates(this.shelf, this.history, {super.key});

  @override
  State<Updates> createState() => _UpdatesState();
}

class _UpdatesState extends State<Updates> {
  Shelf get shelf => widget.shelf;
  bool? onlyFresh;

  Future<void> edit(Future<void> Function() action) async {
    try {
      await action();
      await shelf.reloadWatched();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось изменить подписку')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final count =
        shelf.watched.fold<int>(0, (n, w) => n + w.fresh.length) +
        shelf.anime.fresh;
    final total = shelf.watched.length + shelf.anime.subscriptions.length;
    final fresh = onlyFresh ?? count > 0;
    final rows = [
      for (final row in shelf.watched)
        if (!fresh || row.fresh.isNotEmpty) row,
    ];
    final hasAnime = fresh
        ? shelf.anime.fresh > 0
        : shelf.anime.subscriptions.isNotEmpty;
    final anime = AnimeUpdates(shelf.anime, onlyFresh: fresh);
    final books = {for (final item in shelf.items) item.id: item};
    final manga = WatchedUpdates(
      rows: rows,
      onlyFresh: fresh,
      cover: (id) => books[id] == null ? null : BookCover(books[id]!),
      onOpen: (watch, row) {
        final item = books[watch.book];
        if (item != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ChapterList(
                item,
                shelf,
                widget.history,
                initialBranch: watch.branch,
                resume: row?.positionKey(item.id),
              ),
            ),
          );
        }
      },
      onMark: (watch, id) => edit(() => shelf.watch!.mark(watch.book, id)),
      onUnfollow: (watch) => edit(() => shelf.watch!.unfollow(watch.book)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shelf.android) AppUpdateCard(appUpdates, onlyAvailable: true),
        if (total == 0)
          const Material(
            color: panel,
            borderRadius: radius,
            child: Padding(
              padding: EdgeInsets.all(22),
              child: Column(
                children: [
                  Icon(
                    Icons.notifications_none_rounded,
                    size: 40,
                    color: accent,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Подписок пока нет',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Нажмите на колокольчик у списка глав или серий, чтобы узнать о новых выпусках.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted, height: 1.55),
                  ),
                ],
              ),
            ),
          )
        else ...[
          SectionSwitch<bool>(
            options: const [true, false],
            selected: fresh,
            label: (value) => value ? 'Новое · $count' : 'Подписки · $total',
            onSelect: (value) => setState(() => onlyFresh = value),
          ),
          const SizedBox(height: 16),
          if (fresh && count == 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 30),
              child: Text(
                'Новых глав и серий пока нет',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            )
          else if (hasAnime && rows.isNotEmpty)
            AdaptiveColumns(manga, anime)
          else if (hasAnime)
            anime
          else
            manga,
        ],
      ],
    );
  }
}
