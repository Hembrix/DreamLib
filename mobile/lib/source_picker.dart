import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'media_sources.dart';
import 'library_query.dart';
import 'style.dart';

/// Sources are addressed by their permanent keys even if the display order
/// changes. Pins control quick access only and never disable saved items.
class SourcePreferences extends ChangeNotifier {
  final SharedPreferences? settings;
  SourcePreferences(this.settings);
  static const _pinsKey = 'catalog.pinned.v1';
  static const _searchKey = 'catalog.search.sites.v1';
  bool _closed = false;
  late final _pins = (settings?.getStringList(_pinsKey) ?? []).toSet();
  late Set<String>? _searchIds = settings?.getStringList(_searchKey)?.toSet();

  bool pinned(MediaSource source) => _pins.contains(source.id);

  /// No stored selection means all current and future sites. An explicit
  /// subset never sends a query to an adapter added by a later update.
  bool searchable(MediaSource source) =>
      _searchIds?.contains(source.id) ?? true;

  Future<void> selectSearchSites(
    List<MediaSource> sites,
    Set<String> selected,
  ) async {
    final known = sites.map((s) => s.id).toSet();
    if (selected.isEmpty || !known.containsAll(selected)) {
      throw ArgumentError.value(selected, 'selected');
    }
    final next = selected.length == known.length
        ? null
        : <String>{...selected, ...?_searchIds?.difference(known)};
    if (setEquals(_searchIds, next)) return;
    final saved = next == null
        ? await settings?.remove(_searchKey)
        : await settings?.setStringList(_searchKey, next.toList());
    if (saved == false) throw StateError('Не удалось сохранить выбор');
    _searchIds = next;
    if (!_closed) notifyListeners();
  }

  Future<void> toggle(MediaSource source) async {
    final wasPinned = pinned(source);
    if (wasPinned) {
      _pins.remove(source.id);
    } else {
      _pins.add(source.id);
    }
    try {
      final saved = await settings?.setStringList(_pinsKey, _pins.toList());
      if (saved == false) throw StateError('Не удалось сохранить выбор');
    } catch (_) {
      if (wasPinned) {
        _pins.add(source.id);
      } else {
        _pins.remove(source.id);
      }
      rethrow;
    }
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  List<T> ordered<T extends MediaSource>(List<T> sources) => [
    ...sources.where(pinned),
    ...sources.where((source) => !pinned(source)),
  ];

  List<T> quick<T extends MediaSource>(List<T> sources, T selected, int limit) {
    if (limit < 1 || sources.isEmpty) return <T>[];
    final result = ordered(sources).take(limit).toList();
    if (!result.contains(selected)) result[result.length - 1] = selected;
    return result;
  }
}

bool matchesSource(MediaSource site, String query) =>
    LibraryQuery(query).matches(site.searchTerms);

Future<T?> pickSource<T extends MediaSource>(
  BuildContext context, {
  required List<T> sources,
  required T selected,
  required SourcePreferences preferences,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) =>
      _Sources(sources: sources, selected: selected, preferences: preferences),
);

class _Sources<T extends MediaSource> extends StatefulWidget {
  final List<T> sources;
  final T selected;
  final SourcePreferences preferences;
  const _Sources({
    required this.sources,
    required this.selected,
    required this.preferences,
  });

  @override
  State<_Sources<T>> createState() => _SourcesState<T>();
}

class _SourcesState<T extends MediaSource> extends State<_Sources<T>> {
  String query = '';
  bool saving = false;
  String? failure;

  Future<void> toggle(T source) async {
    setState(() {
      saving = true;
      failure = null;
    });
    try {
      await widget.preferences.toggle(source);
    } catch (_) {
      failure = 'Не удалось сохранить избранные сайты';
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.preferences;
    final options = prefs
        .ordered(widget.sources)
        .where((s) => matchesSource(s, query))
        .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .78,
          ),
          child: CustomScrollView(
            shrinkWrap: true,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Text(
                      'Источники · ${widget.selected.kind.label}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 21,
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Text(
                      'Избранные сайты отображаются первыми.',
                      style: TextStyle(color: muted),
                    ),
                  ),
                  if (widget.sources.length > 4)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        onChanged: (value) =>
                            setState(() => query = value.trim().toLowerCase()),
                        decoration: const InputDecoration(
                          hintText: 'Сайт или домен',
                          prefixIcon: Icon(Icons.search_rounded),
                          fillColor: softPanel,
                        ),
                      ),
                    ),
                  if (failure != null)
                    Text(failure!, textAlign: TextAlign.center),
                ],
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                sliver: SliverList.builder(
                  itemCount: options.isEmpty ? 1 : options.length,
                  itemBuilder: (_, i) {
                    if (options.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(18),
                        child: Text(
                          'Сайт не найден',
                          textAlign: TextAlign.center,
                        ),
                      );
                    }
                    final option = options[i];
                    final active = option == widget.selected;
                    final pinned = prefs.pinned(option);
                    return Padding(
                      key: ValueKey(option.id),
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Material(
                        color: active ? const Color(0xff2e2842) : panel,
                        borderRadius: radius,
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          contentPadding: const EdgeInsets.only(
                            left: 14,
                            right: 4,
                          ),
                          selected: active,
                          horizontalTitleGap: 10,
                          minLeadingWidth: 22,
                          leading: Icon(
                            active
                                ? Icons.check_circle_rounded
                                : Icons.circle_outlined,
                            color: active ? accent : muted,
                          ),
                          title: Text(
                            option.label,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            option.host,
                            style: const TextStyle(color: muted, fontSize: 13),
                          ),
                          onTap: () => Navigator.pop(context, option),
                          trailing: IconButton(
                            tooltip: pinned
                                ? 'Убрать ${option.label} из избранного'
                                : 'В избранное · ${option.label}',
                            icon: Icon(
                              pinned
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              color: pinned ? accent : muted,
                            ),
                            onPressed: saving ? null : () => toggle(option),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
