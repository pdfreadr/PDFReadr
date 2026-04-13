import '../../../library/domain/models/document_item.dart';

class DocumentOpenRequestResult {
  const DocumentOpenRequestResult({
    required this.openedDocuments,
    required this.errors,
  });

  final List<DocumentItem> openedDocuments;
  final List<String> errors;

  bool get hasSuccess => openedDocuments.isNotEmpty;
  bool get hasErrors => errors.isNotEmpty;
  DocumentItem? get primaryDocument =>
      openedDocuments.isEmpty ? null : openedDocuments.first;
}
