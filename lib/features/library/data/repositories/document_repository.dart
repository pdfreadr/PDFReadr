import '../models/document_record_input.dart';
import '../../domain/models/document_item.dart';

class DocumentQuery {
  const DocumentQuery({
    this.folderId,
    this.includeHidden = false,
    this.includeArchived = false,
    this.includeMissing = true,
    this.limit,
  });

  final int? folderId;
  final bool includeHidden;
  final bool includeArchived;
  final bool includeMissing;
  final int? limit;

  DocumentQuery copyWith({
    int? folderId,
    bool? includeHidden,
    bool? includeArchived,
    bool? includeMissing,
    int? limit,
  }) {
    return DocumentQuery(
      folderId: folderId ?? this.folderId,
      includeHidden: includeHidden ?? this.includeHidden,
      includeArchived: includeArchived ?? this.includeArchived,
      includeMissing: includeMissing ?? this.includeMissing,
      limit: limit ?? this.limit,
    );
  }
}

abstract class DocumentRepository {
  Future<DocumentItem> upsertDocument(DocumentRecordInput input);
  Future<DocumentItem?> getById(int id);
  Future<DocumentItem?> getByPath(String filePath);
  Future<List<DocumentItem>> listDocuments({DocumentQuery query = const DocumentQuery()});
  Future<void> deleteDocument(int documentId);
  Future<void> deleteByFolder(int folderId);
  Future<void> markMissingByPaths({required int folderId, required Set<String> missingPaths, DateTime? missingSince});
  Future<void> markSeen({required int documentId, DateTime? seenAt});
  Future<bool> relocateByFingerprint({required String fingerprint, required String newPath, int? folderId});
  Future<void> updateTitleOverride(int documentId, String? titleOverride);
  Future<void> updatePageCount(int documentId, int? pageCount);
}
