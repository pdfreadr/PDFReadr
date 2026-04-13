import 'dart:io';

class FileExplorerService {
  Future<bool> revealPath(String path) async {
    if (!Platform.isWindows) {
      return false;
    }

    try {
      await Process.start(
        'explorer.exe',
        ['/select,', path],
        runInShell: true,
      );
      return true;
    } on ProcessException {
      return false;
    }
  }
}
