import 'package:material_ui/material_ui.dart';

import 'media_sources.dart';
import 'source_picker.dart';
import 'style.dart';

class CatalogHeading extends StatelessWidget {
  final MediaSource source;
  final VoidCallback? paste, openSite;
  const CatalogHeading(
    this.source, {
    required this.paste,
    required this.openSite,
    super.key,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = MediaQuery.textScalerOf(context).scale(16) > 20;
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(
          children: [
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: const Text(
                  'Каталог',
                  style: TextStyle(
                    fontSize: 29,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                  ),
                ),
              ),
            ),
            if (compact)
              IconButton(
                tooltip: 'Вставить ссылку',
                onPressed: paste,
                icon: const Icon(Icons.add_link_rounded, color: accent),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * .5),
                child: TextButton(
                  onPressed: paste,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (box.maxWidth >= 325) ...[
                        const Icon(Icons.add_link_rounded, size: 19),
                        const SizedBox(width: 6),
                      ],
                      const Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Вставить ссылку'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            IconButton(
              tooltip: 'Открыть ${source.label} в браузере',
              onPressed: openSite,
              icon: const Icon(Icons.open_in_new_rounded),
            ),
          ],
        ),
      );
    },
  );
}

class MediaTabs extends StatelessWidget {
  final MediaKind active;
  final ValueChanged<MediaKind> onChanged;
  final Map<MediaKind, int>? counts;
  final VoidCallback? onSearch;
  const MediaTabs(
    this.active, {
    required this.onChanged,
    this.counts,
    this.onSearch,
    super.key,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final fullSearch = box.maxWidth >= scaler.scale(346);
      final icons = box.maxWidth >= scaler.scale(305);
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: softPanel)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    for (final kind in MediaKind.values)
                      Flexible(
                        child: Semantics(
                          button: true,
                          selected: kind == active,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => onChanged(kind),
                            child: AnimatedContainer(
                              duration: motion(context),
                              curve: Curves.easeOutCubic,
                              constraints: const BoxConstraints(minHeight: 48),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    width: 3,
                                    color: active == kind
                                        ? accent
                                        : Colors.transparent,
                                  ),
                                ),
                              ),
                              padding: EdgeInsets.symmetric(
                                horizontal: icons ? 12 : 7,
                                vertical: 8,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (icons) ...[
                                      Icon(
                                        kind == MediaKind.books
                                            ? Icons.menu_book_rounded
                                            : Icons.smart_display_outlined,
                                        color: active == kind ? accent : muted,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Text(
                                      kind.label,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: active == kind ? accent : muted,
                                      ),
                                    ),
                                    if (counts?[kind] case final count?) ...[
                                      const SizedBox(width: 8),
                                      Text(
                                        '$count',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: muted,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (onSearch != null)
                if (fullSearch)
                  TextButton.icon(
                    onPressed: onSearch,
                    icon: const Icon(Icons.travel_explore_rounded, size: 20),
                    label: const Text('Искать везде'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                  )
                else
                  IconButton(
                    onPressed: onSearch,
                    tooltip: 'Искать везде',
                    icon: const Icon(
                      Icons.travel_explore_rounded,
                      color: accent,
                    ),
                  ),
            ],
          ),
        ),
      );
    },
  );
}

class SourceSearch<T extends MediaSource> extends StatelessWidget {
  final SourcePreferences preferences;
  final List<T> sources;
  final T selected;
  final ValueChanged<T> onSelect;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final String hint;
  final Widget? action;

  const SourceSearch({
    required this.sources,
    required this.selected,
    required this.preferences,
    required this.onSelect,
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.hint,
    this.action,
    super.key,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= MediaQuery.textScalerOf(context).scale(600);
      final tabs = ListenableBuilder(
        listenable: preferences,
        builder: (_, _) => LayoutBuilder(
          builder: (context, area) {
            final scaler = MediaQuery.textScalerOf(context);
            final capacity = ((area.maxWidth - 54) / scaler.scale(116))
                .floor()
                .clamp(2, 4);
            final options = preferences.quick(sources, selected, capacity);
            Future<void> choose() async {
              final site = await pickSource(
                context,
                sources: sources,
                selected: selected,
                preferences: preferences,
              );
              if (site != null && context.mounted) onSelect(site);
            }

            if (options.length == 1 || area.maxWidth < scaler.scale(188)) {
              return Tooltip(
                message: 'Все источники',
                child: TextButton.icon(
                  onPressed: choose,
                  icon: const Icon(Icons.expand_more_rounded),
                  label: Text(selected.label, overflow: TextOverflow.ellipsis),
                ),
              );
            }
            return Row(
              children: [
                Expanded(
                  child: SectionSwitch<T>(
                    options: options,
                    selected: selected,
                    label: (site) => site.label,
                    onSelect: onSelect,
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Все источники',
                  onPressed: choose,
                  icon: const Icon(Icons.expand_more_rounded, color: muted),
                ),
              ],
            );
          },
        ),
      );
      final field = Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              decoration: InputDecoration(
                hintText: hint,
                hintMaxLines: 1,
                hintStyle: const TextStyle(fontSize: 15, color: muted),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 14,
                ),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: controller.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Очистить поиск',
                        onPressed: onClear,
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
          ),
          if (action != null) ...[const SizedBox(width: 10), action!],
        ],
      );
      if (!wide) {
        return Column(children: [tabs, const SizedBox(height: 10), field]);
      }
      return Row(
        children: [
          Expanded(flex: 4, child: tabs),
          const SizedBox(width: 14),
          Expanded(flex: 6, child: field),
        ],
      );
    },
  );
}

class SectionSwitch<T> extends StatelessWidget {
  final List<T> options;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelect;

  const SectionSwitch({
    required this.options,
    required this.selected,
    required this.label,
    required this.onSelect,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    assert(options.length >= 2 && options.contains(selected));
    return DecoratedBox(
      decoration: const BoxDecoration(color: panel, borderRadius: radius),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedAlign(
                alignment: AlignmentDirectional(
                  -1 + 2 * options.indexOf(selected) / (options.length - 1),
                  0,
                ),
                curve: Curves.easeOutCubic,
                duration: motion(context),
                child: FractionallySizedBox(
                  widthFactor: 1 / options.length,
                  heightFactor: 1,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.all(Radius.circular(14)),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (final source in options)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: selected == source,
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => onSelect(source),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 44),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 8,
                            ),
                            alignment: Alignment.center,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                label(source),
                                style: TextStyle(
                                  color: selected == source ? ink : muted,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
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
          ],
        ),
      ),
    );
  }
}
