import 'dart:async';

import 'package:dreamlib/anime_providers.dart';
import 'package:dreamlib/catalog_search.dart';
import 'package:dreamlib/media_sources.dart';
import 'package:flutter_test/flutter_test.dart';

import 'discovery_fixture.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late SearchManga manga;
  late SearchLibria libria;
  late SearchDream dream;
  late CatalogSearch search;

  setUp(() {
    manga = SearchManga();
    libria = SearchLibria();
    dream = SearchDream();
    search = CatalogSearch(manga, AnimeProviders(api: libria, dream: dream));
    addTearDown(search.dispose);
  });

  test(
    'Reject empty, overlong and URL queries before contacting any site',
    () async {
      for (final value in [
        ' ',
        'a' * 151,
        'https://remanga.org/manga/one/main',
        'mangalib.me/ru',
        'Архив http://link.test/1',
        'www.site.test',
        '//site.test',
        'x@y.test',
        'a\nb',
      ]) {
        expect(titleProblem(value), isNotNull, reason: value);
        search.submit(value, mediaSources);
      }
      await settle();
      expect(manga.calls, isEmpty);
      expect(libria.calls, isEmpty);
      expect(dream.calls, isEmpty);
      expect(search.groups, isEmpty);
      expect(titleProblem('Сезон 2.5'), isNull);
    },
  );

  test('Only retry the failing site and retain same numeric IDs from separate sources', () async {
    dream.fail = true;
    search.submit('  Сериал  ', [...mediaSources, AnimeSource.dreamCast]);
    await settle();
    expect(search.term, 'Сериал');
    expect(search.pending, 0);
    expect(search.groups.length, mediaSources.length);
    expect(manga.calls.map((c) => c.$2), ['Сериал', 'Сериал']);
    expect(libria.calls, ['Сериал']);
    expect(dream.calls, [('Сериал', 1)]);
    final failed = search.groups.singleWhere((g) => g.failed);
    expect(failed.source, AnimeSource.dreamCast);
    expect(search.count, 7);
    dream.fail = false;
    search.request(failed);
    search.request(failed);
    await settle();
    expect(failed.failed, false);
    expect(search.count, 8);
    expect(manga.calls, hasLength(2));
    expect(libria.calls, hasLength(1));
    expect(dream.calls, hasLength(2));
    final keys = search.groups
        .expand((g) => g.items.map((row) => row.key))
        .toList();
    expect(keys, containsAll(['34', 'dc:34', 'remanga:book-1', 'mangalib:1']));
    expect(keys.toSet(), hasLength(keys.length));
    search.request(failed);
    await settle();
    expect(dream.calls.last, ('Сериал', 2));
    expect(failed.items.last.key, 'dc:35');
    expect(failed.more, false);
  });

  test(
    'Per-site pagination uses its own seed, does not duplicate titles or loop',
    () async {
      search.submit('Текст', MangaSite.values);
      await settle();
      final group = search.groups.last;
      expect(group.items, hasLength(3));
      expect(group.items.every((i) => i.source == group.source), true);
      manga.blocked.add(MangaSite.mangalib);
      search.request(group);
      await settle();
      expect(group.failed, isTrue);
      expect(group.page, 1);
      expect(group.items, hasLength(3));
      manga.blocked.clear();
      manga.overlap = true;
      search.request(group);
      await settle();
      expect(manga.calls.last, (MangaSite.mangalib, 'Текст', 2, 'page-1'));
      expect(group.items, hasLength(3));
      expect(group.failed, false);
      expect(group.more, false);
      expect(search.groups.first.page, 1);
    },
  );

  test('Removing sites drops queued work and discards late answers without reloading other groups', () async {
    final wait = Completer<void>();
    manga.delays['Запрос'] = wait;
    libria.delays['Запрос'] = wait;
    search.submit('Запрос', mediaSources);
    expect(search.pending, 4);
    expect(dream.calls, isEmpty);
    search.restrictTo([MangaSite.remanga]);
    expect(search.pending, 1);
    wait.complete();
    await settle();
    expect(search.pending, 0);
    expect(dream.calls, isEmpty);
    expect(search.groups.single.source, MangaSite.remanga);
    expect(search.count, 3);
    expect(manga.calls, hasLength(2));
    search.restrictTo([]);
    expect(search.term, isEmpty);
    expect(search.groups, isEmpty);
  });

  test(
    'Bounded work queue drops stale queued sites and ignores late replies',
    () async {
      final wait = Completer<void>();
      manga.delays['Старое'] = wait;
      libria.delays['Старое'] = wait;
      search.submit('Старое', mediaSources);
      expect(
        manga.calls.length + libria.calls.length,
        CatalogSearch.concurrency,
      );
      expect(dream.calls, isEmpty);
      final old = search.groups.first;
      search.submit('Новое', [AnimeSource.dreamCast]);
      expect(dream.calls, isEmpty);
      wait.complete();
      await settle();
      expect(dream.calls, [('Новое', 1)]);
      expect(search.groups.single.items.single.key, 'dc:34');
      expect(search.term, 'Новое');
      expect(old.items, isEmpty);
      search.request(old);
      expect(manga.calls, hasLength(2));
    },
  );

  test(
    'Clearing or disposing stops queued requests and updates safely',
    () async {
      for (final dispose in [true, false]) {
        final wait = Completer<void>();
        final controller = CatalogSearch(
          manga,
          AnimeProviders(api: libria, dream: dream),
        );
        var changes = 0;
        controller.addListener(() => changes++);
        manga.delays['Заголовок'] = wait;
        libria.delays['Заголовок'] = wait;
        controller.submit('Заголовок', mediaSources);
        if (dispose) {
          controller.dispose();
        } else {
          controller.clear();
        }
        final before = changes;
        wait.complete();
        await settle();
        expect(changes, before);
        expect(dream.calls, isEmpty);
        if (!dispose) controller.dispose();
      }
    },
  );
}
