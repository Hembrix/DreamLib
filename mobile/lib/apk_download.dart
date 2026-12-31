import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'github_releases.dart';

const _android = MethodChannel('app.dreamlib/app');

Future<Directory> _cache() async {
  final path = await _android.invokeMethod<String>('updateDirectory');
  if (path == null || path.isEmpty) throw const FileSystemException();
  return Directory(path);
}

Future<String?> _install(AppRelease release) => _android.invokeMethod<String>(
  'installUpdate',
  {'version': release.version.toString(), 'bytes': release.bytes},
);

enum ApkPhase {
  idle,
  downloading,
  paused,
  verifying,
  ready,
  installing,
  installed,
  discarding,
}

/// A single in-app transfer shared by the updates feed and its settings.
/// There is no remote URL or path argument to the Android installer.
class ApkDownload extends ChangeNotifier {
  final Future<Directory> Function() directory;
  final Future<String?> Function(AppRelease) install;
  final http.Client Function() client;
  ApkDownload({
    this.directory = _cache,
    this.install = _install,
    this.client = http.Client.new,
  });

  final _ownedFile = RegExp(
    r'^DreamLib-\d{1,5}\.\d{1,5}\.\d{1,5}\.apk(?:\.part)?$',
  );
  static const _timeout = Duration(seconds: 30);
  static const _invalid = FormatException(
    'APK не прошёл проверку. Скачайте его заново.',
  );
  static const _mirrors = {
    'release-assets.githubusercontent.com',
    'objects.githubusercontent.com',
    'github-releases.githubusercontent.com',
  };
  AppRelease? _target;
  http.Client? _connection;
  bool _pause = false, _closed = false;
  int _revision = 0;
  ApkPhase phase = ApkPhase.idle;
  int received = 0;
  String? message;
  bool get busy =>
      phase == ApkPhase.downloading ||
      phase == ApkPhase.discarding ||
      phase == ApkPhase.verifying ||
      phase == ApkPhase.installing;

  void _emit() {
    if (!_closed) notifyListeners();
  }

  static File _file(Directory root, AppRelease release) =>
      File.fromUri(root.uri.resolve('DreamLib-${release.version}.apk'));

  /// Restore a paused download after process death. Never launch an
  /// installer merely because a file was found on startup.
  Future<void> bind(AppRelease? release) async {
    if (_closed || busy) return;
    if (release?.apk == null) release = null;
    final old = _target;
    if (_revision > 0 &&
        old?.apk == release?.apk &&
        old?.bytes == release?.bytes &&
        old?.digest == release?.digest) {
      return;
    }
    final revision = ++_revision;
    _target = release;
    phase = ApkPhase.idle;
    message = null;
    received = 0;
    try {
      final root = await directory();
      if (_closed || revision != _revision || !await root.exists()) return;
      final file = release == null ? null : _file(root, release);
      await for (final entry in root.list(followLinks: false)) {
        if (_closed || revision != _revision) return;
        if (entry is! File ||
            !_ownedFile.hasMatch(entry.uri.pathSegments.last)) {
          continue;
        }
        if (file != null) {
          final keep = file.uri.pathSegments.last;
          final name = entry.uri.pathSegments.last;
          if (name == keep || name == '$keep.part') continue;
        }
        try {
          await entry.delete();
        } on FileSystemException {
          // A stale cache file must never prevent an update.
        }
      }
      if (file == null || release == null) return;
      final part = File('${file.path}.part');
      final complete =
          await file.exists() && await file.length() == release.bytes;
      final length = complete
          ? release.bytes!
          : (await part.exists() ? await part.length() : 0);
      if (_closed || revision != _revision) return;
      if (length > 0 && length <= release.bytes!) {
        received = length;
        phase = complete ? ApkPhase.ready : ApkPhase.paused;
      }
    } catch (_) {
      // The settings screen can still show the release without a cache.
    } finally {
      if (revision == _revision) _emit();
    }
  }

  void pause() {
    if (phase != ApkPhase.downloading) return;
    _pause = true;
    _connection?.close();
  }

  Future<void> discard() async {
    final target = _target;
    if (_closed || target == null || busy) return;
    final before = phase;
    ++_revision;
    phase = ApkPhase.discarding;
    _emit();
    try {
      final file = _file(await directory(), target);
      for (final entry in [file, File('${file.path}.part')]) {
        if (await entry.exists()) await entry.delete();
      }
      phase = ApkPhase.idle;
      received = 0;
      message = null;
    } catch (_) {
      phase = before;
      message = 'Не удалось очистить файл обновления.';
    } finally {
      _emit();
    }
  }

  void _checkPause() {
    if (_pause || _closed) throw const _Paused();
  }

  /// Follow only the single-repository HTTPS URL constructed by AppRelease
  /// and GitHub's release asset hosts. Signed redirect URLs stay in memory.
  Future<http.StreamedResponse> _request(
    http.Client connection,
    AppRelease release,
    int offset,
  ) async {
    var url = release.apk!;
    for (var hop = 0; hop <= 4; hop++) {
      _checkPause();
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers.addAll({
          'User-Agent': 'DreamLib-Android',
          'Accept': 'application/octet-stream',
          'Accept-Encoding': 'identity',
          if (offset > 0) 'Range': 'bytes=$offset-',
        });
      final response = await connection.send(request).timeout(_timeout);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      await response.stream.listen(null).cancel();
      final target = response.headers['location'];
      if (target == null || target.length > 8192) throw _invalid;
      url = url.resolve(target);
      if (url.scheme != 'https' ||
          url.port != 443 ||
          url.hasFragment ||
          url.userInfo.isNotEmpty ||
          !_mirrors.contains(url.host)) {
        throw _invalid;
      }
    }
    throw _invalid;
  }

  Future<void> _receive(File part, AppRelease release) async {
    final total = release.bytes!;
    received = await part.exists() ? await part.length() : 0;
    if (received > total) {
      await part.delete();
      received = 0;
    }
    if (received == total) return;
    _checkPause();
    final connection = _connection = client();
    try {
      var response = await _request(connection, release, received);
      if (received != 0 && response.statusCode == 416) {
        await response.stream.listen(null).cancel();
        response = await _request(connection, release, 0);
        received = 0;
      }
      if (response.statusCode == 200) {
        // The server may not support resuming. Never append a full response.
        received = 0;
      } else if (response.statusCode == 206) {
        if (response.headers['content-range'] !=
            'bytes $received-${total - 1}/$total') {
          throw _invalid;
        }
      } else {
        throw const HttpException('GitHub не вернул файл');
      }
      final type = response.headers['content-type']
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (type?.startsWith('text/') == true ||
          type == 'application/json' ||
          (response.contentLength != null &&
              response.contentLength != total - received)) {
        throw _invalid;
      }
      _checkPause();
      final sink = await part.open(
        mode: received > 0 ? FileMode.append : FileMode.write,
      );
      try {
        final watch = Stopwatch()..start();
        await for (final bytes in response.stream.timeout(_timeout)) {
          _checkPause();
          if (received + bytes.length > total) throw _invalid;
          await sink.writeFrom(bytes);
          received += bytes.length;
          if (watch.elapsedMilliseconds >= 120 || received == total) {
            _emit();
            watch.reset();
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received != total) throw const HttpException('Загрузка прервалась');
    } finally {
      connection.close();
      _connection = null;
    }
  }

  Future<void> start(AppRelease release) async {
    if (_closed || busy || release.apk == null) return;
    ++_revision;
    if (_target?.apk != release.apk) received = 0;
    _target = release;
    _pause = false;
    message = null;
    phase = ApkPhase.downloading;
    _emit();
    File? file, part;
    try {
      final root = await directory();
      await root.create(recursive: true);
      file = _file(root, release);
      part = File('${file.path}.part');
      if (await file.exists() && await file.length() != release.bytes) {
        await file.delete();
      }
      final cached = await file.exists();
      if (!cached) await _receive(part, release);
      _checkPause();
      phase = ApkPhase.verifying;
      received = release.bytes!;
      _emit();
      final input = cached ? file : part;
      if (await input.length() != release.bytes) throw _invalid;
      if (release.digest != null) {
        final hash = await sha256.bind(input.openRead()).first;
        if ('sha256:$hash' != release.digest) throw _invalid;
      }
      _checkPause();
      if (!cached) await part.rename(file.path);
      if (_closed) return;
      phase = ApkPhase.installing;
      _emit();
      final result = await install(release);
      switch (result) {
        case 'installed':
          phase = ApkPhase.installed;
          await _remove(file);
        case 'invalid':
          throw _invalid;
        default:
          phase = ApkPhase.ready;
          message = switch (result) {
            'permission' => 'Разрешите установку из DreamLib в настройках Android и повторите.',
            'cancelled' => 'Установка отменена. APK сохранён.',
            'background' => 'APK готов. Подтвердите установку в Android.',
            'signature' => 'Подпись APK отличается от установленного приложения. Обновление заблокировано.',
            'version' =>
              'Версия или номер сборки APK не подходит для обновления.',
            'storage' => 'Для установки освободите место на устройстве.',
            'blocked' => 'Android не разрешил установку этого обновления.',
            _ => 'Не удалось запустить установку. Повторите попытку.',
          };
          if (result == 'signature' || result == 'version') {
            await _remove(file);
            received = 0;
            phase = ApkPhase.idle;
          }
      }
    } on FormatException {
      await _remove(file);
      await _remove(part);
      received = 0;
      phase = ApkPhase.idle;
      message = _invalid.message;
    } catch (error) {
      if (phase == ApkPhase.installing) {
        phase = ApkPhase.ready;
        message = 'Не удалось открыть установщик Android. APK сохранён.';
      } else {
        phase = received > 0 ? ApkPhase.paused : ApkPhase.idle;
        if (!_pause && !_closed) {
          message = error is FileSystemException
              ? 'Не удалось сохранить APK. Проверьте свободное место.'
              : 'Загрузка прервалась. Проверьте соединение и повторите.';
        }
      }
    } finally {
      _emit();
    }
  }

  static Future<void> _remove(File? file) async {
    try {
      if (file != null && await file.exists()) await file.delete();
    } on FileSystemException {
      // A later cache cleanup will retry.
    }
  }

  @override
  void dispose() {
    _closed = true;
    _connection?.close();
    super.dispose();
  }
}

class _Paused implements Exception {
  const _Paused();
}
