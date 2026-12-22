import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'android_subscriptions.dart';
import 'chapter_watch.dart';
import 'anime_watch.dart';
import 'app_updates.dart';
import 'feeds.dart';

const job = 'dreamlib.rss';
const backgroundKey = 'rss.background';
const alertsKey = 'rss.alerts';
const period = Duration(hours: 6);
final notificationOpen = ValueNotifier(false);

Future<void> initAlerts({bool foreground = false}) async {
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_book'),
    ),
    onDidReceiveNotificationResponse: foreground
        ? (_) => notificationOpen.value = true
        : null,
  );
  if (foreground) {
    final launch = await plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) notificationOpen.value = true;
  }
}

Future<void> scheduleChecks(bool enabled) async {
  if (enabled) {
    await Workmanager().registerPeriodicTask(
      job,
      job,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      frequency: period,
      initialDelay: period,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } else {
    await Workmanager().cancelByUniqueName(job);
  }
}

Future<void> startAndroid() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  await Workmanager().initialize(callbackDispatcher);
  await initAlerts(foreground: true);
  if (await SharedPreferencesAsync().getBool(backgroundKey) == true) {
    await scheduleChecks(true);
  }
}

Future<int> syncDue(
  AndroidSubscriptions store,
  DateTime now, {
  SeriesSource? Function(Uri) resolve = Webtoon.match,
}) async {
  var added = 0;
  for (final row in await store.rows()) {
    final old = Feed.fromMap(row['feed'] as Map);
    if (now.difference(old.checked) < period) continue;
    final source = resolve(Uri.parse(row['url'] as String));
    if (source == null || source.key != row['id']) continue;
    try {
      final update = await source.fetch();
      added += await store.edit(source.key, (current) => update.merge(current));
    } catch (_) {
      // A broken source must not prevent checking other series.
      continue;
    }
  }
  return added;
}

Future<void> _checkApp(SharedPreferencesAsync prefs) async {
  final updates = AppUpdates(background: true, prefs: prefs);
  try {
    await updates.check();
    if (await prefs.getBool(backgroundKey) != true ||
        await prefs.getBool(alertsKey) != true) {
      return;
    }
    await updates.notifyNewVersion((version) async {
      await initAlerts();
      await FlutterLocalNotificationsPlugin().show(
        id: 2,
        title: 'Доступна DreamLib $version',
        body: 'Открыть обновления приложения',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'app_updates',
            'Обновления приложения',
            icon: 'ic_book',
          ),
        ),
      );
    });
  } catch (_) {
    // A failed app check or a denied notification must not stop subscriptions.
  } finally {
    updates.dispose();
  }
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    if (task != job) return true;
    final prefs = SharedPreferencesAsync();
    if (await prefs.getBool(backgroundKey) != true) return true;
    await _checkApp(prefs);
    final store = await AndroidSubscriptions.open();
    var count = await syncDue(store, DateTime.now());
    final watch = await ChapterWatch.open();
    try {
      count += await watch.sync();
    } finally {
      await watch.close();
    }
    final anime = await AnimeWatch.open();
    try {
      count += await anime.sync();
    } finally {
      await anime.close();
    }
    if (count > 0 &&
        await prefs.getBool(backgroundKey) == true &&
        await prefs.getBool(alertsKey) == true) {
      await initAlerts();
      await FlutterLocalNotificationsPlugin().show(
        id: 1,
        title: 'Обновления DreamLib',
        body: 'Новых глав и серий · $count',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'new_chapters',
            'Новые выпуски',
            channelDescription: 'Обновления ваших подписок',
            icon: 'ic_book',
          ),
        ),
      );
    }
    return true;
  });
}

class AndroidControls extends StatefulWidget {
  const AndroidControls({super.key});
  @override
  State<AndroidControls> createState() => _AndroidControlsState();
}

class _AndroidControlsState extends State<AndroidControls> {
  final prefs = SharedPreferencesAsync();
  bool busy = true, background = false, alerts = false;
  String? warning;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    background = await prefs.getBool(backgroundKey) ?? false;
    alerts = await prefs.getBool(alertsKey) ?? false;
    if (mounted) setState(() => busy = false);
  }

  Future<void> change(bool value, {bool notifications = false}) async {
    setState(() {
      busy = true;
      warning = null;
    });
    try {
      if (notifications) {
        if (value) {
          final plugin = FlutterLocalNotificationsPlugin()
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >();
          if (await plugin?.requestNotificationsPermission() != true) {
            warning = 'Уведомления выключены в Android. Новые выпуски останутся в приложении.';
            value = false;
          }
        }
        await prefs.setBool(alertsKey, value);
        alerts = value;
      } else {
        await scheduleChecks(value);
        await prefs.setBool(backgroundKey, value);
        background = value;
        if (!value) {
          await prefs.setBool(alertsKey, false);
          alerts = false;
        }
      }
    } catch (_) {
      warning = 'Не удалось изменить настройку. Попробуйте ещё раз.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Проверять в фоне'),
        subtitle: const Text(
          'Подписки — примерно раз в 6 часов. Новая версия приложения — раз в сутки, если включена автопроверка. Время выбирает Android.',
        ),
        value: background,
        onChanged: busy ? null : (v) => change(v),
      ),
      if (background)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Уведомлять о новых выпусках и версиях'),
          value: alerts,
          onChanged: busy ? null : (v) => change(v, notifications: true),
        ),
      if (warning != null) Text(warning!),
      const Divider(),
    ],
  );
}
