import 'dart:io';

import 'package:dreamlib/manga_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  if (!const bool.fromEnvironment('LIVE_CATALOG')) return;
  const api = MangaApi();
  for (final site in MangaSite.values) {
    test('${site.label} public catalog, paging, filters, search and title', () async {
      final opts = await api.options(site);
      expect(opts.genres.length, greaterThan(10));
      final type = opts.types.firstWhere((i) => i.label == 'Манхва');
      final genre = opts.genres.firstWhere(
        (i) => i.label == (site == MangaSite.remanga ? 'Экшен' : 'Боевик'),
      );
      final status = opts.statuses.firstWhere(
        (i) => i.id == (site == MangaSite.remanga ? 2 : 1),
      );
      final popular = CatalogQuery(site);
      final first = await api.fetch(popular, 1);
      expect(first.more, isTrue);
      expect(first.titles.length, greaterThan(5));
      final second = await api.fetch(popular, 2, seed: first.seed);
      final ids = first.titles.map((e) => e.key).toSet();
      expect(second.titles.any((e) => !ids.contains(e.key)), isTrue);
      final search = await api.fetch(CatalogQuery(site, text: 'Наруто'), 1);
      expect(
        search.titles.any((e) => e.title.toLowerCase().contains('наруто')),
        isTrue,
      );
      final limited = await api.fetch(
        CatalogQuery(
          site,
          order: MangaOrder.updates,
          filter: CatalogFilter(
            type: type,
            status: status,
            genres: [genre],
            fromYear: 2022,
            toYear: 2025,
          ),
        ),
        1,
      );
      expect(limited.titles, isNotEmpty);
      for (final title in limited.titles) {
        expect(title.type, type.label);
        expect(title.status, status.label);
        if (title.year.isNotEmpty) {
          expect(int.parse(title.year), inInclusiveRange(2022, 2025));
        }
        if (title.genres.isNotEmpty) {
          expect(title.genres, contains(genre.label));
        }
      }
      final recent = await api.fetch(
        CatalogQuery(site, order: MangaOrder.recent),
        1,
      );
      final rated = await api.fetch(
        CatalogQuery(site, order: MangaOrder.rating),
        1,
      );
      expect(recent.titles.first.key, isNot(first.titles.first.key));
      expect(rated.titles.first.rating, greaterThanOrEqualTo(8));
      final sample = first.titles.firstWhere((t) => t.cover != null);
      final cover = await sample.source.cover(sample.cover);
      expect(
        cover,
        isNotNull,
        reason: 'Cover missing on ${site.label} for ${sample.key}',
      );
      final info = await sample.source.fetch();
      expect(info.name, isNotEmpty);
      stdout.writeln(
        '${site.label} · ${first.titles.length} + ${second.titles.length} · '
        '${search.titles.length} search results · ${limited.titles.length} filtered · '
        '${opts.genres.length} genres · ${info.name} · ${cover?.length} bytes',
      );
    }, timeout: const Timeout(Duration(minutes: 4)));
  }
}
