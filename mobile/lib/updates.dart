import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'feeds.dart';
import 'shelf.dart';
import 'android_updates.dart';
import 'app_update_card.dart';
import 'app_updates.dart';
import 'anime_updates.dart';
import 'library.dart';
import 'chapter_list.dart';
import 'watched_updates.dart';
import 'style.dart';

String lastCheck(Feed feed) {
  final t = feed.checked.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(t.day)}.${pad(t.month)} в ${pad(t.hour)}:${pad(t.minute)}';
}

Future<void> openEpisode(
  BuildContext context,
  Shelf shelf,
  Item book,
  Episode episode,
) async {
  try {
    if (!await launchUrl(episode.url, mode: LaunchMode.externalApplication)) {
      throw StateError('browser');
    }
    if (episode.fresh) await shelf.mark(book, episode.id);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось открыть выпуск или сохранить отметку'),
        ),
      );
    }
  }
}

class SeriesPage extends StatelessWidget {
  final Shelf shelf;
  final String id;
  const SeriesPage(this.shelf, this.id, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: shelf,
    builder: (context, _) {
      final item = shelf.items.where((i) => i.id == id).firstOrNull;
      if (item == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Подписка удалена')),
        );
      }
      final feed = item.feed!;
      return Scaffold(
        appBar: AppBar(title: Text(item.title)),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: feed.episodes.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'WEBTOON  ·  RSS',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Проверено ${lastCheck(feed)}. В ленте доступны последние выпуски. Чтение откроется на сайте.',
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Выпуски · ${feed.episodes.length}',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Все выпуски на сайте',
                              onPressed: () => launchUrl(
                                item.link!,
                                mode: LaunchMode.externalApplication,
                              ),
                              icon: const Icon(Icons.language),
                            ),
                          ],
                        ),
                        const Divider(),
                      ],
                    );
                  }
                  final episode = feed.episodes[index - 1];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Text(
                      '#${episode.id}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    title: Text(episode.title),
                    subtitle: episode.fresh ? const Text('Новый выпуск') : null,
                    trailing: const Icon(Icons.open_in_new, size: 18),
                    onTap: () => openEpisode(context, shelf, item, episode),
                  );
                },
              ),
            ),
          ),
        ),
      );
    },
  );
}

class Updates extends StatelessWidget {
  final Shelf shelf;
  final History history;
  final VoidCallback? check;
  final Set<String> failed;
  const Updates(this.shelf, this.history, this.check, this.failed, {super.key});
  @override
  Widget build(BuildContext context) {
    final books = shelf.items.where((i) => i.feed != null).toList();
    final count =
        books.fold(0, (n, b) => n + b.feed!.fresh) +
        shelf.watched.fold<int>(0, (n, w) => n + w.fresh.length) +
        shelf.anime.fresh;
    final total =
        books.length + shelf.watched.length + shelf.anime.subscriptions.length;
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
        if (shelf.subscriptions != null) ...[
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
                    'Нажмите на колокольчик у списка глав или серий. Подписку WEBTOON можно добавить в каталоге.',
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
          const SizedBox(height: 18),
          for (final book in books) ...[
            Card(
              child: ListTile(
                title: Text(book.title),
                subtitle: Text(
                  failed.contains(book.id)
                      ? 'Сбой проверки. Сохранены данные от ${lastCheck(book.feed!)}'
                      : 'Проверено ${lastCheck(book.feed!)}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => SeriesPage(shelf, book.id)),
                ),
              ),
            ),
            for (final e in book.feed!.episodes.where((e) => e.fresh))
              ListTile(
                title: Text(e.title),
                leading: const Icon(Icons.fiber_new),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => openEpisode(context, shelf, book, e),
              ),
            if (book.feed!.fresh > 0)
              TextButton(
                onPressed: () => shelf.mark(book),
                child: const Text('Отметить все выпуски серии просмотренными'),
              ),
          ],
        ],
        if (shelf.subscriptions != null) ...[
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
