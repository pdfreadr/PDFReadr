import '../../../../../core/database/app_database.dart';
import '../../../domain/models/reading_progress.dart';
import '../reading_progress_repository.dart';
import 'repository_mappers.dart';

class SqliteReadingProgressRepository implements ReadingProgressRepository {
  SqliteReadingProgressRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> saveProgress(ReadingProgress progress) async {
    _database.connection.execute(
      '''
      INSERT INTO reading_progress(
        item_id,
        progress_type,
        page_number,
        char_offset,
        scroll_offset,
        zoom_level,
        view_mode,
        updated_at
      ) VALUES(?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(item_id) DO UPDATE SET
        progress_type = excluded.progress_type,
        page_number = excluded.page_number,
        char_offset = excluded.char_offset,
        scroll_offset = excluded.scroll_offset,
        zoom_level = excluded.zoom_level,
        view_mode = excluded.view_mode,
        updated_at = excluded.updated_at
      ''',
      [
        progress.itemId,
        progress.progressType,
        progress.pageNumber,
        progress.charOffset,
        progress.scrollOffset,
        progress.zoomLevel,
        progress.viewMode,
        progress.updatedAt.toIso8601String(),
      ],
    );
  }

  @override
  Future<ReadingProgress?> getProgress(int documentId) async {
    final rows = _database.connection.select(
      'SELECT * FROM reading_progress WHERE item_id = ?',
      [documentId],
    );
    return rows.isEmpty ? null : mapReadingProgress(rows.first);
  }

  @override
  Future<void> clearProgress(int documentId) async {
    _database.connection.execute(
      'DELETE FROM reading_progress WHERE item_id = ?',
      [documentId],
    );
  }
}
