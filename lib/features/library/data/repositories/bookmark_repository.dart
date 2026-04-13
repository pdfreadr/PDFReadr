import 'dart:typed_data';

import '../../domain/models/bookmark.dart';

abstract class BookmarkRepository {
  Future<Bookmark> createBookmark({
    required int itemId,
    required String label,
    int? pageNumber,
    int? charOffset,
    String? snippet,
    Uint8List? thumbnailBytes,
  });

  Future<List<Bookmark>> listBookmarksForDocument(int itemId);
  Future<void> deleteBookmark(int bookmarkId);
}
