import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dreamlib/apk_download.dart';
import 'package:dreamlib/github_releases.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _data = [80, 75, 3, 4, 1, 2, 3, 4];
const _cdn =
    'https://release-assets.githubusercontent.com/github-production-release-asset/demo?sig=temporary';

AppRelease _release({String? hash}) => AppRelease.fromCache({
  'tag': 'v0.9.0',
  'file': 'DreamLib.apk',
  'bytes': _data.length,
  'digest': hash ?? 'sha256:${sha256.convert(_data)}',
});

void main() {
  late Directory dir;
  late File part, apk;
  late List<http.Request> calls;
  late List<String> installed;
  late String answer;
  late http.Response Function(http.Request) reply;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('dreamlib-updater-');
    apk = File.fromUri(dir.uri.resolve('DreamLib-0.9.0.apk'));
    part = File('${apk.path}.part');
    calls = [];
    installed = [];
    answer = 'cancelled';
    reply = (request) => http.Response.bytes(_data, 200);
  });

  tearDown(() async {
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) await entity.delete();
    }
    await dir.delete();
  });

  ApkDownload setup({http.Client Function()? client}) {
    final flow = ApkDownload(
      directory: () async => dir,
      client:
          client ??
          () => MockClient((req) async {
            calls.add(req);
            return reply(req);
          }),
      install: (release) async {
        installed.add(release.tag);
        return answer;
      },
    );
    addTearDown(flow.dispose);
    return flow;
  }

  test('Only a trusted GitHub redirect is followed, cancellation reuses a verified APK', () async {
    reply = (req) => req.url.host == 'github.com'
        ? http.Response('', 302, headers: {'location': _cdn})
        : http.Response.bytes(_data, 200);
    final flow = setup();
    final release = _release();
    final first = flow.start(release);
    await flow.start(release);
    await first;
    expect(calls.map((r) => r.url), [release.apk, Uri.parse(_cdn)]);
    expect(
      calls.every(
        (r) => !r.followRedirects && !r.headers.containsKey('authorization'),
      ),
      isTrue,
    );
    expect(installed, ['v0.9.0']);
    expect(flow.phase, ApkPhase.ready);
    expect(await apk.readAsBytes(), _data);
    expect(await part.exists(), isFalse);
    final restarted = setup();
    await restarted.bind(release);
    expect(restarted.phase, ApkPhase.ready);
    expect(installed, hasLength(1));
    answer = 'installed';
    await restarted.start(release);
    expect(restarted.phase, ApkPhase.installed);
    expect(installed, hasLength(2));
    expect(calls, hasLength(2));
    expect(await apk.exists(), isFalse);
  });

  test('Pause and process restart resume at the exact byte, without fetching a second copy', () async {
    late ApkDownload flow;
    Stream<List<int>> data() async* {
      yield _data.take(3).toList();
      flow.pause();
      yield _data.skip(3).toList();
    }

    flow = setup(
      client: () => MockClient.streaming(
        (request, _) async =>
            http.StreamedResponse(data(), 200, contentLength: _data.length),
      ),
    );
    await flow.start(_release());
    expect(flow.phase, ApkPhase.paused);
    expect(await part.readAsBytes(), _data.take(3));
    expect(installed, isEmpty);
    final next = setup();
    await next.bind(_release());
    expect(next.phase, ApkPhase.paused);
    expect(next.received, 3);
    reply = (_) => http.Response.bytes(
      _data.skip(3).toList(),
      206,
      headers: {'content-range': 'bytes 3-7/8'},
    );
    await next.start(_release());
    expect(calls.single.headers['range'], 'bytes=3-');
    expect(await apk.readAsBytes(), _data);
    expect(installed, hasLength(1));
  });

  for (final refuse in [false, true]) {
    test('Range ignored or rejected ($refuse) restarts cleanly', () async {
      await part.writeAsBytes([1, 2, 3]);
      final flow = setup();
      reply = (request) => refuse && request.headers.containsKey('range')
          ? http.Response('', 416)
          : http.Response.bytes(_data, 200);
      await flow.start(_release());
      expect(calls.first.headers['range'], 'bytes=3-');
      if (refuse) expect(calls.last.headers['range'], isNull);
      expect(await apk.readAsBytes(), _data);
      expect(flow.received, _data.length);
      expect(installed, hasLength(1));
    });
  }

  test('Unexpected host, insecure scheme, oversize, wrong digest and bad ranges never reach Android', () async {
    final flow = setup();
    for (final response in [
      for (final location in [
        'https://release-assets.githubusercontent.com.other.example/x',
        'http://release-assets.githubusercontent.com/file',
        'https://name@objects.githubusercontent.com/x',
        'https://objects.githubusercontent.com:8443/x',
        'https://github.com/other/project/file.apk',
      ])
        http.Response('', 302, headers: {'location': location}),
      http.Response.bytes([..._data, 5], 200),
      http.Response.bytes(List.filled(_data.length, 0), 200),
      http.Response.bytes(_data, 200, headers: {'content-type': 'text/html'}),
      http.Response.bytes(
        _data,
        206,
        headers: {'content-range': 'bytes 0-7/99'},
      ),
    ]) {
      calls.clear();
      reply = (_) => response;
      await flow.start(_release());
      expect(calls, hasLength(1));
      expect(installed, isEmpty);
      expect(flow.message, contains('проверку'));
      expect(await apk.exists(), isFalse);
      expect(await part.exists(), isFalse);
    }
  });

  test(
    'An interrupted response retains its prefix and can be discarded',
    () async {
      Stream<List<int>> data() async* {
        yield _data.take(3).toList();
        throw const HttpException('offline');
      }

      final flow = setup(
        client: () => MockClient.streaming(
          (request, _) async =>
              http.StreamedResponse(data(), 200, contentLength: _data.length),
        ),
      );
      await flow.start(_release());
      expect(flow.phase, ApkPhase.paused);
      expect(flow.message, contains('прервалась'));
      expect(await part.length(), 3);
      expect(installed, isEmpty);
      await flow.discard();
      expect(flow.phase, ApkPhase.idle);
      expect(await part.exists(), isFalse);
    },
  );

  test('Reject a modified cache file before installation, clean up only owned files', () async {
    final old = File.fromUri(dir.uri.resolve('DreamLib-0.8.0.apk.part'));
    final other = File.fromUri(dir.uri.resolve('keep.apk'));
    await old.writeAsBytes([0]);
    await other.writeAsBytes([1]);
    await apk.writeAsBytes(_data.reversed.toList());
    final flow = setup();
    await flow.bind(_release());
    expect(await old.exists(), isFalse);
    expect(await other.exists(), isTrue);
    await flow.start(_release());
    expect(installed, isEmpty);
    expect(await apk.exists(), isFalse);
    expect(flow.phase, ApkPhase.idle);
    expect(calls, isEmpty);
  });

  test('Permission refusal retains the verified file, an invalid signature removes it', () async {
    final flow = setup();
    answer = 'permission';
    await flow.start(_release());
    expect(flow.message, contains('Разрешите'));
    expect(await apk.exists(), isTrue);
    answer = 'signature';
    await flow.start(_release());
    expect(flow.message, contains('Подпись'));
    expect(calls, hasLength(1));
    expect(await apk.exists(), isFalse);
    expect(flow.phase, ApkPhase.idle);
  });

  if (const bool.fromEnvironment('LIVE_APK')) {
    test('Public release downloads through the app transport without an actual install', () async {
      final result = await const GitHubReleases().check();
      final release = result.release!;
      expect(release.digest, isNotNull);
      final flow = setup(client: http.Client.new);
      await flow.start(release);
      expect(flow.phase, ApkPhase.ready, reason: flow.message);
      expect(installed, [release.tag]);
      expect(flow.received, release.bytes);
      stdout.writeln(
        'Verified ${release.tag} · ${release.bytes} bytes · ${release.digest}',
      );
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
