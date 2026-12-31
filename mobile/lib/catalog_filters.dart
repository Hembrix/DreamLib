import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog_session.dart';
import 'manga_catalog.dart';
import 'style.dart';

Future<CatalogFilter?> showCatalogFilters(
  BuildContext context,
  CatalogSession session,
) => showModalBottomSheet<CatalogFilter>(
  context: context,
  backgroundColor: panel,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: false,
  constraints: const BoxConstraints(maxWidth: 680),
  builder: (_) => _Filters(session, session.site, session.feed.filter),
);

class _Filters extends StatefulWidget {
  final CatalogSession session;
  final MangaSite site;
  final CatalogFilter initial;
  const _Filters(this.session, this.site, this.initial);
  @override
  State<_Filters> createState() => _FiltersState();
}

class _FiltersState extends State<_Filters> {
  late Future<CatalogOptions> choices = widget.session.options(widget.site);
  late CatalogOption? type = widget.initial.type,
      status = widget.initial.status;
  late final genres = {for (final g in widget.initial.genres) g.id: g};
  late final from = TextEditingController(
    text: widget.initial.fromYear?.toString(),
  );
  late final to = TextEditingController(
    text: widget.initial.toYear?.toString(),
  );
  String? warning;
  final scroll = ScrollController();
  final genreSearch = TextEditingController();
  final years = GlobalKey();

  @override
  void dispose() {
    from.dispose();
    to.dispose();
    scroll.dispose();
    genreSearch.dispose();
    super.dispose();
  }

  void clear() {
    FocusScope.of(context).unfocus();
    setState(() {
      type = status = null;
      warning = null;
      from.clear();
      to.clear();
      genres.clear();
      genreSearch.clear();
    });
    scroll.jumpTo(0);
  }

  void submit() {
    final start = int.tryParse(from.text), end = int.tryParse(to.text);
    final maxYear = DateTime.now().year + 1;
    final error =
        [from.text, to.text].any(
          (s) =>
              s.isNotEmpty &&
              (s.length != 4 || int.parse(s) < 1000 || int.parse(s) > maxYear),
        )
        ? 'Введите год целиком, не позднее $maxYear'
        : start != null && end != null && start > end
        ? 'Начальный год позже конечного'
        : null;
    if (error != null) {
      setState(() => warning = error);
      final field = years.currentContext;
      if (field != null) {
        Scrollable.ensureVisible(
          field,
          alignment: .3,
          duration: motion(context),
        );
      }
      return;
    }
    Navigator.pop(
      context,
      CatalogFilter(
        type: type,
        status: status,
        genres: genres.values.toList(),
        fromYear: start,
        toYear: end,
      ),
    );
  }

  Widget title(String label) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 9),
    child: Text(
      label,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
    ),
  );

  Widget year(TextEditingController controller, String label) => Expanded(
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(4),
      ],
      onChanged: (_) => setState(() => warning = null),
      textInputAction: controller == from
          ? TextInputAction.next
          : TextInputAction.done,
      decoration: InputDecoration(labelText: label, fillColor: softPanel),
    ),
  );

  Widget options(
    List<CatalogOption> items,
    Set<int?> selected,
    void Function(CatalogOption) change,
  ) => Wrap(
    spacing: 7,
    runSpacing: 4,
    children: [
      for (final option in items)
        FilterChip(
          label: Text(option.label, overflow: TextOverflow.ellipsis),
          selected: selected.contains(option.id),
          showCheckmark: false,
          selectedColor: accent,
          backgroundColor: softPanel,
          side: BorderSide.none,
          labelStyle: TextStyle(
            color: selected.contains(option.id) ? ink : Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
          onSelected: (_) => setState(() => change(option)),
        ),
    ],
  );

  int get count =>
      genres.length +
      (type == null ? 0 : 1) +
      (status == null ? 0 : 1) +
      (from.text.isEmpty && to.text.isEmpty ? 0 : 1);

  Widget genreOptions(List<CatalogOption> items) {
    final query = genreSearch.text.trim().toLowerCase();
    final matches = query.isEmpty
        ? items
        : items.where((g) => g.label.toLowerCase().contains(query)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title('Жанры'),
        if (items.length > 12) ...[
          TextField(
            controller: genreSearch,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Найти жанр',
              fillColor: softPanel,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: genreSearch.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Очистить поиск жанров',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => setState(genreSearch.clear),
                    ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (matches.isEmpty && query.isNotEmpty)
          const Text('Жанр не найден', style: TextStyle(color: muted))
        else
          options(matches, genres.keys.toSet(), (v) {
            if (genres.remove(v.id) == null) genres[v.id] = v;
          }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .94,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 8, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      MediaQuery.sizeOf(context).width <
                              MediaQuery.textScalerOf(context).scale(370)
                          ? 'Фильтры'
                          : 'Фильтры · ${widget.site.label}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: count == 0 && genreSearch.text.isEmpty
                        ? null
                        : clear,
                    child: const Text('Сбросить'),
                  ),
                  IconButton(
                    tooltip: 'Закрыть фильтры',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Flexible(
              child: Scrollbar(
                controller: scroll,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      KeyedSubtree(key: years, child: title('Год выпуска')),
                      Row(
                        children: [
                          year(from, 'От'),
                          const SizedBox(width: 12),
                          year(to, 'До'),
                        ],
                      ),
                      if (warning != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            warning!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      FutureBuilder<CatalogOptions>(
                        future: choices,
                        builder: (context, snapshot) {
                          final data = snapshot.data;
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 28),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }
                          if (data == null) {
                            return Column(
                              children: [
                                const SizedBox(height: 24),
                                const Text('Не удалось получить фильтры сайта'),
                                TextButton(
                                  onPressed: () {
                                    setState(() {
                                      choices = widget.session.options(
                                        widget.site,
                                      );
                                    });
                                  },
                                  child: const Text('Повторить'),
                                ),
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title('Тип произведения'),
                              options(data.types, {
                                type?.id,
                              }, (v) => type = type?.id == v.id ? null : v),
                              title('Статус выпуска'),
                              options(data.statuses, {
                                status?.id,
                              }, (v) => status = status?.id == v.id ? null : v),
                              if (data.genres.isNotEmpty)
                                genreOptions(data.genres),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: submit,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Flexible(
                        child: Text(
                          'Применить фильтры',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      if (count > 0) ...[
                        const SizedBox(width: 8),
                        Badge.count(
                          count: count,
                          backgroundColor: ink,
                          textColor: Colors.white,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
