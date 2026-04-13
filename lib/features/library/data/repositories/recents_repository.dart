import '../../domain/models/document_item.dart';

abstract class RecentsRepository {
  Future<void> noteOpened(int documentId, {DateTime? openedAt});
  Future<List<DocumentItem>> listRecentDocuments({int limit = 50});
  Future<void> clearAll();
}
