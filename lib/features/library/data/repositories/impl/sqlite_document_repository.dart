import 'package:path/path.dart' as p;
import '../../../../../core/database/app_database.dart';
import '../../../data/models/document_record_input.dart';
import '../../../domain/models/document_item.dart';
import '../../../domain/models/document_type.dart';
import '../../../domain/models/search_availability_status.dart';
import '../document_repository.dart';
import 'repository_mappers.dart';

class SqliteDocumentRepository implements DocumentRepository {
  SqliteDocumentRepository(this._database);

  final AppDatabase _database;

  @override
  Future<DocumentItem> upsertDocument(DocumentRecordInput input) async {
    final now = DateTime.now().toIso8601String();
    final normalizedPath = p.normalize(input.filePath);
    final fileName = input.fileName.isNotEmpty
        ? input.fileName
        : p.basename(normalizedPath);

    _database.connection.execute(
      '''
      INSERT INTO document_items(
        library_folder_id,
        file_path,
        file_name,
        file_type,
        file_size,
        modified_at,
        title_override,
        detected_title,
        last_opened_at,
        open_count,
        page_count,
        search_availability_status,
        path_hash,
        file_fingerprint,
        content_fingerprint,
        first_indexed_at,
        last_seen_at,
        missing_since,
        is_missing,
        is_hidden,
        is_archived,
        is_favorite,
        created_at,
        updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, 0, ?, ?, ?, ?, ?, NULL, ?, NULL, 0, ?, ?, ?, ?, ?)
      ON CONFLICT(file_path) DO UPDATE SET
        library_folder_id = excluded.library_folder_id,
        file_name = excluded.file_name,
        file_type = excluded.file_type,
        file_size = excluded.file_size,
        modified_at = excluded.modified_at,
        title_override = COALESCE(excluded.title_override, document_items.title_override),
        detected_title = COALESCE(excluded.detected_title, document_items.detected_title),
        page_count = COALESCE(excluded.page_count, document_items.page_count),
        search_availability_status = excluded.search_availability_status,
        path_hash = COALESCE(excluded.path_hash, document_items.path_hash),
        file_fingerprint = COALESCE(excluded.file_fingerprint, document_items.file_fingerprint),
        content_fingerprint = COALESCE(excluded.content_fingerprint, document_items.content_fingerprint),
        last_seen_at = excluded.last_seen_at,
        missing_since = NULL,
        is_missing = 0,
        is_hidden = excluded.is_hidden,
        is_archived = excluded.is_archived,
        is_favorite = excluded.is_favorite,
        updated_at = excluded.updated_at
      ''',
      [
        input.libraryFolderId,
        normalizedPath,
        fileName,
        input.fileType.dbValue,
        input.fileSize,
        input.modifiedAt.toIso8601String(),
        input.titleOverride,
        input.detectedTitle,
        input.pageCount,
        input.searchAvailability.dbValue,
        input.pathHash,
        input.fileFingerprint,
        input.contentFingerprint,
        now,
        input.isHidden ? 1 : 0,
        input.isArchived ? 1 : 0,
        input.isFavorite ? 1 : 0,
        now,
        now,
      ],
    );

    return (await getByPath(normalizedPath))!;
  }

  @override
  Future<DocumentItem?> getById(int id) async {
    final rows = _database.connection.select(
      'SELECT * FROM document_items WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : mapDocumentItem(rows.first);
  }

  @override
  Future<DocumentItem?> getByPath(String filePath) async {
    final normalizedPath = p.normalize(filePath);
    final rows = _database.connection.select(
      'SELECT * FROM document_items WHERE file_path = ?',
      [normalizedPath],
    );
    return rows.isEmpty ? null : mapDocumentItem(rows.first);
  }

  @override
  Future<List<DocumentItem>> listDocuments({
    DocumentQuery query = const DocumentQuery(),
  }) async {
    final conditions = <String>[];
    final params = <Object?>[];

    if (query.folderId != null) {
      conditions.add('library_folder_id = ?');
      params.add(query.folderId);
    }
    if (!query.includeHidden) {
      conditions.add('is_hidden = 0');
    }
    if (!query.includeArchived) {
      conditions.add('is_archived = 0');
    }
    if (!query.includeMissing) {
      conditions.add('is_missing = 0');
    }

    final buffer = StringBuffer('SELECT * FROM document_items');
    if (conditions.isNotEmpty) {
      buffer.write(' WHERE ${conditions.join(' AND ')}');
    }
    buffer.write(
      ' ORDER BY COALESCE(title_override, detected_title, file_name) COLLATE NOCASE, file_path COLLATE NOCASE',
    );
    if (query.limit != null) {
      buffer.write(' LIMIT ?');
      params.add(query.limit);
    }

    final rows = _database.connection.select(buffer.toString(), params);
    return rows.map(mapDocumentItem).toList(growable: false);
  }

  @override
  Future<void> deleteDocument(int documentId) async {
    _database.connection.execute('DELETE FROM document_items WHERE id = ?', [
      documentId,
    ]);
  }

  @override
  Future<void> deleteByFolder(int folderId) async {
    _database.connection.execute(
      'DELETE FROM document_items WHERE library_folder_id = ?',
      [folderId],
    );
  }

  @override
  Future<void> markMissingByPaths({
    required int folderId,
    required Set<String> missingPaths,
    DateTime? missingSince,
  }) async {
    if (missingPaths.isEmpty) {
      return;
    }
    final timestamp = (missingSince ?? DateTime.now()).toIso8601String();

    _database.transaction(() {
      for (final path in missingPaths) {
        _database.connection.execute(
          '''
          UPDATE document_items
          SET
            is_missing = 1,
            missing_since = COALESCE(missing_since, ?),
            updated_at = ?
          WHERE library_folder_id = ? AND file_path = ?
          ''',
          [timestamp, timestamp, folderId, path],
        );
      }
    });
  }

  @override
  Future<void> markSeen({required int documentId, DateTime? seenAt}) async {
    final timestamp = (seenAt ?? DateTime.now()).toIso8601String();
    _database.connection.execute(
      '''
      UPDATE document_items
      SET
        last_seen_at = ?,
        is_missing = 0,
        missing_since = NULL,
        updated_at = ?
      WHERE id = ?
      ''',
      [timestamp, timestamp, documentId],
    );
  }

  @override
  Future<bool> relocateByFingerprint({
    required String fingerprint,
    required String newPath,
    int? folderId,
  }) async {
    final match = _database.connection.select(
      '''
      SELECT id FROM document_items
      WHERE file_fingerprint = ? OR content_fingerprint = ?
      ORDER BY updated_at DESC
      LIMIT 1
      ''',
      [fingerprint, fingerprint],
    );

    if (match.isEmpty) {
      return false;
    }

    final documentId = match.first['id'] as int;
    final now = DateTime.now().toIso8601String();
    final normalizedPath = p.normalize(newPath);
    _database.connection.execute(
      '''
      UPDATE document_items
      SET
        file_path = ?,
        file_name = ?,
        library_folder_id = COALESCE(?, library_folder_id),
        is_missing = 0,
        missing_since = NULL,
        last_seen_at = ?,
        updated_at = ?
      WHERE id = ?
      ''',
      [
        normalizedPath,
        p.basename(normalizedPath),
        folderId,
        now,
        now,
        documentId,
      ],
    );

    return true;
  }

  @override
  Future<void> updateTitleOverride(
    int documentId,
    String? titleOverride,
  ) async {
    _database.connection.execute(
      'UPDATE document_items SET title_override = ?, updated_at = ? WHERE id = ?',
      [titleOverride, DateTime.now().toIso8601String(), documentId],
    );
  }

  @override
  Future<void> updatePageCount(int documentId, int? pageCount) async {
    _database.connection.execute(
      'UPDATE document_items SET page_count = ?, updated_at = ? WHERE id = ?',
      [pageCount, DateTime.now().toIso8601String(), documentId],
    );
  }
}
