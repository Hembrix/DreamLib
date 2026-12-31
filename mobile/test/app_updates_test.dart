import 'dart:async';
import 'dart:convert';

import 'package:dreamlib/app_update_card.dart';
import 'package:dreamlib/apk_download.dart';
import 'package:dreamlib/app_updates.dart';
import 'package:dreamlib/github_releases.dart';
import 'package:dreamlib/style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Prefs extends Fake implements SharedPreferencesAsync {
  final values = <String, Object>{};

  @override
  Future<bool?> getBool(String key) async => values[key] as bool?;
  @override
  Future<String?> getString(String key) async => values[key] as String?;
  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> setBool(String key, bool value) async {
    values[key] = value;
  }
}

const project = 'https://github.com/Hembrix/DreamLib/releases';
Map<String, dynamic> data([String version = '0.10.0']) => {
  'draft': false,
  'prerelease': false,
  'tag_name': 'v$version',
  'html_url': '$project/tag/v$version',
  'assets': [
    {
      'state': 'uploaded',
      'size': 52428800,
      'name': 'DreamLib-$version.apk',
      'browser_download_url':
          '$project/download/v$version/DreamLib-$version.apk',
    },
  ],
};

http.Response ok([String version = '0.10.0']) => http.Response(
  jsonEncode(data(version)),
  200,
  headers: {'etag': 'W/"rev-7"'},
);

void main() {
  late _Prefs prefs;
  late DateTime time;
  late List<http.Request> calls;
  late Future<http.Response> Function(http.Request) reply;
  late GitHubReleases github;
  AppUpdates make({String installed = '0.9.9', bool worker = false}) {
    final updates = AppUpdates(
      prefs: prefs,
      download: ApkDownload(
        directory: () async =>
            throw UnsupportedError('No Android cache in widget tests'),
      ),
      github: github,
      background: worker,
      getVersion: () async => installed,
      now: () => time,
    );
    addTearDown(updates.dispose);
    return updates;
  }

  setUp(() {
    prefs = _Prefs();
    time = DateTime(2026, 1, 1, 20, 45);
    calls = [];
    reply = (_) async => ok();
    github = GitHubReleases(
      client: () => MockClient((request) {
        calls.add(request);
        return reply(request);
      }),
    );
  });

  test('Only a published stable release in this repository is accepted', () {
    for (final value in [
      data()..['draft'] = true,
      data()..['prerelease'] = true,
      data()..['html_url'] = 'https://example.org/tag/v0.10.0',
      data('1.0.0-beta.3'),
      data('1.0.0/foo'),
      data('abc'),
      data('10.0'),
      data('01.02.03'),
      data()..remove('assets'),
    ]) {
      expect(
        () => AppRelease.fromGitHub(value),
        throwsFormatException,
        reason: '$value',
      );
    }
    final release = AppRelease.fromGitHub(data());
    expect(release.page.toString(), '$project/tag/v0.10.0');
    expect(
      release.apk.toString(),
      '$project/download/v0.10.0/DreamLib-0.10.0.apk',
    );
    expect(AppRelease.fromCache(release.toMap()).apk, release.apk);
  });

  test('Release notes and digest survive a restart and invalid metadata cannot enable an APK', () {
    final value = data()..['body'] = '## Изменения\r\n- Встроенная установка';
    final asset = value['assets'][0] as Map;
    asset['digest'] = 'sha256:${'A' * 64}';
    final release = AppRelease.fromGitHub(value);
    final restored = AppRelease.fromCache(release.toMap());
    expect(restored.notes, 'Изменения\n• Встроенная установка');
    expect(restored.digest, 'sha256:${'a' * 64}');
    for (final digest in ['sha256:bad', 'other:${'0' * 64}', 3]) {
      asset['digest'] = digest;
      expect(AppRelease.fromGitHub(value).apk, isNull);
      expect(
        AppRelease.fromCache({...release.toMap(), 'digest': digest}).apk,
        isNull,
      );
    }
    asset.remove('digest');
    asset['size'] = AppRelease.maxBytes + 1;
    expect(AppRelease.fromGitHub(value).apk, isNull);
  });

  testWidgets(
    'Unpublished APK stays in the app and offers retry, with local release notes',
    (t) async {
      final updates = make();
      final payload = data()
        ..['assets'] = []
        ..['body'] = 'Изменения интерфейса';
      reply = (_) async =>
          http.Response.bytes(utf8.encode(jsonEncode(payload)), 200);
      await updates.check();
      await t.pumpWidget(
        MaterialApp(
          theme: dreamTheme(),
          home: Scaffold(body: AppUpdateCard(updates, onlyAvailable: true)),
        ),
      );
      expect(find.textContaining('нет универсального APK'), findsOneWidget);
      expect(find.textContaining('Скачать APK'), findsNothing);
      await t.tap(find.text('Что нового'));
      await t.pumpAndSettle();
      expect(find.text('Изменения интерфейса'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      reply = (_) async => ok();
      await t.tap(find.text('Проверить ещё раз'));
      await t.pumpAndSettle();
      expect(find.textContaining('Скачать APK'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  test('Skip arbitrary URLs, unfinished uploads, split files and unsafe cache entries', () {
    for (final field in [
      {'browser_download_url': 'https://example.org/app-release.apk'},
      {'size': 0},
      {'state': 'new'},
      {'name': 'app-x86_64-release.apk'},
      {'name': 'DreamLib-1.0.1.apk'},
    ]) {
      final value = data();
      (value['assets'][0] as Map).addAll(field);
      final release = AppRelease.fromGitHub(value);
      expect(release.apk, isNull);
      expect(release.page.toString(), '$project/tag/v0.10.0');
    }
    final restored = AppRelease.fromCache({
      'tag': 'v0.7.0',
      'file': '../evil.apk',
      'bytes': 99,
    });
    expect(restored.apk, isNull);
  });

  test('Coalesce concurrent checks, compare versions numerically and reuse a valid ETag', () async {
    final updates = make();
    final pending = Completer<http.Response>();
    reply = (_) => pending.future;
    final first = updates.check();
    await Future<void>.delayed(Duration.zero);
    expect(updates.busy, isTrue);
    final second = updates.check(manual: true);
    pending.complete(ok());
    await Future.wait([first, second]);
    expect(calls, hasLength(1));
    expect(
      calls.single.url.toString(),
      'https://api.github.com/repos/Hembrix/DreamLib/releases/latest',
    );
    expect(calls.single.headers['authorization'], isNull);
    expect(updates.available, isTrue);
    expect(updates.busy, isFalse);
    time = time.add(const Duration(hours: 23));
    final next = make();
    await next.check();
    expect(calls, hasLength(1));
    expect(next.available, isTrue);
    time = time.add(const Duration(hours: 1));
    reply = (_) async => http.Response('', 304);
    await next.check();
    expect(calls, hasLength(2));
    expect(calls.last.headers['if-none-match'], 'W/"rev-7"');
    expect(next.checked, time);
    expect(next.failed, isFalse);
    expect(next.latest?.file, 'DreamLib-0.10.0.apk');
  });

  test('A missing first release can be retried, failed requests keep the previous download', () async {
    final updates = make();
    reply = (_) async => http.Response('not found', 404);
    await updates.check();
    expect(updates.failed, isFalse);
    expect(updates.available, isFalse);
    time = time.add(const Duration(hours: 1));
    reply = (_) async => ok();
    await updates.check();
    final success = time;
    expect(updates.available, isTrue);
    time = time.add(const Duration(days: 2));
    reply = (_) async => throw http.ClientException('offline');
    await updates.check();
    expect(updates.failed, isTrue);
    expect(updates.available, isTrue);
    final next = make();
    await next.check();
    expect(next.checked, success);
    expect(next.failed, isTrue);
    expect(next.latest?.bytes, 52428800);
    expect(calls, hasLength(3));
    reply = (_) async => ok();
    time = time.add(const Duration(hours: 1));
    await next.check();
    expect(next.failed, isFalse);
    expect(calls, hasLength(4));
  });

  test('Redirects, invalid payloads, rate limits and unsolicited 304 are not updates', () async {
    for (final response in [
      http.Response(
        'redirect',
        302,
        headers: {'location': 'https://other.invalid'},
      ),
      http.Response('limit', 403),
      http.Response('too many', 429),
      http.Response('[]', 200),
      http.Response('', 304),
      http.Response('?' * 524289, 200),
    ]) {
      reply = (_) async => response;
      await expectLater(github.check(), throwsFormatException);
    }
  });

  test(
    'Rate limit uses the GitHub release page without guessing APK names',
    () async {
      final saved = await github.check();
      String location = '$project/tag/v0.10.0';
      reply = (request) async => request.method == 'HEAD'
          ? http.Response('', 302, headers: {'location': location})
          : http.Response(
              'rate limit',
              403,
              headers: {'x-ratelimit-remaining': '0'},
            );
      expect(await github.check(previous: saved), same(saved));
      expect(calls.last.url.toString(), '$project/latest');
      expect(calls.last.headers['if-none-match'], isNull);
      location = '$project/tag/v0.11.0';
      final next = await github.check(previous: saved);
      expect(next.release!.version.toString(), '0.11.0');
      expect(next.release!.apk, isNull);
      expect(next.etag, isNull);
      for (final url in [
        'https://other.invalid/tag/v1.0.0',
        '$project/tag/v1.0.0-beta',
        '$project/tag/v0.11.0?download=1',
        '$project/download/v1.1.1',
      ]) {
        location = url;
        await expectLater(github.check(), throwsFormatException);
      }
    },
  );

  test('Disabling automatic checks persists across starts and still allows manual checks', () async {
    final updates = make();
    await updates.automaticChecks(false);
    final next = make();
    await next.check();
    expect(next.automatic, isFalse);
    expect(calls, isEmpty);
    await next.check(manual: true);
    expect(next.available, isTrue);
    expect(calls, hasLength(1));
    time = time.add(const Duration(days: 2));
    final worker = make(worker: true);
    await worker.check();
    await worker.notifyNewVersion((_) async => fail('alerts disabled'));
    expect(calls, hasLength(1));
    await next.automaticChecks(true);
    expect(calls, hasLength(2));
  });

  test(
    'Background notification once per new version, none after installation',
    () async {
      final sent = <String>[];
      Future<void> send(String version) async {
        sent.add(version);
      }

      final worker = make(worker: true);
      await worker.check();
      expect(calls, isEmpty);
      await make().check();
      await worker.check();
      await worker.notifyNewVersion(send);
      await make(worker: true).check();
      await worker.notifyNewVersion(send);
      expect(sent, ['0.10.0']);
      final upgraded = make(installed: '0.10.0');
      await upgraded.check();
      expect(upgraded.available, isFalse);
      await worker.check();
      expect(worker.available, isFalse);
      final ahead = make(installed: '1.0.0');
      await ahead.check();
      expect(ahead.available, isFalse);
      reply = (_) async => ok('1.0.1');
      await worker.check(manual: true);
      await worker.notifyNewVersion(send);
      expect(sent, ['0.10.0', '1.0.1']);
    },
  );

  test(
    'Damaged preferences and clock changes do not suppress a new check',
    () async {
      prefs.values['app.update.github.v1'] = 'broken';
      final updates = make();
      await updates.check();
      expect(updates.available, isTrue);
      time = time.subtract(const Duration(days: 1));
      await updates.check();
      expect(calls, hasLength(2));
    },
  );

  testWidgets('The feed only shows an available download, without settings', (
    t,
  ) async {
    final updates = make();
    await t.pumpWidget(
      MaterialApp(
        theme: dreamTheme(),
        home: Scaffold(body: AppUpdateCard(updates, onlyAvailable: true)),
      ),
    );
    expect(t.getSize(find.byType(AppUpdateCard)).height, 0);
    await updates.check();
    await t.pumpAndSettle();
    expect(find.textContaining('Скачать APK 0.10.0'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.byTooltip('Проверить версию'), findsNothing);
    reply = (_) async => ok('0.9.9');
    await updates.check(manual: true);
    await t.pumpAndSettle();
    expect(find.textContaining('Скачать APK'), findsNothing);
    expect(t.getSize(find.byType(AppUpdateCard)).height, 0);
  });

  for (final width in [320.0, 820.0]) {
    testWidgets('Update controls on $width dp with large text', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 860);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final updates = make();
      await updates.automaticChecks(false);
      await updates.check();
      await tester.pumpWidget(
        MaterialApp(
          theme: dreamTheme(),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 860),
                textScaler: TextScaler.linear(1.45),
              ),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [AppUpdateCard(updates)],
              ),
            ),
          ),
        ),
      );
      expect(find.text('DreamLib 0.9.9'), findsOneWidget);
      await tester.tap(find.byTooltip('Проверить версию'));
      await tester.pumpAndSettle();
      expect(find.text('Доступна версия 0.10.0'), findsOneWidget);
      expect(find.textContaining('Скачать APK'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(updates.automatic, isTrue);
      expect(calls, hasLength(1));
    });
  }
}
