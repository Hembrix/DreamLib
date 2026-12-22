import 'package:dreamlib/github_releases.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Public DreamLib release serves a universal APK and supports rechecking',
    () async {
      const github = GitHubReleases();
      final first = await github.check();
      final release = first.release;
      expect(release, isNotNull);
      expect(release!.apk?.host, 'github.com');
      expect(release.bytes, greaterThan(0));
      final second = await github.check(previous: first);
      expect(second.release?.version, release.version);
      expect(second.release?.apk, release.apk);
    },
    skip: !const bool.fromEnvironment('LIVE_DREAMLIB'),
  );
}
