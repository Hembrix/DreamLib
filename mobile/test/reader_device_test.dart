import 'dart:io';

import 'package:dreamlib/library.dart';
import 'package:dreamlib/reader.dart';
import 'package:dreamlib/reader_device.dart';
import 'package:dreamlib/reading_options.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.dreamlib/reader');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final chapters = chaptersFromHtml(
    File('assets/index.html').readAsStringSync(),
  );
  final configs = <Map>[];
  Future<void> key(int step) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('turn', step)),
      null,
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    configs.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'configure');
      configs.add(call.arguments as Map);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test('Android device options are opt-in and shared across books', () async {
    final prefs = await SharedPreferences.getInstance();
    final settings = ReadingOptions.load(prefs, 'A', true);
    expect(settings.keepAwake, isFalse);
    expect(settings.volumeKeys, isFalse);
    settings.keepAwake = true;
    settings.volumeKeys = true;
    await settings.persist(prefs, 'A');
    final other = ReadingOptions.load(prefs, 'B', false);
    expect(other.keepAwake, isTrue);
    expect(other.volumeKeys, isTrue);
    expect(other.strip, isFalse);
  });
  test('Old reader disposal does not disable a replacement chapter', () async {
    final turns = <int>[];
    final first = ReaderDevice((_) => fail('inactive'));
    final second = ReaderDevice(turns.add);
    first.activate(keepAwake: true, volumeKeys: true);
    second.activate(keepAwake: false, volumeKeys: true);
    first.release();
    await key(1);
    await key(2);
    expect(turns, [1]);
    second.release();
    expect(configs.last, {'keepAwake': false, 'volumeKeys': false});
  });
  testWidgets('Enable both switches from defaults and reset them', (t) async {
    final prefs = await SharedPreferences.getInstance();
    final history = History((_, _) async {})..settings = prefs;
    await t.pumpWidget(MaterialApp(home: Reader(chapters, 0, history)));
    await t.pumpAndSettle();
    expect(configs, isEmpty);
    Future<void> tapSetting(String label) async {
      final settingsScroll = find
          .descendant(
            of: find.byType(OptionsPanel),
            matching: find.byType(Scrollable),
          )
          .first;
      await t.scrollUntilVisible(
        find.text(label),
        140,
        scrollable: settingsScroll,
      );
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    await t.tap(find.byTooltip('Настройки чтения'));
    await t.pumpAndSettle();
    await tapSetting('Не выключать экран');
    await tapSetting('Листать кнопками громкости');
    await t.tap(find.byTooltip('Закрыть'));
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': true, 'volumeKeys': true});
    expect(ReadingOptions.load(prefs, 'other', true).volumeKeys, isTrue);
    await t.tap(find.byTooltip('Настройки чтения'));
    await t.pumpAndSettle();
    await tapSetting('Сбросить настройки');
    await t.tap(find.byTooltip('Закрыть'));
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': false, 'volumeKeys': false});
    expect(ReadingOptions.load(prefs, 'other', true).keepAwake, isFalse);
  });
  testWidgets('Reader releases controls for dialogs, app pause and library', (
    t,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final opts = ReadingOptions(false)
      ..volumeKeys = true
      ..keepAwake = true;
    await opts.persist(prefs, 'demo');
    final history = History((_, _) async {})..settings = prefs;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => Reader(chapters, 0, history)),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    expect(configs, isEmpty);
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': true, 'volumeKeys': true});
    await key(1);
    await t.pumpAndSettle();
    expect(find.text('2 / 6'), findsOneWidget);
    await key(-1);
    await t.pumpAndSettle();
    expect(find.text('1 / 6'), findsOneWidget);
    await t.tap(find.byTooltip('Настройки чтения'));
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': false, 'volumeKeys': false});
    await t.tap(find.text('Лента'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Закрыть'));
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': true, 'volumeKeys': true});
    final scroll = t.widget<ListView>(find.byType(ListView)).controller!;
    await key(1);
    await t.pumpAndSettle();
    expect(
      scroll.offset,
      closeTo(scroll.position.viewportDimension * 0.85, 0.01),
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': false, 'volumeKeys': false});
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': true, 'volumeKeys': true});
    await t.pageBack();
    await t.pumpAndSettle();
    expect(configs.last, {'keepAwake': false, 'volumeKeys': false});
  });
}
