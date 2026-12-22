import 'dart:convert';
import 'dart:typed_data';

import 'package:dreamlib/anime_models.dart';
import 'package:dreamlib/dream_cast.dart';
import 'package:dreamlib/online.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

String master(int i) =>
    'https://play.dreamerscast.com/hls/demo/series-$i,720,aac,.mp4.urlset/master.m3u8?temporary=yes';

String dreamFixture({int published = 2, List<String>? urls, int id = 34}) {
  final list = urls ?? List.generate(published, (i) => master(i + 1));
  final encoded = base64Encode(utf8.encode(list.join('||||')));
  return '''
    <meta property="og:site_name" content="Dream Cast">
    <meta property="og:url" content="http://dreamerscast.com/home/release/$id-demo">
    <meta property="og:image" content="http://cache.dreamerscast.com/releases/$id/poster.jpg">
    <div class="rating-age">12+</div>
    <div class="postInfo">
      <div class="postItem"><h3>Пример &amp; &#x42F; / Demo</h3></div>
      <div class="postItem"><span>Год:</span><a>2025</a></div>
      <div class="postItem"><span>Студия:</span><a>Studio</a></div>
      <div class="postItem"><span>Эпизодов:</span><span>$published из 12</span></div>
      <div class="postItem"><span>Жанр:</span><a>Драма</a>, <a>Экшен</a></div>
      <div class="postItem"><span>Озвучивание:</span><a>Имя</a>, <a>Голос</a></div>
      <div class="postDesc"><p>Первый.</p><p>Второй.</p></div>
    </div>
    <script>
      function vlc() {
        let list = atob("$encoded").split('||||');
        let vars = pjs.api("vars");
        location.href = 'ksplayer://open?url=' + list[vars.vlc];
      }
    </script>''';
}

Map<String, Object> card(int id) => {
  'id': id,
  'url': '/home/release/$id-demo',
  'russian': 'Пример $id',
  'original': 'Sample $id',
  'image': '//cache.dreamerscast.com/releases/$id/image.webp',
  'dateissue': '2025',
  'type': 'TV',
  'series': 2,
  'currentSeries': 12,
};

const timetable = '''
<meta property="og:site_name" content="Dream Cast">
<div class="timetable"><h4>Понедельник</h4></div>
<div class="poster">
  <a href="/home/release/34-demo">
    <div class="poster-img" style="background:url('//cache.dreamerscast.com/releases/34/test.webp')"></div>
    <span class="s-title-russian">Сериал</span>
    <span class="s-title-original">Demo</span>
    <div class="poster_info"><div class="s-item"><b>Эпизодов: </b></div><span>2 из 12</span></div>
  </a>
</div>
<div class="timetable"><h4>Среда</h4></div>
<div class="poster"><a href="//wrong.test/home/release/8-abc"><span class="s-title-original">Bad</span></a></div>
<div class="timetable"><h4>Воскресенье</h4></div>
<div class="poster"><a href="/home/release/11-other"><span class="s-title-original">Название</span></a></div>
''';

class DreamFixture extends DreamCast {
  final String? body;
  final requests = <String>[];
  final forms = <Map<String, String>>[];
  DreamFixture([this.body]);

  @override
  Future<String> request(String path, {Map<String, String>? form}) async {
    requests.add(path);
    if (form != null) forms.add(form);
    if (body != null) return body!;
    if (path == '/home/schedule') return timetable;
    if (path == '/') {
      final next = form?['pageNumber'] == '2';
      return jsonEncode({
        'count': 17,
        'releases': next
            ? [card(36)]
            : [
                card(34),
                card(34),
                card(35),
                card(42)..['url'] = 'https://evil.test/home/release/42-demo',
              ],
      });
    }
    return dreamFixture(id: int.parse(path.split('/').last.split('-').first));
  }

  @override
  Future<Uint8List?> cover(AnimeSummary info) async => null;
}

void main() {
  test('Dream Cast canonical links, catalog and schedule', () {
    AnimeLink? parse(String s) => AnimeLink.match(Uri.parse(s));
    expect(parse('https://dreamerscast.com/')!.catalog, isTrue);
    expect(parse('https://dreamerscast.com/home/schedule/')!.schedule, isTrue);
    final link = parse(
      'https://www.dreamerscast.com/home/release/34-demo/?t=5',
    )!;
    expect(link.source, AnimeSource.dreamCast);
    expect(
      link.page.toString(),
      'https://dreamerscast.com/home/release/34-demo',
    );
    for (final s in [
      'https://dreamerscast.com.evil.test/',
      'http://dreamerscast.com/',
      'https://u@dreamerscast.com/',
      'https://dreamerscast.com:8000/',
      'https://dreamerscast.com/home/release/0-demo',
      'https://dreamerscast.com/home/release/13-x%2Fy',
      'https://dreamerscast.com/home/release/34-',
      'https://dreamerscast.com/home/release/42-title/other',
    ]) {
      expect(parse(s), isNull, reason: s);
    }
  });

  test(
    'Search uses paginated form and validates source and poster IDs',
    () async {
      final api = DreamFixture();
      final list = await api.search('  Пример ');
      expect(api.forms.single, {
        'search': 'Пример',
        'pageSize': '16',
        'pageNumber': '1',
      });
      expect(list.items.map((e) => e.key), ['dc:34', 'dc:35']);
      expect(list.items.first.poster?.scheme, 'https');
      expect(list.items.first.published, 2);
      expect(list.items.first.planned, 12);
      expect(list.hasMore, isTrue);
      expect((await api.search('Пример', page: 2)).hasMore, isFalse);
      await expectLater(api.search('', page: 0), throwsFormatException);
      await expectLater(api.search('a' * 151), throwsFormatException);
      expect(api.requests, ['/', '/']);
      for (final url in [
        '//wrong.test/releases/34/pic.jpg',
        '//cache.dreamerscast.com/releases/40/pic.jpg',
        'http://cache.dreamerscast.com/releases/34/../release.jpg',
      ]) {
        expect(dreamPoster(34, url), isNull);
      }
      await expectLater(
        DreamFixture('{"count":1,"releases":[]}').search(''),
        throwsFormatException,
      );
      expect(
        (await DreamFixture('{"count":0,"releases":[]}').search('x')).items,
        isEmpty,
      );
    },
  );

  test('Schedule associates valid posters with calendar weekdays', () async {
    final data = await DreamFixture().schedule();
    expect(data.keys, [1, 3, 7]);
    expect(data[1]!.single.title, 'Сериал');
    expect(data[1]!.single.published, 2);
    expect(data[1]!.single.poster?.path, '/releases/34/test.webp');
    expect(data[3], isEmpty);
    expect(data[7]!.single.title, 'Название');
  });

  test(
    'Published order, master playlists, captions and cache roundtrip',
    () async {
      final data = await DreamFixture().release('34-demo');
      expect(data.info.title, 'Пример & Я');
      expect(data.info.year, '2025');
      expect(data.info.age, '12+');
      expect(data.info.english, 'Demo');
      expect(data.studio, 'Studio');
      expect(data.dubbers, 'Имя, Голос');
      expect(data.genres, ['Драма', 'Экшен']);
      expect(data.description, 'Первый.\n\nВторой.');
      expect(data.total, 12);
      expect(data.ongoing, isTrue);
      expect(data.episodes.map((e) => e.id), ['ep-1', 'ep-2']);
      expect(data.episodes.last.streams[0].toString(), master(2));
      expect(data.episodes.first.page, data.info.page);
      final cached = data.toMap();
      expect(jsonEncode(cached), isNot(contains('m3u8')));
      final read = AnimeRelease.fromMap(
        cached,
        expected: 'dc:34',
        cached: true,
      );
      expect(read.episodes.last.streams, isEmpty);
      expect(read.info.poster, data.info.poster);
      expect(read.episodes.last.page, data.info.page);
      expect(read.dubbers, data.dubbers);
      expect(
        () => AnimeRelease.fromMap(cached, expected: '34', cached: true),
        throwsFormatException,
      );
      (cached['episodes'] as List)[0]['ordinal'] = 3;
      expect(
        () => AnimeRelease.fromMap(cached, cached: true),
        throwsFormatException,
      );
    },
  );

  test('A short season keeps its available episodes playable', () async {
    for (final urls in [
      [master(1)],
      [master(1), ''],
    ]) {
      final data = await DreamFixture(dreamFixture(urls: urls))
          .release('34-demo');
      expect(data.episodes.single.streams[0].toString(), master(1));
      expect(data.awaitingEpisodes, isTrue);
      expect(data.total, 12);
    }
  });
  test(
    'Incorrect or missing playlist preserves metadata without shifting indices',
    () async {
      for (final payload in [
        dreamFixture(urls: ['', master(2)]),
        dreamFixture(urls: [master(1), master(2), master(3)]),
        dreamFixture(urls: [master(1), master(1)]),
        dreamFixture().replaceAll('ksplayer://open', 'other'),
        dreamFixture().replaceAll('function vlc', 'function other'),
        dreamFixture().replaceAll(RegExp('atob\\("[^"]+"\\)'), 'atob("A")'),
        for (final url in [
          'http://play.dreamerscast.com/hls/a/b/master.m3u8',
          'https://play.dreamerscast.com.evil.test/hls/a/b/master.m3u8',
          'https://u@play.dreamerscast.com/hls/a/b/master.m3u8',
          'https://play.dreamerscast.com:8000/hls/a/b/master.m3u8',
          'https://play.dreamerscast.com/hls/a/b/media.m3u8',
          'https://play.dreamerscast.com/hls/a/b/master.m3u8#unsafe',
        ])
          dreamFixture(urls: [url, master(2)]),
      ]) {
        final data = await DreamFixture(payload).release('34-demo');
        expect(data.episodes.length, 2);
        expect(data.episodes.every((e) => e.streams.isEmpty), isTrue);
      }
      await expectLater(
        DreamFixture(dreamFixture(id: 35)).release('34-demo'),
        throwsFormatException,
      );
      await expectLater(
        DreamFixture().release('34-../x'),
        throwsFormatException,
      );
      await expectLater(
        DreamFixture('<html>no catalogue</html>').release('34-demo'),
        throwsFormatException,
      );
      expect(
        (await DreamFixture(dreamFixture(published: 0)).release('34-demo'))
            .episodes,
        isEmpty,
      );
    },
  );

  if (const bool.fromEnvironment('LIVE_DREAMCAST')) {
    const api = DreamCast();
    test('Live Dream Cast catalog, search and weekly schedule', () async {
      final first = await api.search('');
      final second = await api.search('', page: 2);
      expect(first.items, isNotEmpty);
      expect(second.items.first.id, isNot(first.items.first.id));
      final hits = await api.search('электричества');
      expect(hits.items.any((e) => e.id == 587), isTrue);
      final days = await api.schedule();
      expect(days.keys.length, 7);
      expect(days.values.expand((e) => e).any((e) => e.poster != null), isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));
    test('Live Dream Cast release, cover, video and audio manifests', () async {
      final data = await api.release('587-nijuuseiki-denki-mokuroku');
      expect(data.episodes.length, 13);
      expect(data.description, isNotEmpty);
      expect(data.genres, isNotEmpty);
      expect(data.episodes.every((e) => e.streams.containsKey(0)), isTrue);
      expect((await api.cover(data.info))?.length, greaterThan(100));
      final client = http.Client();
      addTearDown(client.close);
      final master = utf8.decode(
        await readPublic(
          client,
          data.episodes.first.streams[0]!,
          'https://dreamerscast.com',
          limit: 256 * 1024,
        ),
      );
      expect(master.startsWith('#EXTM3U'), isTrue);
      expect(master.contains('#EXT-X-STREAM-INF:'), isTrue);
      expect(master.contains('TYPE=AUDIO'), isTrue);
      final audio = RegExp(r'#EXT-X-MEDIA:TYPE=AUDIO[^\n]*URI="([^"]+)"')
          .firstMatch(master)
          ?.group(1);
      final video = const LineSplitter()
          .convert(master)
          .firstWhere((s) => s.isNotEmpty && !s.startsWith('#'));
      expect(audio, isNotNull);
      for (final path in [video, audio!]) {
        final url = data.episodes.first.streams[0]!.resolve(path);
        expect(url.origin, 'https://play.dreamerscast.com');
        expect(url.userInfo, isEmpty);
        expect(url.path.endsWith('.m3u8'), isTrue);
        final playlist = utf8.decode(
          await readPublic(
            client,
            url,
            'https://dreamerscast.com',
            limit: 1024 * 1024,
          ),
        );
        expect(playlist.startsWith('#EXTM3U'), isTrue);
        expect(playlist.contains('#EXTINF:'), isTrue);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
