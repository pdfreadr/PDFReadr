import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../../../core/database/app_database.dart';
import '../../../domain/models/bookmark.dart';
import '../bookmark_repository.dart';

class SqliteBookmarkRepository implements BookmarkRepository {
  SqliteBookmarkRepository(this._database);

  final AppDatabase _database;

  @override
  Future<Bookmark> createBookmark({
    required int itemId,
    required String label,
    int? pageNumber,
    int? charOffset,
    String? snippet,
    Uint8List? thumbnailBytes,
  }) async {
    final now = DateTime.now().toIso8601String();
    final existing = _findExistingBookmarkRow(
      itemId: itemId,
      pageNumber: pageNumber,
      charOffset: charOffset,
    );

    if (existing != null) {
      final bookmarkId = existing['id'] as int;
      final thumbnailPath = thumbnailBytes == null
          ? existing['thumbnail_path'] as String?
          : _writeBookmarkThumbnail(
              bookmarkId: bookmarkId,
              itemId: itemId,
              pageNumber: pageNumber,
              thumbnailBytes: thumbnailBytes,
            );
      _database.connection.execute(
        '''
        UPDATE bookmarks
        SET label = ?, page_number = ?, char_offset = ?, snippet = ?, thumbnail_path = ?, updated_at = ?
        WHERE id = ?
        ''',
        [
          label,
          pageNumber,
          charOffset,
          snippet,
          thumbnailPath,
          now,
          bookmarkId,
        ],
      );
      final row = _database.connection.select(
        'SELECT * FROM bookmarks WHERE id = ?',
        [bookmarkId],
      ).single;
      return _mapBookmark(row);
    }

    _database.connection.execute(
      '''
      INSERT INTO bookmarks(item_id, label, page_number, char_offset, snippet, created_at, updated_at, thumbnail_path)
      VALUES(?, ?, ?, ?, ?, ?, ?, NULL)
      ''',
      [itemId, label, pageNumber, charOffset, snippet, now, now],
    );
    final bookmarkId =
        _database.connection
                .select('SELECT last_insert_rowid() AS id')
                .single['id']
            as int;
    if (thumbnailBytes != null) {
      final thumbnailPath = _writeBookmarkThumbnail(
        bookmarkId: bookmarkId,
        itemId: itemId,
        pageNumber: pageNumber,
        thumbnailBytes: thumbnailBytes,
      );
      _database.connection.execute(
        'UPDATE bookmarks SET thumbnail_path = ? WHERE id = ?',
        [thumbnailPath, bookmarkId],
      );
    }
    final row = _database.connection.select(
      'SELECT * FROM bookmarks WHERE id = ?',
      [bookmarkId],
    ).single;
    return _mapBookmark(row);
  }

  @override
  Future<List<Bookmark>> listBookmarksForDocument(int itemId) async {
    final rows = _database.connection.select(
      'SELECT * FROM bookmarks WHERE item_id = ? ORDER BY updated_at DESC',
      [itemId],
    );
    return rows.map(_mapBookmark).toList(growable: false);
  }

  @override
  Future<void> deleteBookmark(int bookmarkId) async {
    final rows = _database.connection.select(
      'SELECT thumbnail_path FROM bookmarks WHERE id = ?',
      [bookmarkId],
    );
    final thumbnailPath = rows.isEmpty
        ? null
        : rows.single['thumbnail_path'] as String?;
    _database.connection.execute('DELETE FROM bookmarks WHERE id = ?', [
      bookmarkId,
    ]);
    if (thumbnailPath != null && thumbnailPath.isNotEmpty) {
      final file = File(thumbnailPath);
      if (file.existsSync()) {
        file.deleteSync();
      }
    }
  }

  Bookmark _mapBookmark(Row row) {
    return Bookmark(
      id: row['id'] as int,
      itemId: row['item_id'] as int,
      label: row['label'] as String,
      pageNumber: row['page_number'] as int?,
      charOffset: row['char_offset'] as int?,
      snippet: row['snippet'] as String?,
      thumbnailPath: row['thumbnail_path'] as String?,
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
  }

  Row? _findExistingBookmarkRow({
    required int itemId,
    required int? pageNumber,
    required int? charOffset,
  }) {
    final rows = _database.connection.select(
      '''
      SELECT * FROM bookmarks
      WHERE item_id = ?
      AND ((page_number = ?) OR (page_number IS NULL AND ? IS NULL))
      AND ((char_offset = ?) OR (char_offset IS NULL AND ? IS NULL))
      LIMIT 1
      ''',
      [itemId, pageNumber, pageNumber, charOffset, charOffset],
    );
    return rows.isEmpty ? null : rows.single;
  }

  String _writeBookmarkThumbnail({
    required int bookmarkId,
    required int itemId,
    required int? pageNumber,
    required Uint8List thumbnailBytes,
  }) {
    final root = _bookmarkCacheRoot();
    if (!root.existsSync()) {
      root.createSync(recursive: true);
    }
    final pagePart = pageNumber == null ? 'na' : 'p$pageNumber';
    final path = p.join(
      root.path,
      'bookmark_${itemId}_${pagePart}_$bookmarkId.png',
    );
    File(path).writeAsBytesSync(thumbnailBytes, flush: true);
    return path;
  }

  Directory _bookmarkCacheRoot() {
    if (_database.databasePath == ':memory:') {
      return Directory(
        p.join(Directory.systemTemp.path, 'pdfreadr', 'cache', 'bookmarks'),
      );
    }
    return Directory(
      p.join(p.dirname(_database.databasePath), 'cache', 'bookmarks'),
    );
  }
}
