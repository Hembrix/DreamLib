import 'dart:io';

import 'package:dreamlib/download.dart';
import 'package:dreamlib/library.dart';
import 'package:dreamlib/online.dart';
import 'package:dreamlib/reader.dart';
import 'package:dreamlib/shelf.dart';

// Exercise the real network reader without making requests or packaging assets.
Reader testReader(History history, {String id = '1', bool more = false}) {
  final images = unpack(File('../demo/1.cbz').readAsBytesSync());
  final transfer = Transfer(
    Directory.current,
    [
      for (var i = 0; i < images.length; i++)
        PageSpec(Uri(path: '$i'), 480, 640),
    ],
    '',
    load: (part, _) async => images[int.parse(part.url.path)].content,
  );
  return Reader.online(
    id,
    'Глава $id',
    'test-book',
    transfer,
    history,
    more: more,
  );
}
