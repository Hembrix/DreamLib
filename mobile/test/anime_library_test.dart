import 'package:dreamlib/anime_library.dart';
import 'package:dreamlib/anime_screen.dart';
import 'package:dreamlib/anilibria.dart';
import 'package:dreamlib/style.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast_memory.dart' as memory;

import 'anilibria_test.dart' show exampleAnime, SampleApi;
import 'dream_cast_test.dart' show DreamFixture, dreamFixture;

class _Movies extends SampleApi {
  @override
  Future<Uint8List?> cover(AnimeSummary info) async => null;
}

class _Player extends DreamPlayer {
  final saved = <String, Viewing>{};
  final played = <AnimeEpisode>[];
  @override
  Future<Map<String, Viewing>> progress(Iterable<String> ids) async =>
      Map.of(saved);
  @override
  Future<void> play(AnimeRelease release, AnimeEpisode episode) async {
    played.add(episode);
    saved['${release.info.key}/${episode.id}'] = Viewing(
      40000,
      episode.duration * 1000,
      played.length,
      false,
    );
  }

  @override
  Future<void> mark(String series, AnimeEpisode e, bool seen) async {
    if (seen) {
      saved['$series/${e.id}'] = Viewing(
        e.duration * 1000,
        e.duration * 1000,
        saved.length + 10,
        true,
      );
    } else {
      saved.remove('$series/${e.id}');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final data = AnimeRelease.fromMap(exampleAnime()..remove('poster'));

  test(
    'Persist series metadata and resume unfinished then next unwatched episode',
    () async {
      final db = await memory.databaseFactoryMemory.openDatabase('video');
      addTearDown(db.close);
      final player = _Player();
      final library = AnimeLibrary(db, api: _Movies(), player: player);
      await library.save(data);
      await library.save(data);
      expect(library.items.keys, ['34']);
      expect(library.items['34']!.release.episodes.first.streams, isEmpty);
      expect(library.resume(data), data.episodes.first);
      await library.play(data, data.episodes.first);
      final restored = AnimeLibrary(db, api: _Movies(), player: player);
      await restored.reload();
      final viewed = restored.position('34', data.episodes.first.id)!;
      expect(viewed.fraction, closeTo(40 / 1440, 0.001));
      expect(restored.resume(data), data.episodes.first);
      await restored.mark(data, data.episodes.first, true);
      expect(restored.resume(data), data.episodes.last);
      expect(restored.watched(data), 1);
      await restored.mark(data, data.episodes.last, true);
      expect(restored.resume(data), isNull);
      await restored.mark(data, data.episodes.first, false);
      expect(restored.resume(data), data.episodes.first);
      await restored.remove('34');
      await restored.save(data, refresh: true);
      expect(restored.items, isEmpty);
      await restored.save(data);
      expect(restored.watched(data), 1);
    },
  );

  test('Android channel receives a validated playlist starting at the selected ordinal', () async {
    const channel = MethodChannel('app.dreamlib/video');
    const api = DreamPlayer();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'progress') {
        return {
          '34/e': [3520, 4000, 42, false],
          'wrong': [1],
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await api.play(data, data.episodes.last);
    expect(calls.single.arguments['index'], 1);
    expect(calls.single.arguments['episodes'][1]['streams'].keys, [
      '480',
      '720',
    ]);
    expect(calls.single.arguments['episodes'][0]['opening']['start'], 65);
    final cached = AnimeRelease.fromMap(data.toMap(), cached: true);
    await expectLater(
      api.play(cached, cached.episodes.last),
      throwsFormatException,
    );
    expect(calls.length, 1);
    final history = await api.progress(['34']);
    expect(history.keys, ['34/e']);
    expect(history['34/e']!.position, 3520);
    expect(videoTime(3723), '1:02:03');
    expect(videoTime(59), '00:59');
  });

  for (final size in [const Size(320, 680), const Size(820, 1180)]) {
    testWidgets(
      'Anime details, selected episode and sorting at ${size.width}',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final db = (await t.runAsync(
          () =>
              memory.databaseFactoryMemory.openDatabase('movie-${size.width}'),
        ))!;
        addTearDown(db.close);
        final player = _Player();
        final library = AnimeLibrary(db, api: _Movies(), player: player);
        await t.runAsync(() => library.save(data));
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            home: AnimeDetail(library, data, selected: data.episodes.last.id),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Вышло серий · 2 из 12'), findsOneWidget);
        expect(find.text('Смотреть · Серия 2'), findsOneWidget);
        await t.tap(find.byTooltip('Сначала новые'));
        await t.pumpAndSettle();
        expect(
          t.getTopLeft(find.text('Серия 2')).dy,
          lessThan(t.getTopLeft(find.text('Серия 1')).dy),
        );
        await t.tap(find.text('Смотреть · Серия 2'));
        await t.pumpAndSettle();
        expect(player.played.single.id, data.episodes.last.id);
        expect(find.text('Продолжить · Серия 2'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  test(
    'Same release ID on two sites never merges a show or its playback history',
    () async {
      final db = await memory.databaseFactoryMemory.openDatabase('video-sites');
      addTearDown(db.close);
      final player = _Player();
      final dream = DreamFixture();
      final library = AnimeLibrary(
        db,
        api: _Movies(),
        dream: dream,
        player: player,
      );
      final link = AnimeLink.match(
        Uri.parse('https://dreamerscast.com/home/release/34-demo'),
      )!;
      final cast = await library.resolve(link);
      await library.save(cast);
      await library.save(data);
      expect(library.items.keys, unorderedEquals(['dc:34', '34']));
      for (final item in [cast, data]) {
        expect(item.awaitingEpisodes, isTrue);
        for (final episode in item.episodes) {
          await library.mark(item, episode, true);
        }
        expect(library.caughtUp(item), isTrue);
        expect(library.resume(item), isNull);
        if (item == cast) expect(library.watched(data), 0);
      }
      final updated = await DreamFixture(dreamFixture(published: 3))
          .release('34-demo');
      await library.save(updated, refresh: true);
      final cached = library.items['dc:34']!.release;
      expect(library.caughtUp(cached), isFalse);
      expect(library.resume(cached)!.ordinal, 3);
      expect(library.caughtUp(data), isTrue);
      expect(cached.episodes.last.streams, isEmpty);
      final playable = await library.refresh(cast.info);
      expect(playable.episodes.first.streams.keys, [0]);
      expect(dream.requests, [
        '/home/release/34-demo',
        '/home/release/34-demo',
      ]);
      await library.remove('dc:34');
      expect(library.items.keys, ['34']);
    },
  );

  test(
    'Native API receives Dream Cast master and separate progress keys',
    () async {
      const channel = MethodChannel('app.dreamlib/video');
      const api = DreamPlayer();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final release = await DreamFixture().release('34-demo');
      await api.play(release, release.episodes.last);
      await api.mark(release.info.key, release.episodes.last, true);
      final args = calls.first.arguments;
      expect(args['source'], 'dreamCast');
      expect(args['id'], 34);
      expect(args['index'], 1);
      expect(args['episodes'][1]['streams'].keys, ['0']);
      expect(calls.last.arguments['series'], 'dc:34');
      expect(calls.last.arguments['episode'], 'ep-2');
    },
  );

  for (final provider in AnimeSource.values) {
    testWidgets(
      'Only released episodes are shown while waiting on ${provider.label}',
      (t) async {
        final db = (await t.runAsync(
          () => memory.databaseFactoryMemory.openDatabase(
            'wait-${provider.name}',
          ),
        ))!;
        addTearDown(db.close);
        final library = AnimeLibrary(
          db,
          api: _Movies(),
          dream: DreamFixture(dreamFixture(published: 3)),
          player: _Player(),
        );
        final item = provider == AnimeSource.libria
            ? data
            : await DreamFixture().release('34-demo');
        await t.runAsync(() async {
          await library.save(item);
          for (final e in item.episodes) {
            await library.mark(item, e, true);
          }
        });
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            home: AnimeDetail(library, item, cached: true),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Вышло серий · 2 из 12'), findsOneWidget);
        expect(find.text('Ждём продолжения'), findsOneWidget);
        expect(find.text('Серия 3'), findsNothing);
        expect(find.textContaining('Заново ·'), findsNothing);
        if (provider == AnimeSource.dreamCast) {
          await t.tap(find.text('Проверить новые серии'));
          await t.pumpAndSettle();
          expect(find.text('Вышло серий · 3 из 12'), findsOneWidget);
          expect(find.text('Смотреть · Серия 3'), findsOneWidget);
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  for (final width in [320.0, 820.0]) {
    testWidgets(
      'Dream Cast paged catalog, schedule and direct link on $width dp',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, width < 500 ? 760 : 1120);
        addTearDown(t.view.reset);
        final db = (await t.runAsync(
          () => memory.databaseFactoryMemory.openDatabase('cast-$width'),
        ))!;
        addTearDown(db.close);
        final dream = DreamFixture();
        final library = AnimeLibrary(
          db,
          api: _Movies(),
          dream: dream,
          player: _Player(),
        );
        await t.pumpWidget(
          MaterialApp(
            theme: dreamTheme(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: AnimeScreen(library, const SizedBox()),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Dream Cast'));
        await t.pumpAndSettle();
        expect(find.text('Каталог Dream Cast'), findsOneWidget);
        final more = find.textContaining('Показать ещё');
        await t.ensureVisible(more);
        await t.tap(more);
        await t.pumpAndSettle();
        expect(dream.forms.last['pageNumber'], '2');
        expect(find.text('Пример 36'), findsOneWidget);
        final schedule = find.text('Расписание');
        await t.ensureVisible(schedule);
        await t.tap(schedule);
        await t.pumpAndSettle();
        await t.tap(find.text('Пн'));
        await t.pumpAndSettle();
        expect(find.text('Понедельник'), findsOneWidget);
        expect(find.text('Сериал'), findsOneWidget);
        await t.enterText(
          find.byType(TextField),
          'https://dreamerscast.com/home/release/34-demo',
        );
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
        expect(find.text('Вышло серий · 2 из 12'), findsOneWidget);
        expect(find.text('Смотреть · Серия 1'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
