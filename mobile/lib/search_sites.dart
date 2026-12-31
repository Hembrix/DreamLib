import 'package:material_ui/material_ui.dart';

import 'media_sources.dart';
import 'source_picker.dart';
import 'style.dart';

/// Edits a draft. Dismissing the sheet leaves the last saved choice intact.
Future<Set<String>?> chooseSearchSites(
  BuildContext context,
  SourcePreferences prefs, {
  List<MediaSource> sites = mediaSources,
}) => showModalBottomSheet<Set<String>>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (_) => _SearchSites(sites, prefs),
);

class _SearchSites extends StatefulWidget {
  final List<MediaSource> sites;
  final SourcePreferences prefs;
  const _SearchSites(this.sites, this.prefs);

  @override
  State<_SearchSites> createState() => _SearchSitesState();
}

class _SearchSitesState extends State<_SearchSites> {
  late final ids = widget.sites
      .where(widget.prefs.searchable)
      .map((s) => s.id)
      .toSet();
  String query = '';

  Widget siteRow(MediaSource site) {
    final active = ids.contains(site.id);
    return Padding(
      key: ValueKey(site.id),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: active ? const Color(0xff2e2842) : softPanel,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: CheckboxListTile(
          value: active,
          onChanged: (value) => setState(() {
            if (value == true) {
              ids.add(site.id);
            } else {
              ids.remove(site.id);
            }
          }),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  site.label,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (widget.prefs.pinned(site)) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.star_rounded,
                  color: accent,
                  size: 18,
                  semanticLabel: 'В избранном',
                ),
              ],
            ],
          ),
          subtitle: Text(
            site.host,
            style: const TextStyle(color: muted, fontSize: 13),
          ),
          contentPadding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.prefs
        .ordered(widget.sites)
        .where((site) => matchesSource(site, query))
        .toList();
    final selectedAll =
        visible.isNotEmpty && visible.every((s) => ids.contains(s.id));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .88,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: CustomScrollView(
                  shrinkWrap: true,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      sliver: SliverList.list(
                        children: [
                          Visibility(
                            visible:
                                MediaQuery.viewInsetsOf(context).bottom == 0 &&
                                query.isEmpty,
                            child: const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Сайты для поиска',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 21,
                                  ),
                                ),
                                SizedBox(height: 8),
                                Text(
                                  'На каталоги и подписки этот выбор не влияет.',
                                  style: TextStyle(color: muted, height: 1.4),
                                ),
                              ],
                            ),
                          ),
                          if (widget.sites.length > 4) ...[
                            const SizedBox(height: 12),
                            TextField(
                              onChanged: (text) => setState(
                                () => query = text.trim().toLowerCase(),
                              ),
                              decoration: const InputDecoration(
                                hintText: 'Сайт или домен',
                                prefixIcon: Icon(Icons.search_rounded),
                                fillColor: softPanel,
                              ),
                            ),
                          ],
                          if (visible.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 18),
                              child: Text(
                                'Сайт не найден',
                                textAlign: TextAlign.center,
                              ),
                            ),
                        ],
                      ),
                    ),
                    for (final kind in MediaKind.values)
                      if (visible.any((site) => site.kind == kind))
                        ...section(
                          kind,
                          visible.where((site) => site.kind == kind).toList(),
                        ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: visible.isEmpty
                          ? null
                          : () => setState(() {
                              final group = visible.map((s) => s.id);
                              if (selectedAll) {
                                ids.removeAll(group);
                              } else {
                                ids.addAll(group);
                              }
                            }),
                      child: Text(
                        query.isEmpty
                            ? (selectedAll ? 'Снять все' : 'Выбрать все')
                            : '${selectedAll ? "Снять" : "Выбрать"} · ${visible.length}',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: ids.isEmpty
                            ? null
                            : () => Navigator.pop(context, ids),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Готово · ${ids.length}'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> section(MediaKind kind, List<MediaSource> sites) => [
    SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
        child: Text(
          kind.label,
          style: const TextStyle(color: accent, fontWeight: FontWeight.w700),
        ),
      ),
    ),
    SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      sliver: SliverList.builder(
        itemCount: sites.length,
        itemBuilder: (_, i) => siteRow(sites[i]),
      ),
    ),
  ];
}
