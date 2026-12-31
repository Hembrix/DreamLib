import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'shelf.dart';
import 'resume_panel.dart';
import 'title_page.dart';

class RecentReading extends StatelessWidget {
  final List<Item> items;
  final History history;
  final void Function(Item, ReadingPoint) onRead;
  const RecentReading(this.items, this.history, this.onRead, {super.key});

  @override
  Widget build(BuildContext context) {
    final available = {
      for (final item in items)
        if (item.status != 'Прочитано' &&
            (item.bytes != null || item.source != null))
          item.id: item,
    };
    final books = [
      for (final id in history.recentBooks)
        if (available[id] case final item?)
          if (history.resumeFor(id, pageCount: item.count) case final point?)
            (item, point),
    ];
    if (books.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ResumePanel<(Item, ReadingPoint)>(
        items: books,
        action: 'Продолжить чтение',
        historyTitle: 'Недавно читали',
        describe: (entry) {
          final (book, point) = entry;
          return (
            cover: BookCover(book),
            title: book.title,
            source: book.source?.site ?? 'CBZ',
            position: point.label,
            progress: point.total == null ? null : point.page / point.total!,
          );
        },
        onResume: (entry) => onRead(entry.$1, entry.$2),
      ),
    );
  }
}
