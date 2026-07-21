import 'dart:typed_data';

Future<Uint8List> readLocalFileBytes(String path) async {
  throw UnsupportedError('Local file read is not supported on this platform.');
}

Future<void> deleteLocalFile(String path) async {}
