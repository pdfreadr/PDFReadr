import 'dart:io';

import 'package:path/path.dart' as p;

Future<Directory> getTemporaryDirectory() async {
  final tempPath = Platform.environment['TEMP'] ?? Directory.systemTemp.path;
  final directory = Directory(tempPath);
  await directory.create(recursive: true);
  return directory;
}

Future<Directory> getApplicationSupportDirectory() async {
  final base = _firstExistingEnv(['LOCALAPPDATA', 'APPDATA']);
  final directory = Directory(p.join(base, 'pdfreadr'));
  await directory.create(recursive: true);
  return directory;
}

Future<Directory> getApplicationDocumentsDirectory() async {
  final base = _firstExistingEnv(['USERPROFILE']);
  final directory = Directory(p.join(base, 'Documents'));
  await directory.create(recursive: true);
  return directory;
}

Future<Directory?> getDownloadsDirectory() async {
  final base = _firstExistingEnv(['USERPROFILE']);
  final directory = Directory(p.join(base, 'Downloads'));
  if (await directory.exists()) {
    return directory;
  }
  return null;
}

String _firstExistingEnv(List<String> keys) {
  for (final key in keys) {
    final value = Platform.environment[key];
    if (value == null || value.trim().isEmpty) {
      continue;
    }
    return value;
  }
  throw StateError('Unable to resolve any of: ${keys.join(', ')}');
}
