import 'package:dreamlib/anime_models.dart';
import 'package:dreamlib/anime_providers.dart';
import 'package:dreamlib/browse_controls.dart';
import 'package:dreamlib/media_sources.dart';
import 'package:dreamlib/library_query.dart';
import 'package:dreamlib/library_tools.dart';
import 'package:dreamlib/search_sites.dart';
import 'package:dreamlib/source_picker.dart';
import 'package:dreamlib/style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Site implements MediaSource {
  final int index;
  const _Site(this.index);
  @override
  String get id => 'source-$index';
  @override
  String get label => 'Каталог $index';
  @override
  String get host => 'site$index.test';
  @override
  MediaKind get kind => MediaKind.books;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Library search matches separate words in any order, genres, aliases, and Cyrillic', () {
    expect(
      LibraryQuery('  ЁДзакура   драма реманга ').matches([
        'Семейка Едзакура',
        'Драма',
        ...MangaSite.remanga.searchTerms,
      ]),
      isTrue,
    );
    expect(
      LibraryQuery('драма неизвестно').matches(['Драма', 'Книга']),
      isFalse,
    );
    expect(LibraryQuery('鬼滅 TV').matches(['鬼滅の刃', 'TV']), isTrue);
    expect(matchesSource(AnimeSource.dreamCast, 'Дрим Каст'), isTrue);
    expect(matchesSource(AnimeSource.libria, 'АниЛибрия'), isTrue);
    expect(matchesSource(MangaSite.mangalib, 'манга либ'), isTrue);
  });

  test('Subscriptions and new releases count titles once while preserving status totals', () {
    for (final kind in MediaKind.values) {
      final view = ShelfView(kind, null);
      addTearDown(view.dispose);
      view.selectStatus(view.freshLabel);
      final totals = ShelfCounts(view, ['В планах'], subscriptions: true);
      expect(totals.include('В планах', fresh: 5), isTrue);
      expect(totals.include('В планах', fresh: 0), isFalse);
      expect(totals.include('В планах', fresh: null), isFalse);
      expect(totals.values, {
        'Все': 3,
        'В планах': 3,
        'Подписки': 2,
        view.freshLabel: 1,
      });
      expect(
        ShelfCounts(view, [
          'В планах',
        ], subscriptions: false).values[view.freshLabel],
        0,
      );
    }
  });

  test('Every source has an unambiguous permanent ID and capability set', () {
    expect(mediaSources.map((s) => s.id).toSet().length, mediaSources.length);
    expect(mediaSources.map((s) => s.host).toSet().length, mediaSources.length);
    expect(mediaSources.map((s) => s.kind).toSet(), MediaKind.values.toSet());
    expect(AnimeSource.libria.key(34), '34');
    expect(AnimeSource.dreamCast.key(34), 'dc:34');
    expect(MangaSite.remanga.key('one'), 'remanga:one');
    expect(MangaSite.mangalib.key('34--old'), 'mangalib:34');
    expect(AnimeSource.fromCache(null), AnimeSource.libria);
    expect(AnimeSource.fromCache('dreamcast'), AnimeSource.dreamCast);
    expect(() => AnimeSource.fromCache('unknown'), throwsFormatException);
    expect(savedSource(AnimeSource.values, 'dreamCast'), AnimeSource.dreamCast);
    expect(savedSource(MangaSite.values, 'gone'), MangaSite.values.first);
    for (final source in AnimeSource.values) {
      expect(AnimeSource.fromHost('WWW.${source.host}'), source);
      for (final domain in [source.host, ...source.aliases]) {
        expect(AnimeSource.fromHost(domain), source);
        final link = AnimeLink.match(
          source.releasePage('34-demo').replace(host: domain),
        );
        expect(link?.source, source);
        expect(link?.catalog, isFalse);
        expect(link?.page, source.releasePage('34-demo'));
      }
      expect(AnimeSource.fromCache(source.cacheKey), source);
      expect(source.accepts(source.host), isTrue);
      expect(source.accepts('${source.host}.bad.test'), isFalse);
      final provider = const AnimeProviders()[source];
      expect(provider.schedule == null, provider.schedulePage == null);
      if (provider.schedulePage != null) {
        final link = AnimeLink.match(provider.schedulePage);
        expect(link?.source, source);
        expect(link?.schedule, true);
      }
    }
  });

  test('Pins survive a restart and registry changes without overriding the active site', () async {
    SharedPreferences.setMockInitialValues({
      'catalog.pinned.v1': <String>['source-7', 'missing'],
    });
    final settings = await SharedPreferences.getInstance();
    final prefs = SourcePreferences(settings);
    addTearDown(prefs.dispose);
    final list = List.generate(9, _Site.new);
    expect(prefs.quick(list, list.first, 2), [list[7], list.first]);
    expect(prefs.quick(list, list[5], 1), [list[5]]);
    expect(prefs.quick(list, list[5], 0), isEmpty);
    await prefs.toggle(list.last);
    await prefs.toggle(AnimeSource.dreamCast);
    expect(settings.getStringList('catalog.pinned.v1'), contains('missing'));
    final restored = SourcePreferences(settings);
    addTearDown(restored.dispose);
    expect(restored.ordered(list).take(2), [list[7], list[8]]);
    expect(restored.ordered(AnimeSource.values).first, AnimeSource.dreamCast);
    expect(restored.quick(list, list[3], 2), [list[7], list[3]]);
    await restored.toggle(list[7]);
    expect(restored.pinned(list[7]), isFalse);
  });

  test('Custom search set survives reordering and excludes new sites until enabled', () async {
    SharedPreferences.setMockInitialValues({
      'catalog.pinned.v1': <String>['source-2'],
    });
    final settings = await SharedPreferences.getInstance();
    final initial = SourcePreferences(settings);
    addTearDown(initial.dispose);
    final sites = List.generate(4, _Site.new);
    expect(sites.every(initial.searchable), isTrue);
    await initial.selectSearchSites(sites, {sites.first.id, sites.last.id});
    expect(initial.pinned(sites[2]), isTrue);
    expect(initial.searchable(sites[2]), isFalse);
    final restored = SourcePreferences(settings);
    addTearDown(restored.dispose);
    final expanded = [...sites.reversed, const _Site(9)];
    expect(expanded.where(restored.searchable), [sites.last, sites.first]);
    await expectLater(
      restored.selectSearchSites(sites, {}),
      throwsArgumentError,
    );
    await expectLater(
      restored.selectSearchSites(sites, {'other'}),
      throwsArgumentError,
    );
    await restored.selectSearchSites(
      expanded,
      expanded.map((s) => s.id).toSet(),
    );
    expect(restored.searchable(const _Site(12)), isTrue);
    expect(settings.containsKey('catalog.search.sites.v1'), isFalse);
    expect(matchesSource(AnimeSource.libria, 'anilibria.tv'), isTrue);
  });

  testWidgets(
    'Search checked sites by domain with large text and keyboard, dismiss without applying',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.reset);
      final prefs = SourcePreferences(null);
      addTearDown(prefs.dispose);
      final list = List.generate(12, _Site.new);
      Set<String>? returned;
      await t.pumpWidget(
        MaterialApp(
          theme: dreamTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.35)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  returned = await chooseSearchSites(
                    context,
                    prefs,
                    sites: list,
                  );
                },
                child: const Text('Выбор'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Выбор'));
      await t.pumpAndSettle();
      await t.tap(find.text('Снять все'));
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      final filter = find.widgetWithText(TextField, 'Сайт или домен');
      await t.enterText(filter, 'site11.TEST');
      t.view.viewInsets = const FakeViewPadding(bottom: 290);
      await t.pumpAndSettle();
      expect(find.text('site11.test').hitTestable(), findsOneWidget);
      await t.tap(find.text('site11.test'));
      await t.pumpAndSettle();
      expect(find.text('Готово · 1'), findsOneWidget);
      expect(t.takeException(), isNull);
      t.view.resetViewInsets();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(returned, isNull);
      expect(list.every(prefs.searchable), isTrue);
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final size in [const Size(320, 640), const Size(820, 1040)]) {
    testWidgets(
      'Switch and pin among 12 sources at $size, filter by domain with keyboard',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final preferences = SourcePreferences(null);
        addTearDown(preferences.dispose);
        final list = List.generate(12, _Site.new);
        final input = TextEditingController();
        addTearDown(input.dispose);
        var site = list.first;
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.35)),
              child: child!,
            ),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, change) => SourceSearch<_Site>(
                  preferences: preferences,
                  sources: list,
                  selected: site,
                  onSelect: (s) => change(() => site = s),
                  controller: input,
                  onChanged: (_) {},
                  onSubmitted: (_) {},
                  onClear: () {},
                  hint: 'Поиск',
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Каталог 11'), findsNothing);
        await t.tap(find.byTooltip('Все источники'));
        await t.pumpAndSettle();
        final filter = find.widgetWithText(TextField, 'Сайт или домен');
        await t.enterText(filter, 'missing');
        await t.pumpAndSettle();
        expect(find.text('Сайт не найден'), findsOneWidget);
        t.view.viewInsets = const FakeViewPadding(bottom: 290);
        await t.pumpAndSettle();
        await t.enterText(filter, 'SITE11.Test');
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final star = find.byTooltip('В избранное · Каталог 11');
        await t.ensureVisible(star);
        await t.pumpAndSettle();
        await t.tap(star);
        await t.pumpAndSettle();
        expect(preferences.pinned(list.last), isTrue);
        await t.tap(find.text('site11.test'));
        await t.pumpAndSettle();
        expect(site, list.last);
        expect(find.text('Каталог 11'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
