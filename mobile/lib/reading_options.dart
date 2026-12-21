import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ReadingOptions {
  bool strip, rtl = false, number = true, mirror = false, light = false;
  bool keepAwake = false, volumeKeys = false;
  double brightness = 100, width = 100, gap = 0, speed = 48;
  int zones = 0;
  ReadingOptions(this.strip);

  static ReadingOptions load(
    SharedPreferences? prefs,
    String book,
    bool strip,
  ) {
    final common = jsonDecode(prefs?.getString('reader.common') ?? '{}');
    final local = jsonDecode(prefs?.getString('reader.book.$book') ?? '{}');
    return ReadingOptions(local['strip'] ?? strip)
      ..rtl = local['rtl'] ?? false
      ..gap = (local['gap'] as num?)?.toDouble() ?? 0
      ..width = (local['width'] as num?)?.toDouble() ?? 100
      ..brightness = (common['brightness'] as num?)?.toDouble() ?? 100
      ..speed = (common['speed'] as num?)?.toDouble() ?? 48
      ..zones = common['zones'] ?? 0
      ..light = common['light'] ?? false
      ..number = common['number'] ?? true
      ..keepAwake = common['keepAwake'] ?? false
      ..volumeKeys = common['volumeKeys'] ?? false
      ..mirror = common['mirror'] ?? false;
  }

  Future<void> persist(SharedPreferences? prefs, String book) async {
    if (prefs == null) return;
    final ok = await Future.wait([
      prefs.setString(
        'reader.common',
        jsonEncode({
          'brightness': brightness,
          'speed': speed,
          'zones': zones,
          'light': light,
          'number': number,
          'keepAwake': keepAwake,
          'volumeKeys': volumeKeys,
          'mirror': mirror,
        }),
      ),
      prefs.setString(
        'reader.book.$book',
        jsonEncode({'strip': strip, 'rtl': rtl, 'gap': gap, 'width': width}),
      ),
    ]);
    if (ok.contains(false)) throw StateError('settings');
  }

  // 0 opens controls, +1 advances, -1 returns to the preceding page.
  int action(double x, double y) {
    if (zones == 2) {
      return y < 0.24
          ? 0
          : y < 0.46
          ? -1
          : 1;
    }
    if (mirror) x = 1 - x;
    if (zones == 1) {
      return y < 0.24
          ? 0
          : x < 0.22
          ? -1
          : 1;
    }
    return x < 0.3
        ? -1
        : x > 0.7
        ? 1
        : 0;
  }
}

class OptionsPanel extends StatefulWidget {
  final ReadingOptions options;
  final VoidCallback changed;
  final VoidCallback reset;
  const OptionsPanel(this.options, this.changed, this.reset, {super.key});
  @override
  State<OptionsPanel> createState() => _OptionsPanelState();
}

class _OptionsPanelState extends State<OptionsPanel> {
  ReadingOptions get o => widget.options;
  void edit(VoidCallback fn) {
    setState(fn);
    widget.changed();
  }

  Widget slider(
    String name,
    double value,
    double low,
    double high,
    String suffix,
    ValueChanged<double> update,
  ) => Column(
    children: [
      Row(
        children: [
          Expanded(child: Text(name)),
          Text(
            '${value.round()}$suffix',
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        ],
      ),
      Slider(
        min: low,
        max: high,
        value: value,
        divisions: (high - low).round(),
        onChanged: (v) => edit(() => update(v)),
      ),
    ],
  );
  Widget toggle(String label, bool value, ValueChanged<bool> fn) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: value,
        onChanged: (v) => edit(() => fn(v)),
      );
  Widget choices(List<String> labels, int selected, ValueChanged<int> fn) =>
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            for (final (i, label) in labels.indexed)
              ButtonSegment(
                value: i,
                label: Text(label, textAlign: TextAlign.center),
              ),
          ],
          selected: {selected},
          onSelectionChanged: (v) => edit(() => fn(v.first)),
        ),
      );
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      children: [
        ListTile(
          title: const Text(
            'Настройки чтения',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          trailing: IconButton(
            tooltip: 'Закрыть',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            children: [
              choices(
                ['Лента', 'Страницы'],
                o.strip ? 0 : 1,
                (i) => o.strip = i == 0,
              ),
              const SizedBox(height: 18),
              if (!o.strip) toggle('Справа налево', o.rtl, (v) => o.rtl = v),
              slider(
                'Яркость',
                o.brightness,
                20,
                100,
                '%',
                (v) => o.brightness = v,
              ),
              slider('Ширина', o.width, 50, 100, '%', (v) => o.width = v),
              if (o.strip) ...[
                slider(
                  'Между страницами',
                  o.gap,
                  0,
                  32,
                  ' px',
                  (v) => o.gap = v,
                ),
                slider(
                  'Автопрокрутка',
                  o.speed,
                  12,
                  144,
                  ' px/с',
                  (v) => o.speed = v,
                ),
              ],
              toggle('Светлый фон', o.light, (v) => o.light = v),
              toggle('Номер страницы', o.number, (v) => o.number = v),
              if (!kIsWeb &&
                  defaultTargetPlatform == TargetPlatform.android) ...[
                toggle(
                  'Не выключать экран',
                  o.keepAwake,
                  (v) => o.keepAwake = v,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Листать кнопками громкости'),
                  subtitle: const Text(
                    'Тише — вперёд, громче — назад. Работает только во время чтения.',
                  ),
                  value: o.volumeKeys,
                  onChanged: (v) => edit(() => o.volumeKeys = v),
                ),
              ],
              const Divider(),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Зоны касания',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
              choices(
                ['Края', 'Одна рука', 'По высоте'],
                o.zones,
                (i) => o.zones = i,
              ),
              const SizedBox(height: 12),
              Text(switch (o.zones) {
                1 =>
                  o.mirror
                      ? 'Сверху — меню, справа — назад, остальное — вперёд.'
                      : 'Сверху — меню, слева — назад, остальное — вперёд.',
                2 => 'Сверху — меню, в середине — назад, снизу — вперёд.',
                _ =>
                  o.mirror
                      ? 'Слева — вперёд, центр — меню, справа — назад.'
                      : 'Слева — назад, центр — меню, справа — вперёд.',
              }),
              if (o.zones != 2)
                toggle('Поменять стороны', o.mirror, (v) => o.mirror = v),
              const Divider(),
              TextButton(
                onPressed: () {
                  widget.reset();
                  setState(() {});
                },
                child: const Text('Сбросить настройки'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
