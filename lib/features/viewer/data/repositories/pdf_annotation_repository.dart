import '../../application/models/pdf_document_annotation.dart';

abstract class PdfAnnotationRepository {
  Future<List<PdfDocumentAnnotation>> loadAnnotationsForDocument(
    String filePath,
  );

  Future<void> saveAnnotationsForDocument(
    String filePath,
    List<PdfDocumentAnnotation> annotations,
  );
}
