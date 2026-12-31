import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catalog_session.dart';
import 'manga_catalog.dart';
import 'media_sources.dart';
import 'source_picker.dart';

/// Shared by the main screen and searches opened from nested detail routes.
/// They share the cover cache and pins, while the result lists stay separate.
class Discovery {
  final SourcePreferences preferences;
  final CatalogSession catalog;
  Discovery(SharedPreferences? settings, MangaApi api)
    : preferences = SourcePreferences(settings),
      catalog = CatalogSession(
        api: api,
        site: savedSource(
          MangaSite.values,
          settings?.getString('catalog.site'),
        ),
      );

  void dispose() {
    catalog.dispose();
    preferences.dispose();
  }
}

class TitleLookup extends InheritedWidget {
  final void Function(BuildContext, MediaSource, String) open;

  const TitleLookup({required this.open, required super.child, super.key});

  static Widget action(BuildContext context, MediaSource source, String title) {
    final lookup = context.dependOnInheritedWidgetOfExactType<TitleLookup>();
    if (lookup == null ||
        !mediaSources.any((s) => s.kind == source.kind && s != source)) {
      return const SizedBox.shrink();
    }
    return IconButton(
      tooltip: 'Найти на других сайтах',
      icon: const Icon(Icons.travel_explore_rounded),
      onPressed: () => lookup.open(context, source, title),
    );
  }

  @override
  bool updateShouldNotify(TitleLookup oldWidget) => oldWidget.open != open;
}
