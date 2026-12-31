import 'package:material_ui/material_ui.dart';

import 'chapter_watch.dart';
import 'online.dart';
import 'style.dart';
import 'subscription_header.dart';

class WatchedUpdates extends StatefulWidget {
  final List<WatchState> rows;
  final void Function(WatchState, EpisodeRef?) onOpen;
  final void Function(WatchState, int?) onMark;
  final void Function(WatchState) onUnfollow;
  final Widget? Function(String)? cover;
  final bool onlyFresh;

  const WatchedUpdates({
    super.key,
    required this.rows,
    required this.onOpen,
    required this.onMark,
    required this.onUnfollow,
    this.cover,
    this.onlyFresh = false,
  });

  @override
  State<WatchedUpdates> createState() => _WatchedUpdatesState();
}

class _WatchedUpdatesState extends State<WatchedUpdates> {
  int visibleBooks = 5;
  final visibleChapters = <(String, String), int>{};

  String checkedAt(DateTime time) {
    final t = time.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(t.day)}.${pad(t.month)} в ${pad(t.hour)}:${pad(t.minute)}';
  }

  Future<void> confirmUnfollow(WatchState watch) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Отписаться от обновлений?'),
        content: SingleChildScrollView(
          child: Text(
            '«${watch.title}» останется в библиотеке. Новые главы этого перевода больше не будут появляться в обновлениях.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Отписаться'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) widget.onUnfollow(watch);
  }

  Widget episode(WatchState watch, EpisodeRef entry) {
    final detail = [
      if (entry.name.isNotEmpty) entry.name,
      if (entry.locked) 'На сайте',
    ].join(' · ');
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      minLeadingWidth: 18,
      horizontalTitleGap: 10,
      leading: Icon(
        entry.locked ? Icons.lock_outline : Icons.menu_book_outlined,
        color: accent,
        size: 18,
      ),
      title: Text(
        entry.label,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: detail.isEmpty
          ? null
          : Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: 'Отметить прочитанной',
        icon: const Icon(Icons.done, color: muted),
        onPressed: () => widget.onMark(watch, entry.id),
      ),
      onTap: () => widget.onOpen(watch, entry),
    );
  }

  Widget subscription(WatchState watch) {
    final key = (watch.book, watch.branch);
    final limit = visibleChapters[key] ?? 3;
    final fresh = watch.fresh;
    final source = [
      watch.source.site,
      if (watch.team.trim().isNotEmpty) watch.team,
    ].join(' · ');
    final date = checkedAt(watch.checked);
    return Material(
      key: ValueKey(key),
      color: panel,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SubscriptionHeader(
            cover: widget.cover?.call(watch.book),
            title: watch.title,
            subtitle: source,
            failed: watch.failed,
            detail: watch.failed
                ? 'Не удалось обновить. Данные от $date'
                : widget.onlyFresh
                ? null
                : 'Проверено $date',
            trailing: widget.onlyFresh
                ? null
                : IconButton(
                    tooltip: 'Отписаться',
                    icon: const Icon(
                      Icons.notifications_off_outlined,
                      size: 20,
                      color: muted,
                    ),
                    onPressed: () => confirmUnfollow(watch),
                  ),
            onOpen: () => widget.onOpen(watch, null),
          ),
          if (!widget.onlyFresh && fresh.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 8),
              child: Text(
                'Новые главы · ${fresh.length}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (fresh.isNotEmpty) ...[
            const Divider(height: 1, indent: 16, endIndent: 16),
            for (final e in fresh.take(limit)) episode(watch, e),
            if (fresh.length > limit)
              TextButton(
                onPressed: () =>
                    setState(() => visibleChapters[key] = limit + 5),
                child: Text('Показать ещё · ${fresh.length - limit}'),
              ),
            if (fresh.length > 1)
              TextButton.icon(
                onPressed: () => widget.onMark(watch, null),
                icon: const Icon(Icons.done_all, size: 18),
                label: const Text(
                  'Отметить все прочитанными',
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final count = rows.fold(0, (n, w) => n + w.fresh.length);
    final ordered = rows
        .where((w) => w.fresh.isNotEmpty)
        .followedBy(rows.where((w) => w.fresh.isEmpty && w.failed))
        .followedBy(rows.where((w) => w.fresh.isEmpty && !w.failed));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.onlyFresh ? 'Новые главы · $count' : 'Манга · ${rows.length}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        for (final watch in ordered.take(visibleBooks)) ...[
          const SizedBox(height: 10),
          subscription(watch),
        ],
        if (rows.length > visibleBooks)
          TextButton(
            onPressed: () => setState(() => visibleBooks += 5),
            child: Text('Другие подписки · ${rows.length - visibleBooks}'),
          ),
      ],
    );
  }
}
