import 'dart:io';

import 'package:test/test.dart';

import 'package:pdfreadr/core/database/app_database.dart';
import 'package:pdfreadr/features/library/data/models/document_record_input.dart';
import 'package:pdfreadr/features/library/data/repositories/impl/sqlite_document_repository.dart';
import 'package:pdfreadr/features/library/domain/models/document_type.dart';
import 'package:pdfreadr/features/library/domain/models/search_availability_status.dart';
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

  test(
    'creates a temporary document record for a PDF file outside the library',
    () async {
      tempDir = await Directory.systemTemp.createTemp('seforim-view-open-');
      final pdf = File('${tempDir!.path}/notes.pdf')
        ..writeAsStringSync('%PDF-1.4');

      final opened = await service.resolveFile(pdf.path);

      expect(opened.libraryFolderId, isNull);
      expect(opened.fileType, DocumentType.pdf);
      expect(opened.detectedTitle, 'notes');
      expect(opened.searchAvailability, SearchAvailabilityStatus.unavailable);
    },
  );

  test(
    'creates a temporary document record for a TXT file outside the library',
    () async {
      tempDir = await Directory.systemTemp.createTemp('pdfreadr-open-text-');
      final txt = File('${tempDir!.path}/notes.txt')
        ..writeAsStringSync('shalom');

      final opened = await service.resolveFile(txt.path);

      expect(opened.libraryFolderId, isNull);
      expect(opened.fileType, DocumentType.txt);
      expect(opened.detectedTitle, 'notes');
      expect(opened.searchAvailability, SearchAvailabilityStatus.unavailable);
    },
  );

  test('returns the existing record when the file is already known', () async {
    tempDir = await Directory.systemTemp.createTemp('seforim-view-known-');
    final pdf = File('${tempDir!.path}/known.pdf')
      ..writeAsStringSync('%PDF-1.4');

    final existing = await documents.upsertDocument(
      DocumentRecordInput(
        libraryFolderId: 42,
        filePath: pdf.path,
        fileName: 'known.pdf',
        fileType: DocumentType.pdf,
        fileSize: pdf.lengthSync(),
        modifiedAt: pdf.lastModifiedSync(),
        detectedTitle: 'Known title',
        searchAvailability: SearchAvailabilityStatus.available,
      ),
    );

    final opened = await service.resolveFile(pdf.path);

    expect(opened.id, existing.id);
    expect(opened.libraryFolderId, 42);
    expect(opened.detectedTitle, 'Known title');
  });

  test('rejects unsupported file types cleanly', () async {
    tempDir = await Directory.systemTemp.createTemp(
      'seforim-view-unsupported-',
    );
    final docx = File('${tempDir!.path}/bad.docx')..writeAsStringSync('nope');

    expect(
      () => service.resolveFile(docx.path),
      throwsA(
        isA<DocumentOpeningException>().having(
          (error) => error.message,
          'message',
          contains('Unsupported file type'),
        ),
      ),
    );
  });
}
