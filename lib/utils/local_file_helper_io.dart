import 'dart:io';
import 'dart:typed_data';

Future<Uint8List> readLocalFileBytes(String path) async {
  final file = File(path);
  if (!await file.exists()) {
    throw StateError('Recording file is missing.');
  }
  return file.readAsBytes();
}

Future<void> deleteLocalFile(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {}
}
