import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'github_releases.dart';

final appUpdates = AppUpdates();

Future<String?> _androidVersion() =>
    const MethodChannel('app.dreamlib/app').invokeMethod<String>('version');

/// Installed version comes from PackageManager. A headless worker has no
/// activity, so it only uses the version last recorded by the foreground app.
class AppUpdates extends ChangeNotifier {
  static const _enabled = 'app.update.automatic';
  static const _snapshot = 'app.update.github.v1';
  static const _version = 'app.update.installed';
  static const _notice = 'app.update.notified';

  final GitHubReleases github;
  final Future<String?> Function() getVersion;
  final DateTime Function() now;
  final bool background;
  late final SharedPreferencesAsync _prefs;
  Future<void>? _pending;
  bool automatic = true;
  bool failed = false;
  bool busy = false;
  Version? installed;
  DateTime? checked;
  DateTime? _attempted;
  ReleaseCheck? _cached;
  AppRelease? get latest => _cached?.release;
  bool get available =>
      latest != null && installed != null && latest!.version > installed!;

  AppUpdates({
    this.github = const GitHubReleases(),
    this.getVersion = _androidVersion,
    this.background = false,
    SharedPreferencesAsync? prefs,
    this.now = DateTime.now,
  }) {
    _prefs = prefs ?? SharedPreferencesAsync();
  }

  Future<void> automaticChecks(bool value) async {
    await _prefs.setBool(_enabled, value);
    automatic = value;
    notifyListeners();
    if (value) await check();
  }

  Future<void> check({bool manual = false}) {
    return _pending ??= _run(manual).whenComplete(() {
      _pending = null;
    });
  }

  DateTime? _time(Object? raw) =>
      raw is int ? DateTime.fromMillisecondsSinceEpoch(raw) : null;

  void _restore(String? saved) {
    if (saved == null) return;
    try {
      final data = jsonDecode(saved) as Map;
      final release = data['release'];
      final etag = data['etag'] as String?;
      _cached = ReleaseCheck(
        release is Map ? AppRelease.fromCache(release) : null,
        GitHubReleases.validEtag(etag) ? etag : null,
      );
      checked = _time(data['checked']);
      _attempted = _time(data['attempted']);
      failed = data['failed'] == true;
    } catch (_) {
      checked = null;
      _attempted = null;
      failed = false;
      _cached = null;
    }
  }

  bool _due(DateTime time) {
    final last = _attempted;
    if (last == null || time.isBefore(last)) return true;
    final delay = failed || latest == null
        ? const Duration(hours: 1)
        : const Duration(days: 1);
    return time.difference(last) >= delay;
  }

  Future<void> _run(bool manual) async {
    try {
      automatic = await _prefs.getBool(_enabled) ?? true;
      final version = background
          ? await _prefs.getString(_version)
          : await getVersion();
      if (version == null) return;
      installed = Version.parse(version);
      if (!background && await _prefs.getString(_version) != version) {
        await _prefs.setString(_version, version);
      }
      _restore(await _prefs.getString(_snapshot));
      final time = now();
      if (!manual && (!automatic || !_due(time))) return;
      busy = true;
      notifyListeners();
      _attempted = time;
      try {
        _cached = await github.check(previous: _cached);
        checked = now();
        failed = false;
      } catch (_) {
        // A temporary outage must not remove a previously discovered update.
        failed = true;
      }
      await _prefs.setString(
        _snapshot,
        jsonEncode({
          'checked': ?checked?.millisecondsSinceEpoch,
          'attempted': time.millisecondsSinceEpoch,
          'failed': failed,
          'release': ?latest?.toMap(),
          'etag': ?_cached?.etag,
        }),
      );
    } catch (_) {
      failed = true;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> notifyNewVersion(Future<void> Function(String) send) async {
    if (!available || failed || !automatic) return;
    final version = latest!.version.toString();
    if (await _prefs.getString(_notice) == version ||
        await _prefs.getBool(_enabled) == false) {
      return;
    }
    await send(version);
    await _prefs.setString(_notice, version);
  }
}
