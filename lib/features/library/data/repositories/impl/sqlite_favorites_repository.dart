import '../../../../../core/database/app_database.dart';
import '../../../domain/models/document_item.dart';
import '../favorites_repository.dart';
import 'repository_mappers.dart';

class SqliteFavoritesRepository implements FavoritesRepository {
  SqliteFavoritesRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> setFavorite(int documentId, bool isFavorite) async {
    _database.connection.execute(
      'UPDATE document_items SET is_favorite = ?, updated_at = ? WHERE id = ?',
      [isFavorite ? 1 : 0, DateTime.now().toIso8601String(), documentId],
    );
  }

  @override
  Future<List<DocumentItem>> listFavorites({int limit = 100}) async {
    final rows = _database.connection.select(
      '''
      SELECT * FROM document_items
      WHERE is_favorite = 1
      ORDER BY COALESCE(last_opened_at, updated_at) DESC
      LIMIT ?
      ''',
      [limit],
    );
    return rows.map(mapDocumentItem).toList(growable: false);
  }
}
