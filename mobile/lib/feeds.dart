import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

const exampleSeries =
    'https://www.webtoons.com/en/tiptoon/webtoon-now/list?title_no=2025';

class Episode {
  final String id, title;
  final Uri url;
  final bool fresh;
  const Episode(this.id, this.title, this.url, {this.fresh = false});
  Map<String, Object> toMap() => {
    'id': id,
    'title': title,
    'url': url.toString(),
    'fresh': fresh,
  };
  factory Episode.fromMap(Map data) => Episode(
    data['id'],
    data['title'],
    Uri.parse(data['url']),
    fresh: data['fresh'],
  );
}

class Feed {
  final String title;
  final List<Episode> episodes;
  final DateTime checked;
  const Feed(this.title, this.episodes, this.checked);
  Map<String, Object> toMap() => {
    'title': title,
    'episodes': episodes.map((e) => e.toMap()).toList(),
    'checked': checked.millisecondsSinceEpoch,
  };
  factory Feed.fromMap(Map data) => Feed(data['title'], [
    for (final row in data['episodes']) Episode.fromMap(row),
  ], DateTime.fromMillisecondsSinceEpoch(data['checked']));
  int get fresh => episodes.where((e) => e.fresh).length;

  // RSS may include only recent entries. Keep older chapters and read flags.
  Feed merge(Feed? previous) {
    final known = {for (final e in previous?.episodes ?? <Episode>[]) e.id: e};
    return Feed(title, [
      for (final e in episodes)
        Episode(
          e.id,
          e.title,
          e.url,
          fresh: known.remove(e.id)?.fresh ?? (previous != null),
        ),
      ...known.values,
    ], checked);
  }

  Feed markRead(String? id) => Feed(title, [
    for (final e in episodes)
      if (id == null || e.id == id) Episode(e.id, e.title, e.url) else e,
  ], checked);
}

abstract interface class SeriesSource {
  Uri get series;
  String get key;
  Future<Feed> fetch();
}

class Webtoon implements SeriesSource {
  final String path, number;
  Webtoon._(this.path, this.number);
  static bool trusted(Uri url) =>
      url.scheme == 'https' &&
      url.port == 443 &&
      url.userInfo.isEmpty &&
      const {
        'www.webtoons.com',
        'webtoons.com',
        'm.webtoons.com',
        'us.webtoons.com',
      }.contains(url.host);

  static Webtoon? match(Uri url) {
    if (!trusted(url)) return null;
    final path = RegExp(
      r'^/([a-z]{2}/[a-z0-9-]{1,80}/[a-z0-9-]{1,160})/(?:list|rss|(?:[^/]+/)?viewer)/?$',
    ).firstMatch(url.path);
    final number = url.queryParameters['title_no'] ?? '';
    if (path == null || !RegExp(r'^\d{1,12}$').hasMatch(number)) return null;
    return Webtoon._(path[1]!, number);
  }

  @override
  String get key =>
      'webtoon:${path.split('/').first}:${path.contains('/canvas/') ? 'canvas' : 'original'}:$number';
  @override
  Uri get series =>
      Uri.https('www.webtoons.com', '/$path/list', {'title_no': number});
  Uri get rss => series.replace(path: '/$path/rss');

  @override
  Future<Feed> fetch() async {
    final endpoint = kIsWeb
        ? Uri.base.resolve('/feeds${rss.path}?${rss.query}')
        : rss;
    final client = http.Client();
    try {
      return await _download(
        client,
        endpoint,
      ).timeout(const Duration(seconds: 16));
    } finally {
      client.close();
    }
  }

  Future<Feed> _download(http.Client client, Uri endpoint) async {
    final response = await client.send(
      http.Request('GET', endpoint)..followRedirects = false,
    );
    if (response.statusCode == 429) {
      throw const FormatException(
        'WEBTOON ограничил запросы. Повторите позже.',
      );
    }
    if (response.statusCode != 200) {
      throw const FormatException('Лента недоступна. Проверьте адрес серии.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in response.stream) {
      if (bytes.length + part.length > 1048576) {
        throw const FormatException('Лента слишком большая');
      }
      bytes.add(part);
    }
    return parse(utf8.decode(bytes.takeBytes()));
  }

  Feed parse(String xml) {
    const invalid = FormatException('Не удалось проверить список выпусков');
    if (xml.contains('<!DOCTYPE') || xml.contains('<!ENTITY')) throw invalid;
    final root = XmlDocument.parse(xml).rootElement;
    final channel = root.getElement('channel');
    if (root.name.local != 'rss' || channel == null) throw invalid;
    final name = channel.getElement('title')?.innerText.trim() ?? '';
    final home = Uri.tryParse(
      channel.getElement('link')?.innerText.trim() ?? '',
    );
    if (name.isEmpty || home == null || match(home)?.key != key) throw invalid;
    final episodes = <String, Episode>{};
    for (final node in channel.findElements('item')) {
      final title = node.getElement('title')?.innerText.trim() ?? '';
      final link = Uri.tryParse(
        node.getElement('link')?.innerText.trim() ?? '',
      );
      final id = link?.queryParameters['episode_no'] ?? '';
      if (title.isEmpty ||
          link == null ||
          match(link)?.key != key ||
          !link.path.endsWith('/viewer') ||
          !RegExp(r'^\d+$').hasMatch(id)) {
        throw invalid;
      }
      episodes[id] = Episode(id, title, link);
    }
    if (episodes.isEmpty) throw invalid;
    return Feed(name, episodes.values.toList(), DateTime.now());
  }
}
