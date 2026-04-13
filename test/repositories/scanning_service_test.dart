import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:pdfreadr/core/database/app_database.dart';
import 'package:pdfreadr/features/library/data/repositories/impl/sqlite_document_repository.dart';
import 'package:pdfreadr/features/viewer/application/services/document_opening_service.dart';

void main() {
  late AppDatabase database;
  late SqliteDocumentRepository documents;
  late DocumentOpeningService service;
  Directory? tempDir;

  setUp(() {
    database = AppDatabase.inMemory();
    documents = SqliteDocumentRepository(database);
    service = DocumentOpeningService(documents);
  });

  tearDown(() async {
    database.close();
    if (tempDir != null && await tempDir!.exists()) {
      await tempDir!.delete(recursive: true);
    }
  });

  test('resolveFiles opens supported PDF and TXT files', () async {
    tempDir = await Directory.systemTemp.createTemp('document-open-');
    final pdf = File('${tempDir!.path}/ok.pdf')..writeAsStringSync('%PDF-1.4');
    final txt = File('${tempDir!.path}/notes.txt')..writeAsStringSync('hello');

    final result = await service.resolveFiles([pdf.path, txt.path]);

    expect(result.openedDocuments, hasLength(2));
    expect(
      result.openedDocuments.map((item) => item.filePath),
      containsAll([p.normalize(pdf.path), p.normalize(txt.path)]),
    );
    expect(result.errors, isEmpty);
  });
}
