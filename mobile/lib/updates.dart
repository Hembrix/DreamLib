import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'feeds.dart';
import 'shelf.dart';
import 'android_updates.dart';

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
  final VoidCallback? check;
  final Set<String> failed;
  const Updates(this.shelf, this.check, this.failed, {super.key});
  @override
  Widget build(BuildContext context) {
    final books = shelf.items.where((i) => i.feed != null).toList();
    final count = books.fold(0, (n, b) => n + b.feed!.fresh);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shelf.subscriptions != null) const AndroidControls(),
        if (books.isEmpty)
          const Text(
            'Добавьте серию WEBTOON в каталоге. Здесь появятся выпуски, вышедшие после подписки.',
            style: TextStyle(height: 1.55),
          )
        else ...[
          Text('Подписок — ${books.length}   ·   Новых выпусков — $count'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: check,
            icon: const Icon(Icons.refresh),
            label: const Text('Проверить сейчас'),
          ),
          if (check == null) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          const Text(
            'Проверяем раз в 6 часов, пока приложение открыто, и при возвращении после перерыва.',
            style: TextStyle(color: Colors.white70),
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
      ],
    );
  }
}
