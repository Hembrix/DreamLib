import 'package:dreamlib/anilibria.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> exampleEpisode(int number) => {
  'id': 'a383b537-d2da-4a24-af53-${number.toString().padLeft(12, '0')}',
  'ordinal': number,
  'name': 'Эпизод $number',
  'duration': 1440,
  'release_id': 34,
  'hls_480':
      'https://cache.libria.fun/videos/34/$number/480/test.m3u8?temporary=yes',
  'hls_720': 'https://cache.libria.fun/videos/34/$number/720/test.m3u8',
  'opening': {'start': 65, 'stop': 155},
  'ending': {'start': 1340, 'stop': 1430},
};
Map<String, dynamic> exampleAnime() => {
  'id': 34,
  'alias': 'my-demo',
  'name': {'main': 'Пример', 'english': 'Demo'},
  'is_blocked_by_geo': false,
  'is_blocked_by_copyrights': false,
  'year': 2024,
  'genres': [
    {'name': 'Драма'},
  ],
  'poster': {'src': '/storage/releases/posters/34/cover.jpg'},
  'episodes_total': 12,
  'is_ongoing': true,
  'episodes': [exampleEpisode(2), exampleEpisode(1)],
};

class SampleApi extends AniLibria {
  final List<String> paths = [];
  @override
  Future<Object?> request(String path, [Map<String, String>? query]) async {
    paths.add(path);
    if (path.contains('episodes/')) return exampleEpisode(1);
    if (path.contains('search/')) return [exampleAnime(), exampleAnime()];
    return exampleAnime();
  }
}

void main() {
  test(
    'Recognizes current and legacy links without forwarding arbitrary URLs',
    () {
      for (final address in [
        'https://aniliberty.top/anime/releases/my-demo?foo=1',
        'https://www.anilibria.tv/release/my-demo.html',
        'https://anilibria.top/anime/releases/my-demo/',
      ]) {
        expect(AnimeLink.match(Uri.parse(address))!.value, 'my-demo');
      }
      for (final address in [
        'https://aniliberty.top.evil.test/anime/releases/demo',
        'https://aniliberty.top/anime/releases/%ff',
        'https://dreamerscast.com/home/release/%c0',
        'https://aniliberty.top/anime/releases/a%2Fb',
        'https://name@aniliberty.top/anime/releases/demo',
        'http://aniliberty.top/anime/releases/demo',
        'https://aniliberty.top:8443/anime/releases/demo',
        'https://aniliberty.top/anime/video/episode/123',
      ]) {
        expect(AnimeLink.match(Uri.parse(address)), isNull);
      }
    },
  );
  test(
    'Resolve a direct episode, check identity and order, deduplicate results',
    () async {
      final api = SampleApi();
      final id = exampleEpisode(1)['id'];
      final data = await api.resolve(
        AnimeLink.match(
          Uri.parse('https://aniliberty.top/anime/video/episode/$id'),
        )!,
      );
      expect(api.paths, ['anime/releases/episodes/$id', 'anime/releases/34']);
      expect(data.episodes.first.id, id);
      expect(data.episodes.first.streams.keys, [480, 720]);
      expect(data.episodes.first.opening!.end, 155);
      expect(data.episodes.first.ending!.start, 1340);
      expect((await api.search('Пример')).length, 1);
      expect(
        () => AnimeRelease.fromMap(exampleAnime(), expected: 'other'),
        throwsFormatException,
      );
      final mismatch = exampleAnime();
      mismatch['episodes'][1]['release_id'] = 20;
      expect(() => AnimeRelease.fromMap(mismatch), throwsFormatException);
      final duplicate = exampleAnime()
        ..['episodes'] = [exampleEpisode(2), exampleEpisode(2)];
      expect(() => AnimeRelease.fromMap(duplicate), throwsFormatException);
    },
  );
  test(
    'A planned episode with a future publication date is not playable yet',
    () {
      final row = exampleAnime();
      row['is_ongoing'] = false;
      row['episodes'][0]['published_at'] = '2999-01-01T10:00:00+03:00';
      row['episodes'][1]['published_at'] = '2001-01-01T00:00:00Z';
      final item = AnimeRelease.fromMap(row);
      expect(item.episodes.single.ordinal, 1);
      expect(item.episodes.single.streams, isNotEmpty);
      expect(item.total, 12);
      expect(item.awaitingEpisodes, isTrue);
      expect(
        AnimeRelease.fromMap(
          item.toMap(),
          cached: true,
        ).episodes.single.ordinal,
        1,
      );
    },
  );
  test('Cache keeps metadata and strictly omits transient CDN streams', () {
    final data = AnimeRelease.fromMap(exampleAnime());
    expect(data.toMap().toString(), isNot(contains('m3u8')));
    final cached = AnimeRelease.fromMap(data.toMap(), cached: true);
    expect(cached.episodes.last.streams, isEmpty);
    expect(cached.info.year, '2024');
    expect(cached.info.poster!.host, 'aniliberty.top');
    expect(cached.episodes.first.label, 'Серия 1');
    expect(cached.episodes.last.opening!.start, 65);
    expect(
      data.episodes.last.playback(34)['streams'].toString(),
      contains('m3u8'),
    );
  });
  test('Do not play blocked, unexpected or insecure stream URLs', () {
    for (final field in ['is_blocked_by_geo', 'is_blocked_by_copyrights']) {
      final row = exampleAnime()..[field] = true;
      expect(AnimeRelease.fromMap(row).episodes.first.streams, isEmpty);
      row.remove(field);
      expect(AnimeRelease.fromMap(row).episodes.first.streams, isEmpty);
    }
    final row = exampleEpisode(1)
      ..['hls_480'] = 'http://cache.libria.fun/x.m3u8'
      ..['hls_720'] = 'https://cache.libria.fun.untrusted.example/x.m3u8'
      ..['hls_1080'] = 'https://example.net@libria.fun/a.m3u8'
      ..['opening'] = {'start': -10, 'stop': 0};
    final episode = AnimeEpisode.fromMap(row, 34, playable: true);
    expect(episode.streams, isEmpty);
    expect(episode.opening, isNull);
  });
  if (const bool.fromEnvironment('LIVE_ANIME')) {
    test('AniLibria search, posters, releases and direct episode', () async {
      const api = AniLibria();
      expect(await api.search('sakurasou'), isNotEmpty);
      expect(await api.search(''), isNotEmpty);
      final data = await api.release('sakurasou-no-pet-na-kanojo');
      expect(data.total, 24);
      expect(data.episodes, isNotEmpty);
      expect(data.episodes.length, lessThanOrEqualTo(data.total!));
      expect((await api.cover(data.info))?.length, greaterThan(100));
      final single = await api.resolve(
        AnimeLink.match(data.episodes.first.page)!,
      );
      expect(single.info.id, data.info.id);
      if (!single.blocked) expect(single.episodes.first.streams, isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
