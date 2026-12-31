import 'style.dart';
import 'android_updates.dart';

import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'books.dart';
import 'discovery.dart';
import 'global_search.dart';
import 'manga_catalog.dart';
import 'media_sources.dart';
import 'shelf.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await startAndroid();
  } catch (e) {
    debugPrint("Android background service unavailable: $e");
  }
  final history = await History.open();
  runApp(DreamLib(history, shelf: await Shelf.open()));
}

class DreamLib extends StatefulWidget {
  final History history;
  final Shelf shelf;
  final MangaApi mangaApi;
  const DreamLib(
    this.history, {
    required this.shelf,
    this.mangaApi = const MangaApi(),
    super.key,
  });

  @override
  State<DreamLib> createState() => _DreamLibState();
}

class _DreamLibState extends State<DreamLib> {
  late final discovery = Discovery(widget.history.settings, widget.mangaApi);

  @override
  void dispose() {
    discovery.dispose();
    super.dispose();
  }

  void findElsewhere(BuildContext context, MediaSource source, String title) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GlobalSearch(
          widget.shelf,
          widget.history,
          discovery.catalog,
          discovery.preferences,
          initial: title,
          exclude: source,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DreamLib',
    debugShowCheckedModeBanner: false,
    theme: dreamTheme(),
    builder: (_, child) => TitleLookup(open: findElsewhere, child: child!),
    home: Books(widget.shelf, widget.history, discovery: discovery),
  );
}
