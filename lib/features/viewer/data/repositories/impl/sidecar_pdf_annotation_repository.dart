import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../../../core/database/app_database.dart';
import '../../../application/models/pdf_document_annotation.dart';
import '../pdf_annotation_repository.dart';

class SidecarPdfAnnotationRepository implements PdfAnnotationRepository {
  SidecarPdfAnnotationRepository(this._database);

  final AppDatabase _database;

  @override
  Future<List<PdfDocumentAnnotation>> loadAnnotationsForDocument(
    String filePath,
  ) async {
    final file = _sidecarFileFor(filePath);
    if (!await file.exists()) {
      return const <PdfDocumentAnnotation>[];
    }
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) {
      return const <PdfDocumentAnnotation>[];
    }
    final json = jsonDecode(raw);
    if (json is! Map<String, Object?>) {
      return const <PdfDocumentAnnotation>[];
    }
    final items = json['annotations'] as List<Object?>? ?? const <Object?>[];
    return items
        .whereType<Map<String, Object?>>()
        .map(PdfDocumentAnnotation.fromJson)
        .toList(growable: false);
  }

  @override
  Future<void> saveAnnotationsForDocument(
    String filePath,
    List<PdfDocumentAnnotation> annotations,
  ) async {
    final file = _sidecarFileFor(filePath);
    await file.parent.create(recursive: true);
    final payload = <String, Object?>{
      'version': 1,
      'filePath': filePath,
      'annotations': annotations
          .map((item) => item.toJson())
          .toList(growable: false),
    };
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );
  }

  File _sidecarFileFor(String filePath) {
    final normalized = p.normalize(filePath).toLowerCase();
    final digest = sha1.convert(utf8.encode(normalized)).toString();
    final root = Directory(
      p.join(p.dirname(_database.databasePath), 'sidecars', 'annotations'),
    );
    return File(p.join(root.path, '$digest.json'));
  }
}
