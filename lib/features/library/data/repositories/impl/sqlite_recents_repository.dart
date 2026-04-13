import '../../../../../core/database/app_database.dart';
import '../../../domain/models/document_item.dart';
import '../recents_repository.dart';
import 'repository_mappers.dart';

class SqliteRecentsRepository implements RecentsRepository {
  SqliteRecentsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> noteOpened(int documentId, {DateTime? openedAt}) async {
    final timestamp = (openedAt ?? DateTime.now()).toIso8601String();

    _database.transaction(() {
      _database.connection.execute(
        '''
        INSERT INTO recent_documents(item_id, opened_at)
        VALUES(?, ?)
        ON CONFLICT(item_id) DO UPDATE SET opened_at = excluded.opened_at
        ''',
        [documentId, timestamp],
      );

      _database.connection.execute(
        '''
        UPDATE document_items
        SET
          last_opened_at = ?,
          open_count = open_count + 1,
          updated_at = ?
        WHERE id = ?
        ''',
        [timestamp, timestamp, documentId],
      );
    });
  }

  @override
  Future<List<DocumentItem>> listRecentDocuments({int limit = 50}) async {
    final rows = _database.connection.select(
      '''
      SELECT d.*
      FROM recent_documents r
      INNER JOIN document_items d ON d.id = r.item_id
      ORDER BY r.opened_at DESC
      LIMIT ?
      ''',
      [limit],
    );
    return rows.map(mapDocumentItem).toList(growable: false);
  }

  @override
  Future<void> clearAll() async {
    _database.connection.execute('DELETE FROM recent_documents');
    _database.connection.execute(
      '''
      UPDATE document_items
      SET
        last_opened_at = NULL,
        open_count = 0,
        updated_at = ?
      ''',
      [DateTime.now().toIso8601String()],
    );
  }
}
