import 'package:sembast/sembast_io.dart';

Future<Database> nativeDatabase(String dir) =>
    databaseFactoryIo.openDatabase('$dir/books.db');
