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

class Updates extends StatelessWidget {
  final Shelf shelf;
  final History history;
  final VoidCallback? check;
  const Updates(this.shelf, this.history, this.check, {super.key});
  @override
  Widget build(BuildContext context) {
    final count =
        shelf.watched.fold<int>(0, (n, w) => n + w.fresh.length) +
        shelf.anime.fresh;
    final total = shelf.watched.length + shelf.anime.subscriptions.length;
    Future<void> edit(Future<void> Function() action) async {
      try {
        await action();
        await shelf.reloadWatched();
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось изменить подписку')),
          );
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shelf.android) ...[
          AppUpdateCard(appUpdates),
          const SizedBox(height: 18),
        ],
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
          Text(
            'Подписок · $total     Новых выпусков · $count',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: check,
            icon: const Icon(Icons.refresh),
            label: const Text('Проверить сейчас'),
          ),
          if (check == null) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          AnimeUpdates(shelf.anime),
          WatchedUpdates(
            rows: shelf.watched,
            onOpen: (watch, row) {
              final item = shelf.items
                  .where((i) => i.id == watch.book)
                  .firstOrNull;
              if (item != null) {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ChapterList(
                      item,
                      shelf,
                      history,
                      initialBranch: watch.branch,
                      resume: row?.positionKey(item.id),
                    ),
                  ),
                );
              }
            },
            onMark: (watch, id) =>
                edit(() => shelf.watch!.mark(watch.book, id)),
            onUnfollow: (watch) =>
                edit(() => shelf.watch!.unfollow(watch.book)),
          ),
        ],
        if (shelf.android) ...[
          const SizedBox(height: 22),
          const Text(
            'Настройки проверки',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const AndroidControls(),
        ],
      ],
    );
  }
}
