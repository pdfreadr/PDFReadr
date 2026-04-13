import 'package:file_selector/file_selector.dart';

class DesktopFilePickerService {
  static const XTypeGroup supportedDocuments = XTypeGroup(
    label: 'Supported documents',
    extensions: ['pdf', 'txt'],
  );

  Future<List<String>> pickDocumentPaths() async {
    final files = await openFiles(
      acceptedTypeGroups: const [supportedDocuments],
      confirmButtonText: 'Open',
    );
    return files.map((file) => file.path).toList(growable: false);
  }
}
