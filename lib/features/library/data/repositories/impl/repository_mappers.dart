import 'package:sqlite3/sqlite3.dart';

import '../../../domain/models/document_item.dart';
import '../../../domain/models/document_type.dart';
import '../../../domain/models/reading_progress.dart';
import '../../../domain/models/search_availability_status.dart';

DateTime? parseDateTime(Object? value) {
  final text = value as String?;
  return text == null ? null : DateTime.parse(text);
}

bool parseBool(Object? value) => (value as int? ?? 0) == 1;

DocumentType parseDocumentType(String value) {
  return switch (value) {
    'pdf' => DocumentType.pdf,
    'txt' => DocumentType.txt,
    _ => DocumentType.pdf,
  };
}

DocumentItem mapDocumentItem(Row row) {
  return DocumentItem(
    id: row['id'] as int,
    libraryFolderId: row['library_folder_id'] as int?,
    filePath: row['file_path'] as String,
    fileName: row['file_name'] as String,
    fileType: parseDocumentType(row['file_type'] as String),
    fileSize: row['file_size'] as int,
    modifiedAt: DateTime.parse(row['modified_at'] as String),
    titleOverride: row['title_override'] as String?,
    detectedTitle: row['detected_title'] as String?,
    lastOpenedAt: parseDateTime(row['last_opened_at']),
    pageCount: row['page_count'] as int?,
    pathHash: row['path_hash'] as String?,
    fileFingerprint: row['file_fingerprint'] as String?,
    contentFingerprint: row['content_fingerprint'] as String?,
    firstIndexedAt: parseDateTime(row['first_indexed_at']),
    lastSeenAt: parseDateTime(row['last_seen_at']),
    missingSince: parseDateTime(row['missing_since']),
    openCount: row['open_count'] as int,
    isMissing: parseBool(row['is_missing']),
    isHidden: parseBool(row['is_hidden']),
    isArchived: parseBool(row['is_archived']),
    isFavorite: parseBool(row['is_favorite']),
    searchAvailability: SearchAvailabilityStatusX.fromDbValue(
      row['search_availability_status'] as String,
    ),
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );
}

ReadingProgress mapReadingProgress(Row row) {
  return ReadingProgress(
    itemId: row['item_id'] as int,
    progressType: row['progress_type'] as String,
    pageNumber: row['page_number'] as int?,
    charOffset: row['char_offset'] as int?,
    scrollOffset: row['scroll_offset'] as double?,
    zoomLevel: row['zoom_level'] as double?,
    viewMode: row['view_mode'] as String?,
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );
}
