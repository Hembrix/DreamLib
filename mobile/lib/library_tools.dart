import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'media_sources.dart';
import 'style.dart';

/// Filters are temporary. Density and sorting are remembered independently
/// for the two shelves. Existing book settings keep their original keys.
class ShelfView extends ChangeNotifier {
  final MediaKind kind;
  final SharedPreferences? settings;
  ShelfView(this.kind, this.settings);

  String status = 'Все';
  String? origin;
  String get _prefix => kind == MediaKind.books ? 'library' : 'library.anime';
  String get allLabel => kind == MediaKind.books ? 'Все книги' : 'Все аниме';
  String get freshLabel =>
      kind == MediaKind.books ? 'Новые главы' : 'Новые серии';
  static const following = 'Подписки';
  List<String> get orders => [
    if (kind == MediaKind.anime) 'Недавно смотрели',
    'Недавно добавленные',
    if (kind == MediaKind.books) 'Недавно читали',
    'По названию',
    'По статусу',
  ];
  late bool grid = settings?.getBool('$_prefix.grid') ?? true;
  late String order = orders.firstWhere(
    (o) => o == settings?.getString('$_prefix.order'),
    orElse: () => orders.first,
  );

  void selectStatus(String value) {
    status = value;
    notifyListeners();
  }

  void selectOrigin(String id) {
    origin = id.isEmpty ? null : id;
    notifyListeners();
  }

  void reset() {
    status = 'Все';
    origin = null;
    notifyListeners();
  }

  void sort(String value) {
    order = value;
    settings?.setString('$_prefix.order', order);
    notifyListeners();
  }

  void toggleGrid() {
    grid = !grid;
    settings?.setBool('$_prefix.grid', grid);
    notifyListeners();
  }
}

/// A subscription can also be in any reading/viewing state. Count the title
/// only once per filter, regardless of how many new chapters it has.
class ShelfCounts {
  final ShelfView view;
  final Map<String, int> values;

  ShelfCounts(
    this.view,
    Iterable<String> statuses, {
    required bool subscriptions,
  }) : values = {
         'Все': 0,
         for (final status in statuses) status: 0,
         if (subscriptions ||
             view.status == ShelfView.following ||
             view.status == view.freshLabel) ...{
           ShelfView.following: 0,
           view.freshLabel: 0,
         },
       };

  /// Null means the title isn't followed. Zero means it is up to date.
  bool include(String status, {required int? fresh}) {
    bool matches = false;
    void count(String key) {
      values.update(key, (n) => n + 1, ifAbsent: () => 1);
      if (key == view.status) matches = true;
    }

    count('Все');
    count(status);
    if (fresh != null) {
      count(ShelfView.following);
      if (fresh > 0) count(view.freshLabel);
    }
    return matches;
  }
}

class LibraryTools extends StatelessWidget {
  final ShelfView view;
  final Map<String, int> counts;
  final Map<String, String> sources;
  const LibraryTools(this.view, this.counts, this.sources, {super.key});

  @override
  Widget build(BuildContext context) {
    final grid = view.grid;
    final selected = sources[view.origin];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: filters(counts)),
            if (sources.length > 1)
              PopupMenuButton<String>(
                tooltip: 'Фильтр по источнику',
                position: PopupMenuPosition.under,
                icon: Icon(
                  Icons.public_rounded,
                  color: selected == null ? muted : accent,
                ),
                onSelected: view.selectOrigin,
                itemBuilder: (_) => [
                  CheckedPopupMenuItem(
                    value: '',
                    checked: selected == null,
                    child: const Text('Все источники'),
                  ),
                  for (final entry in sources.entries)
                    CheckedPopupMenuItem(
                      value: entry.key,
                      checked: view.origin == entry.key,
                      child: Text(entry.value),
                    ),
                ],
              ),
            PopupMenuButton<String>(
              initialValue: view.order,
              tooltip: 'Сортировка',
              icon: const Icon(Icons.sort_rounded, color: muted),
              onSelected: view.sort,
              itemBuilder: (_) => [
                for (final order in view.orders)
                  PopupMenuItem(value: order, child: Text(order)),
              ],
            ),
            IconButton(
              tooltip: grid ? 'Показать списком' : 'Показать обложки',
              icon: AnimatedSwitcher(
                duration: motion(context),
                child: Icon(
                  grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                  key: ValueKey(grid),
                  color: muted,
                ),
              ),
              onPressed: view.toggleGrid,
            ),
          ],
        ),
        if (selected != null)
          InputChip(
            label: Text(selected, overflow: TextOverflow.ellipsis),
            avatar: const Icon(Icons.public_rounded),
            onDeleted: () => view.selectOrigin(''),
            deleteButtonTooltipMessage: 'Все источники',
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget filters(Map<String, int> counts) => LayoutBuilder(
    builder: (context, box) {
      final options = counts.keys.toList();
      final filter = view.status;
      final select = view.selectStatus;
      final shortAll =
          filter == 'Все' &&
          box.maxWidth < MediaQuery.textScalerOf(context).scale(126);
      final compact =
          box.maxWidth < MediaQuery.textScalerOf(context).scale(184);
      final threshold = switch (options.length) {
        <= 4 => 440.0,
        5 => 640.0,
        6 => 736.0,
        _ => 932.0,
      };
      if (box.maxWidth < MediaQuery.textScalerOf(context).scale(threshold)) {
        return Align(
          alignment: Alignment.centerLeft,
          child: PopupMenuButton<String>(
            tooltip: 'Выбрать полку',
            position: PopupMenuPosition.under,
            onSelected: select,
            itemBuilder: (_) => [
              for (final s in options) ...[
                if (s == ShelfView.following) const PopupMenuDivider(),
                CheckedPopupMenuItem(
                  checked: filter == s,
                  value: s,
                  child: Row(
                    children: [
                      Expanded(child: Text(s)),
                      const SizedBox(width: 14),
                      Text(
                        '${counts[s]}',
                        style: const TextStyle(color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      filter == 'Все' && !shortAll ? view.allLabel : filter,
                      style: const TextStyle(
                        fontSize: 18,
                        letterSpacing: -.4,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!compact || shortAll) ...[
                    const SizedBox(width: 9),
                    Text(
                      '·  ${counts[filter]}',
                      style: const TextStyle(
                        color: muted,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(width: 3),
                  const Icon(Icons.expand_more_rounded, color: accent),
                ],
              ),
            ),
          ),
        );
      }
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final s in options)
            ChoiceChip(
              showCheckmark: false,
              selected: filter == s,
              selectedColor: accent,
              backgroundColor: panel,
              side: BorderSide.none,
              labelStyle: TextStyle(
                color: filter == s ? ink : muted,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(s),
                  const SizedBox(width: 7),
                  Text('${counts[s]}'),
                ],
              ),
              onSelected: (_) => select(s),
            ),
        ],
      );
    },
  );
}
