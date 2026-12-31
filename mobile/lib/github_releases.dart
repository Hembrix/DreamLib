import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';

const _project = 'Hembrix/DreamLib';
const _invalid = FormatException('Не удалось проверить данные выпуска');
final _tagPattern = RegExp(r'^v?(\d{1,5}\.\d{1,5}\.\d{1,5})$');
final _sha256 = RegExp(r'^sha256:[0-9a-fA-F]{64}$');

class AppRelease {
  final String tag;
  final Version version;
  final String? file;
  final int? bytes;
  final String? digest;
  final String notes;

  AppRelease._(
    this.tag,
    this.version,
    this.file,
    this.bytes, [
    this.digest,
    this.notes = '',
  ]);

  static String _notes(Object? value) {
    if (value is! String) return '';
    final plain = value
        .replaceAll('\r', '')
        .trim()
        .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
        .replaceAll(RegExp(r'^[*-] ', multiLine: true), '• ');
    return plain.length <= 4000 ? plain : '${plain.substring(0, 4000)}…';
  }

  static const maxBytes = 512 * 1024 * 1024;
  static bool _validDigest(Object? value) =>
      value == null || value is String && _sha256.hasMatch(value);

  Uri get page => Uri.https('github.com', '/$_project/releases/tag/$tag');
  Uri? get apk => file == null
      ? null
      : Uri.https('github.com', '/$_project/releases/download/$tag/$file');

  static Version _parse(String tag) {
    final raw = _tagPattern.firstMatch(tag)?.group(1);
    if (raw == null) throw _invalid;
    final value = Version.parse(raw);
    if ('${value.major}.${value.minor}.${value.patch}' != raw) throw _invalid;
    return value;
  }

  static bool _universal(String name, Version version) => {
    'DreamLib-$version.apk',
    'DreamLib-v$version.apk',
    'DreamLib.apk',
    'app-release.apk',
  }.contains(name);

  // The download target is always derived locally, never taken from release
  // notes or a URL supplied by the server, preferences or an incoming intent.
  factory AppRelease.fromGitHub(Object? raw) {
    if (raw is! Map ||
        raw['draft'] != false ||
        raw['prerelease'] != false ||
        raw['tag_name'] is! String ||
        raw['assets'] is! List) {
      throw _invalid;
    }
    final tag = raw['tag_name'] as String;
    final version = _parse(tag);
    final notes = _notes(raw['body']);
    final entry = AppRelease._(tag, version, null, null, null, notes);
    if (raw['html_url'] != entry.page.toString()) throw _invalid;
    for (final asset in raw['assets'] as List) {
      if (asset is! Map || asset['state'] != 'uploaded') continue;
      final name = asset['name'],
          size = asset['size'],
          digest = asset['digest'];
      if (name is! String ||
          !_universal(name, version) ||
          size is! int ||
          size <= 0 ||
          size > maxBytes ||
          !_validDigest(digest)) {
        continue;
      }
      final candidate = AppRelease._(
        tag,
        version,
        name,
        size,
        (digest as String?)?.toLowerCase(),
        notes,
      );
      if (asset['browser_download_url'] == candidate.apk.toString()) {
        return candidate;
      }
    }
    // Keep reporting the new version while a universal APK is unavailable.
    return entry;
  }

  factory AppRelease.fromCache(Map data) {
    final tag = data['tag'] as String;
    final version = _parse(tag);
    final file = data['file'];
    final size = data['bytes'];
    final digest = data['digest'];
    final notes = _notes(data['notes']);
    if (file is String &&
        _universal(file, version) &&
        size is int &&
        size > 0 &&
        size <= maxBytes &&
        _validDigest(digest)) {
      return AppRelease._(
        tag,
        version,
        file,
        size,
        (digest as String?)?.toLowerCase(),
        notes,
      );
    }
    return AppRelease._(tag, version, null, null, null, notes);
  }

  factory AppRelease.fromReleasePage(String location) {
    final tag = location.split('/').last;
    final release = AppRelease._(tag, _parse(tag), null, null);
    if (location != release.page.toString()) throw _invalid;
    return release;
  }

  Map<String, Object> toMap() => {
    'tag': tag,
    'file': ?file,
    'bytes': ?bytes,
    'digest': ?digest,
    if (notes.isNotEmpty) 'notes': notes,
  };
}

class ReleaseCheck {
  final AppRelease? release;
  final String? etag;
  const ReleaseCheck(this.release, [this.etag]);
}

class GitHubReleases {
  static final latest = Uri.https(
    'api.github.com',
    '/repos/$_project/releases/latest',
  );
  static final page = Uri.https('github.com', '/$_project/releases');
  static const _limit = 512 * 1024;
  final http.Client Function() client;
  const GitHubReleases({this.client = http.Client.new});

  static bool validEtag(String? tag) =>
      tag != null &&
      tag.length <= 180 &&
      RegExp(r'^(?:W/)?"[a-zA-Z0-9._:-]+"$').hasMatch(tag);

  Future<ReleaseCheck> check({ReleaseCheck? previous}) async {
    final client = this.client();
    try {
      return await _read(client, previous).timeout(const Duration(seconds: 15));
    } finally {
      client.close();
    }
  }

  // GitHub's shared anonymous API quota can run out on a mobile network.
  // Only inspect the official latest-release redirect, never follow it or
  // infer an APK filename from a tag.
  Future<ReleaseCheck> _releasePage(
    http.Client client,
    ReleaseCheck? previous,
  ) async {
    final request =
        http.Request(
            'HEAD',
            Uri.https('github.com', '/$_project/releases/latest'),
          )
          ..followRedirects = false
          ..headers['User-Agent'] = 'DreamLib-Android';
    final response = await client.send(request);
    final location = response.headers['location'];
    if (!const {301, 302, 307, 308}.contains(response.statusCode) ||
        location == null) {
      throw _invalid;
    }
    final release = AppRelease.fromReleasePage(location);
    if (previous?.release?.tag == release.tag) return previous!;
    return ReleaseCheck(release);
  }

  Future<ReleaseCheck> _read(http.Client client, ReleaseCheck? previous) async {
    final condition = previous?.release != null && validEtag(previous?.etag);
    final req = http.Request('GET', latest)..followRedirects = false;
    req.headers.addAll({
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'DreamLib-Android',
      if (condition) 'If-None-Match': previous!.etag!,
    });
    final response = await client.send(req);
    if (response.statusCode == 304 && condition) return previous!;
    if (response.statusCode == 429 ||
        (response.statusCode == 403 &&
            response.headers['x-ratelimit-remaining'] == '0')) {
      await response.stream.listen(null).cancel();
      return _releasePage(client, previous);
    }
    if (response.statusCode == 404 && previous?.release == null) {
      return const ReleaseCheck(null);
    }
    if (response.statusCode != 200 || (response.contentLength ?? 0) > _limit) {
      throw _invalid;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in response.stream) {
      if (bytes.length + part.length > _limit) throw _invalid;
      bytes.add(part);
    }
    final body = jsonDecode(utf8.decode(bytes.takeBytes()));
    final etag = response.headers['etag'];
    return ReleaseCheck(
      AppRelease.fromGitHub(body),
      validEtag(etag) ? etag : null,
    );
  }
}
