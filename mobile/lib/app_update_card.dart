import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_updates.dart';
import 'github_releases.dart';
import 'style.dart';

class AppUpdateCard extends StatelessWidget {
  final AppUpdates updates;
  const AppUpdateCard(this.updates, {super.key});

  static void _error(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(BuildContext context, {bool download = false}) async {
    final release = updates.latest;
    final page = release?.page ?? GitHubReleases.page;
    for (final url in [if (download) ?release?.apk, page]) {
      try {
        if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
      } catch (_) {
        // If a direct download cannot be opened, try the release page.
      }
    }
    if (context.mounted) {
      _error(context, 'Не удалось открыть GitHub. Проверьте браузер.');
    }
  }

  String get status {
    if (updates.busy) return 'Проверяем GitHub…';
    if (updates.failed) return 'Не удалось проверить версию. Повторите позже.';
    if (updates.available) return 'Доступна версия ${updates.latest!.version}';
    if (updates.checked == null) return 'Проверка обновлений через GitHub';
    if (updates.latest == null) return 'На GitHub пока нет выпусков';
    return 'Установлена последняя версия';
  }

  String _date(DateTime time) {
    final t = time.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(t.day)}.${pad(t.month)} в ${pad(t.hour)}:${pad(t.minute)}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final current = updates.installed;
      final release = updates.latest;
      final checked = updates.checked;
      return Material(
        color: panel,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      current == null ? 'DreamLib' : 'DreamLib $current',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 19,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Открыть выпуски на GitHub',
                    icon: const Icon(Icons.open_in_new_rounded, size: 21),
                    onPressed: () => _open(context),
                  ),
                  IconButton(
                    tooltip: 'Проверить версию',
                    icon: updates.busy
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, color: accent),
                    onPressed: updates.busy
                        ? null
                        : () => updates.check(manual: true),
                  ),
                ],
              ),
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  style: TextStyle(
                    color: updates.available ? accent : null,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (checked != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Проверено ${_date(checked)}',
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ],
              if (release != null && updates.available) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  icon: Icon(
                    release.apk == null
                        ? Icons.open_in_new
                        : Icons.download_rounded,
                  ),
                  label: Text(
                    release.apk == null
                        ? 'Открыть ${release.version} на GitHub'
                        : 'Скачать APK ${release.version} · ${(release.bytes! / 1048576).toStringAsFixed(1)} МБ',
                    textAlign: TextAlign.center,
                  ),
                  onPressed: () => _open(context, download: true),
                ),
              ],
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Проверять автоматически'),
                subtitle: const Text('Раз в сутки через GitHub'),
                value: updates.automatic,
                onChanged: (value) async {
                  try {
                    await updates.automaticChecks(value);
                  } catch (_) {
                    if (context.mounted) {
                      _error(context, 'Не удалось сохранить настройку');
                    }
                  }
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}
