import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'dart:typed_data';

import 'package:pdfreadr/core/database/app_database.dart';
import 'package:pdfreadr/features/library/data/models/document_record_input.dart';
import 'package:pdfreadr/features/library/data/repositories/document_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/impl/sqlite_bookmark_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/impl/sqlite_document_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/impl/sqlite_favorites_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/impl/sqlite_reading_progress_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/impl/sqlite_recents_repository.dart';
import 'package:pdfreadr/features/library/domain/models/document_type.dart';
import 'package:pdfreadr/features/library/domain/models/reading_progress.dart';

void main() {
  late AppDatabase database;
  late SqliteDocumentRepository documentRepository;
  late SqliteFavoritesRepository favoritesRepository;
  late SqliteRecentsRepository recentsRepository;
  late SqliteReadingProgressRepository progressRepository;
  late SqliteBookmarkRepository bookmarkRepository;

  setUp(() {
    database = AppDatabase.inMemory();
    documentRepository = SqliteDocumentRepository(database);
    favoritesRepository = SqliteFavoritesRepository(database);
    recentsRepository = SqliteRecentsRepository(database);
    progressRepository = SqliteReadingProgressRepository(database);
    bookmarkRepository = SqliteBookmarkRepository(database);
  });

  tearDown(() {
    database.close();
  });

  Future<int> seedDocument({
    required String path,
    required String fileName,
    bool isHidden = false,
    String? fingerprint,
  }) async {
    final doc = await documentRepository.upsertDocument(
      DocumentRecordInput(
        libraryFolderId: null,
        filePath: path,
        fileName: fileName,
        fileType: DocumentType.pdf,
        fileSize: 2048,
        modifiedAt: DateTime.utc(2026, 2, 1),
        detectedTitle: fileName.replaceAll('.pdf', ''),
        fileFingerprint: fingerprint,
        isHidden: isHidden,
      ),
    );
    return doc.id;
  }

  test(
    'upsert, title override, and relocate by fingerprint work for PDFs',
    () async {
      final id = await seedDocument(
        path: '/tmp/berachos.pdf',
        fileName: 'berachos.pdf',
        fingerprint: 'pdf-file-1',
      );

      await documentRepository.updateTitleOverride(id, 'Berachos Override');
      final updated = await documentRepository.getById(id);
      expect(updated?.effectiveTitle, 'Berachos Override');

      final relocated = await documentRepository.relocateByFingerprint(
        fingerprint: 'pdf-file-1',
        newPath: '/tmp/moved/berachos.pdf',
      );
      expect(relocated, isTrue);
      expect(
        (await documentRepository.getById(id))?.filePath,
        p.normalize('/tmp/moved/berachos.pdf'),
      );
    },
  );

  test('favorites, recents, progress, and bookmarks persist', () async {
    final id = await seedDocument(
      path: '/tmp/tosfos.pdf',
      fileName: 'tosfos.pdf',
    );

    await favoritesRepository.setFavorite(id, true);
    final favorites = await favoritesRepository.listFavorites();
    expect(favorites.single.id, id);

    await recentsRepository.noteOpened(
      id,
      openedAt: DateTime.utc(2026, 2, 3, 10),
    );
    final recents = await recentsRepository.listRecentDocuments();
    expect(recents.single.id, id);
    expect(recents.single.openCount, 1);

    await progressRepository.saveProgress(
      ReadingProgress(
        itemId: id,
        progressType: 'pdf_page',
        pageNumber: 17,
        zoomLevel: 1.2,
        viewMode: 'fit_width',
        updatedAt: DateTime.utc(2026, 2, 3, 11),
      ),
    );
    final progress = await progressRepository.getProgress(id);
    expect(progress?.pageNumber, 17);
    expect(progress?.zoomLevel, 1.2);

    final bookmark = await bookmarkRepository.createBookmark(
      itemId: id,
      label: 'Important',
      pageNumber: 17,
      snippet: 'Sample',
      thumbnailBytes: Uint8List.fromList(const [1, 2, 3]),
    );
    final bookmarks = await bookmarkRepository.listBookmarksForDocument(id);
    expect(bookmarks.map((item) => item.id), contains(bookmark.id));
    expect(bookmarks.single.thumbnailPath, isNotNull);
  });

  test('bookmarking the same page updates the existing bookmark', () async {
    final id = await seedDocument(path: '/tmp/one.pdf', fileName: 'one.pdf');

    final first = await bookmarkRepository.createBookmark(
      itemId: id,
      label: 'Page 4',
      pageNumber: 4,
      snippet: 'First',
    );
    final second = await bookmarkRepository.createBookmark(
      itemId: id,
      label: 'Chapter heading',
      pageNumber: 4,
      snippet: 'Page 4',
    );
    final bookmarks = await bookmarkRepository.listBookmarksForDocument(id);

    expect(bookmarks, hasLength(1));
    expect(second.id, first.id);
    expect(bookmarks.single.label, 'Chapter heading');
    expect(bookmarks.single.snippet, 'Page 4');
  });

  test('document query filters hidden rows', () async {
    await seedDocument(path: '/tmp/visible.pdf', fileName: 'visible.pdf');
    await seedDocument(
      path: '/tmp/hidden.pdf',
      fileName: 'hidden.pdf',
      isHidden: true,
    );

    final visibleOnly = await documentRepository.listDocuments();
    final includingHidden = await documentRepository.listDocuments(
      query: const DocumentQuery(includeHidden: true),
    );

    expect(visibleOnly.length, 1);
    expect(includingHidden.length, 2);
  });
}
