import 'style.dart';
import 'android_updates.dart';

import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'books.dart';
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

class DreamLib extends StatelessWidget {
  final History history;
  final Shelf shelf;
  const DreamLib(this.history, {required this.shelf, super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DreamLib',
    debugShowCheckedModeBanner: false,
    theme: dreamTheme(),
    home: Books(shelf, history),
  );
}
