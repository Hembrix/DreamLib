import 'package:material_ui/material_ui.dart';

import 'apk_download.dart';
import 'app_updates.dart';
import 'github_releases.dart';
import 'style.dart';

class AppUpdateCard extends StatelessWidget {
  final AppUpdates updates;
  final bool onlyAvailable;
  const AppUpdateCard(this.updates, {this.onlyAvailable = false, super.key});

  static void _error(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showNotes(BuildContext context, AppRelease release) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .78,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Что нового в ${release.version}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                SelectableText(
                  release.notes,
                  style: const TextStyle(height: 1.45),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _size(int bytes) =>
      (bytes / 1048576).toStringAsFixed(1).replaceFirst('.', ',');

  Widget _action(BuildContext context, AppRelease release) {
    final transfer = updates.download;
    final phase = transfer.phase;
    final total = release.bytes ?? 0;
    final progress = total == 0
        ? 0.0
        : (transfer.received / total).clamp(0, 1).toDouble();
    final downloading = phase == ApkPhase.downloading;
    final paused = phase == ApkPhase.paused;
    final version = release.version;
    final ready = phase == ApkPhase.ready;
    final inactive = updates.busy || transfer.busy;
    final size = '${_size(total)} МБ';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onlyAvailable)
          Row(
            children: [
              Expanded(
                child: Text(
                  'DreamLib $version',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (release.notes.isNotEmpty)
                TextButton(
                  onPressed: () => _showNotes(context, release),
                  child: const Text('Что нового'),
                ),
            ],
          ),
        if (onlyAvailable) const SizedBox(height: 8),
        if (release.apk == null) ...[
          const Text(
            'В этом выпуске пока нет универсального APK.',
            style: TextStyle(color: muted),
          ),
          TextButton.icon(
            onPressed: inactive ? null : () => updates.check(manual: true),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Проверить ещё раз'),
          ),
        ] else if (phase == ApkPhase.installed) ...[
          const Text('Обновление установлено', style: TextStyle(color: accent)),
        ] else ...[
          if (downloading || paused) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${paused ? "Пауза" : "Загрузка"} · ${(progress * 100).floor()} %\n${_size(transfer.received)} из $size',
                    style: const TextStyle(height: 1.4),
                  ),
                ),
                if (downloading)
                  IconButton(
                    tooltip: 'Приостановить загрузку APK',
                    onPressed: transfer.pause,
                    icon: const Icon(Icons.pause_rounded, color: accent),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: progress,
              borderRadius: radius,
              minHeight: 6,
            ),
            const SizedBox(height: 10),
          ],
          if (transfer.message != null) ...[
            Text(
              transfer.message!,
              style: const TextStyle(color: muted, height: 1.4),
            ),
            const SizedBox(height: 10),
          ],
          if (phase == ApkPhase.verifying ||
              phase == ApkPhase.installing ||
              phase == ApkPhase.discarding) ...[
            Text(switch (phase) {
              ApkPhase.verifying => 'Проверяем APK…',
              ApkPhase.discarding => 'Удаляем файл обновления…',
              _ => 'Подготовка к установке в Android…',
            }),
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ] else if (!downloading) ...[
            FilledButton.icon(
              onPressed: inactive ? null : updates.startUpdate,
              icon: Icon(
                ready
                    ? Icons.system_update_rounded
                    : paused
                    ? Icons.play_arrow_rounded
                    : Icons.download_rounded,
              ),
              label: Text(
                ready
                    ? 'Установить $version'
                    : paused
                    ? 'Продолжить загрузку'
                    : 'Скачать APK $version · $size',
                textAlign: TextAlign.center,
              ),
            ),
            if (ready || paused)
              TextButton.icon(
                onPressed: inactive ? null : transfer.discard,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Удалить файл обновления'),
              )
            else ...[
              const SizedBox(height: 8),
              const Text(
                'После загрузки подтвердите установку в Android.',
                style: TextStyle(color: muted, fontSize: 13, height: 1.35),
              ),
            ],
          ],
        ],
      ],
    );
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
    listenable: Listenable.merge([updates, updates.download]),
    builder: (context, _) {
      final current = updates.installed;
      final release = updates.latest;
      final checked = updates.checked;
      final download = release == null || !updates.available
          ? null
          : _action(context, release);
      if (onlyAvailable) {
        if (download == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Semantics(
            liveRegion: true,
            label: 'Доступно обновление DreamLib',
            child: Material(
              color: panel,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: download,
              ),
            ),
          ),
        );
      }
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
                  if (release != null && release.notes.isNotEmpty)
                    IconButton(
                      tooltip: 'Что нового',
                      icon: const Icon(Icons.article_outlined, size: 21),
                      onPressed: () => _showNotes(context, release),
                    ),
                  IconButton(
                    tooltip: 'Проверить версию',
                    icon: updates.busy
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, color: accent),
                    onPressed: updates.busy || updates.download.busy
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
              if (download != null) ...[const SizedBox(height: 12), download],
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
