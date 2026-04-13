import '../../domain/models/document_item.dart';

abstract class FavoritesRepository {
  Future<void> setFavorite(int documentId, bool isFavorite);
  Future<List<DocumentItem>> listFavorites({int limit = 100});
}
