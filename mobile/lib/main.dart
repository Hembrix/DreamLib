import 'reader.dart';
import 'android_updates.dart';

import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'books.dart';
import 'shelf.dart';

const mint = Color(0xffa6ecd6);
const surface = Color(0xff1a2030);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await startAndroid();
  } catch (e) {
    debugPrint("Android background service unavailable: $e");
  }
  final chapters = chaptersFromHtml(
    await rootBundle.loadString('assets/index.html'),
  );
  final history = await History.open();
  runApp(DreamLib(chapters, history, shelf: await Shelf.open()));
}

class DreamLib extends StatelessWidget {
  final List<Chapter> chapters;
  final History history;
  final Shelf? shelf;
  const DreamLib(this.chapters, this.history, {this.shelf, super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DreamLib',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xff101420),
      colorScheme: ColorScheme.fromSeed(
        seedColor: mint,
        brightness: Brightness.dark,
      ).copyWith(primary: mint),
    ),
    home: shelf == null
        ? Library(chapters, history)
        : Books(shelf!, history, Library(chapters, history), chapters),
  );
}

class Library extends StatelessWidget {
  final List<Chapter> chapters;
  final History history;
  const Library(this.chapters, this.history, {super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListenableBuilder(
        listenable: history,
        builder: (context, _) {
          final current = chapters.indexWhere((c) => c.id == history.last);
          void read(int index) => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => Reader(chapters, index, history)),
          );
          final cover = ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: 1.16,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    'assets/1-1.png',
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.1),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xec101420)],
                      ),
                    ),
                  ),
                  const Positioned(
                    left: 22,
                    bottom: 22,
                    right: 12,
                    child: Text(
                      'Море огней',
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'В полночь море исчезло. Только смотритель маяка услышал, как кто-то зовёт его из темноты.',
                style: TextStyle(
                  height: 1.55,
                  fontSize: 16,
                  color: Color(0xffc7cfdf),
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
                onPressed: () => read(max(0, current)),
                icon: const Icon(Icons.menu_book_rounded),
                label: Text(
                  current < 0
                      ? 'Читать'
                      : 'Продолжить · глава ${chapters[current].id}',
                ),
              ),
              if (history.failed)
                const Text('Не удалось сохранить позицию на устройстве'),
              const SizedBox(height: 28),
              const Text(
                'Главы',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              for (final (i, c) in chapters.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: surface,
                    borderRadius: BorderRadius.circular(16),
                    child: ListTile(
                      onTap: () => read(i),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 5,
                      ),
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          'assets/${c.pages[1]}',
                          width: 44,
                          height: 54,
                          fit: BoxFit.cover,
                        ),
                      ),
                      title: Text('${c.id}. ${c.name}'),
                      subtitle: Text(
                        history.positions.containsKey(c.id)
                            ? 'Кадр ${history.positions[c.id]!.floor() + 1} из ${c.pages.length}'
                            : '${c.pages.length} кадров',
                        style: const TextStyle(color: mint),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                    ),
                  ),
                ),
            ],
          );
          return SingleChildScrollView(
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 980),
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 30),
                child: Column(
                  children: [
                    Row(
                      children: [
                        if (Navigator.canPop(context)) const BackButton(),
                        const Icon(Icons.auto_stories_rounded, color: mint),
                        SizedBox(width: 10),
                        Text(
                          'DreamLib',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 21,
                          ),
                        ),
                        Spacer(),
                        Icon(Icons.offline_pin_outlined, color: mint),
                      ],
                    ),
                    const SizedBox(height: 24),
                    LayoutBuilder(
                      builder: (_, box) => box.maxWidth >= 700
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: cover),
                                const SizedBox(width: 32),
                                Expanded(child: details),
                              ],
                            )
                          : Column(
                              children: [
                                cover,
                                const SizedBox(height: 20),
                                details,
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
