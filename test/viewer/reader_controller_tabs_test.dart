import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:pdfreadr/core/database/app_database.dart';
import 'package:pdfreadr/core/services/settings_service.dart';
import 'package:pdfreadr/features/library/data/models/document_record_input.dart';
import 'package:pdfreadr/features/library/data/repositories/bookmark_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/document_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/favorites_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/reading_progress_repository.dart';
import 'package:pdfreadr/features/library/data/repositories/recents_repository.dart';
import 'package:pdfreadr/features/library/domain/models/bookmark.dart';
import 'package:pdfreadr/features/library/domain/models/document_item.dart';
import 'package:pdfreadr/features/library/domain/models/document_type.dart';
import 'package:pdfreadr/features/library/domain/models/reading_progress.dart';
import 'package:pdfreadr/features/library/domain/models/search_availability_status.dart';
import 'package:pdfreadr/features/settings/application/settings_controller.dart';
import 'package:pdfreadr/features/viewer/application/controllers/reader_controller.dart';
import 'package:pdfreadr/features/viewer/application/models/pdf_view_fit_mode.dart';
import 'package:pdfreadr/features/viewer/application/models/pdf_document_annotation.dart';
import 'package:pdfreadr/features/viewer/data/repositories/pdf_annotation_repository.dart';

void main() {
  late ReaderController controller;
  late _FakeDocumentRepository documents;
  late AppDatabase settingsDatabase;
  late SettingsController settingsController;
  Directory? tempDir;

  setUp(() {
    documents = _FakeDocumentRepository();
    settingsDatabase = AppDatabase.inMemory();
    settingsController = SettingsController(SettingsService(settingsDatabase));
    controller = ReaderController(
      documents,
      _FakeRecentsRepository(),
      _FakeFavoritesRepository(documents),
      _FakeReadingProgressRepository(),
      _FakeBookmarkRepository(),
      _FakePdfAnnotationRepository(),
      settingsController,
    );
  });

  tearDown(() async {
    controller.dispose();
    settingsDatabase.close();
    if (tempDir != null && await tempDir!.exists()) {
      await tempDir!.delete(recursive: true);
    }
  });

  test(
    'opening the same file focuses the existing tab instead of duplicating it',
    () async {
      tempDir = await Directory.systemTemp.createTemp('reader-tabs-');
      final file = File('${tempDir!.path}/one.pdf')..writeAsStringSync('alpha');
      final document = documents.seedFromFile(file, id: 1);

      await controller.openDocument(document);
      await controller.openDocument(document);

      expect(controller.state.sessions, hasLength(1));
      expect(controller.state.activeReaderState.document?.filePath, file.path);
    },
  );

  test('switching tabs preserves each tab state', () async {
    tempDir = await Directory.systemTemp.createTemp('reader-state-');
    final firstFile = File('${tempDir!.path}/one.pdf')
      ..writeAsStringSync('alpha\nbeta');
    final secondFile = File('${tempDir!.path}/two.pdf')
      ..writeAsStringSync('gamma\ndelta');
    final first = documents.seedFromFile(firstFile, id: 1);
    final second = documents.seedFromFile(secondFile, id: 2);

    await controller.openDocument(first);
    controller.updatePdfViewport(
      pageNumber: 4,
      zoomLevel: 1.35,
      fitMode: PdfViewFitMode.custom,
      persist: false,
    );

    await controller.openDocument(second);
    controller.updatePdfViewport(
      pageNumber: 9,
      zoomLevel: 0.9,
      fitMode: PdfViewFitMode.fitPage,
      persist: false,
    );

    controller.activatePreviousTab();

    expect(controller.state.activeReaderState.document?.id, 1);
    expect(controller.state.activeReaderState.pdfPageNumber, 4);
    expect(controller.state.activeReaderState.pdfZoomLevel, 1.35);
    expect(
      controller.state.activeReaderState.pdfFitMode,
      PdfViewFitMode.custom,
    );
  });

  test('closed tabs can be reopened', () async {
    tempDir = await Directory.systemTemp.createTemp('reader-reopen-');
    final file = File('${tempDir!.path}/one.pdf')..writeAsStringSync('alpha');
    final document = documents.seedFromFile(file, id: 1);

    await controller.openDocument(document);
    await controller.closeActiveTab();

    expect(controller.state.sessions, isEmpty);

    await controller.reopenLastClosedTab();

    expect(controller.state.sessions, hasLength(1));
    expect(controller.state.activeReaderState.document?.filePath, file.path);
  });

  test('reader fullscreen stays enabled when switching tabs', () async {
    tempDir = await Directory.systemTemp.createTemp('reader-fullscreen-');
    final firstFile = File('${tempDir!.path}/one.pdf')
      ..writeAsStringSync('one');
    final secondFile = File('${tempDir!.path}/two.pdf')
      ..writeAsStringSync('two');
    final first = documents.seedFromFile(firstFile, id: 11);
    final second = documents.seedFromFile(secondFile, id: 12);

    await controller.openDocument(first);
    await controller.openDocument(second);
    await controller.setReaderFullscreen(true);

    controller.activatePreviousTab();

    expect(controller.state.activeReaderState.document?.id, 11);
    expect(controller.state.readerFullscreen, isTrue);
  });

  test(
    'restored background tabs stay lightweight until activation',
    () async {
      tempDir = await Directory.systemTemp.createTemp('reader-restore-');
      final file = File('${tempDir!.path}/restored.pdf')
        ..writeAsStringSync('%PDF-1.4');
      final document = documents.seedFromFile(file, id: 7);

      await controller.restoreDocumentTab(document, makeActive: false);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(controller.state.sessions, hasLength(1));
      expect(
        controller.state.sessions.single.readerState.hasHydratedContent,
        isFalse,
      );
      expect(controller.state.sessions.single.readerState.isLoading, isFalse);

      controller.activateTab(controller.state.sessions.single.id);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(
        controller.state.sessions.single.readerState.hasHydratedContent,
        isTrue,
      );
    },
  );

  test('opening a txt document hydrates text content for viewing', () async {
    tempDir = await Directory.systemTemp.createTemp('reader-text-');
    final file = File('${tempDir!.path}/notes.txt')
      ..writeAsStringSync('line one\nline two');
    final document = documents.seedFromFile(
      file,
      id: 8,
      fileType: DocumentType.txt,
    );

    await controller.openDocument(document);

    expect(controller.state.sessions, hasLength(1));
    expect(
      controller.state.activeReaderState.document?.fileType,
      DocumentType.txt,
    );
    expect(controller.state.activeReaderState.text, contains('line one'));
    expect(controller.state.activeReaderState.hasHydratedContent, isTrue);
  });

  test(
    'searching a txt document tracks matching lines and active match',
    () async {
      tempDir = await Directory.systemTemp.createTemp('reader-text-search-');
      final file = File('${tempDir!.path}/notes.txt')
        ..writeAsStringSync('alpha\nbeta alpha\ngamma\nALPHA');
      final document = documents.seedFromFile(
        file,
        id: 9,
        fileType: DocumentType.txt,
      );

      await controller.openDocument(document);
      controller.searchTextDocument('alpha');

      expect(controller.state.activeReaderState.inFileQuery, 'alpha');
      expect(controller.state.activeReaderState.matchedLines, [0, 1, 3]);
      expect(controller.state.activeReaderState.currentMatchIndex, 0);

      controller.advanceTextMatch(1);
      expect(controller.state.activeReaderState.currentMatchIndex, 1);

      controller.advanceTextMatch(-1);
      expect(controller.state.activeReaderState.currentMatchIndex, 0);
    },
  );

  test('clearing txt search resets the search state', () async {
    tempDir = await Directory.systemTemp.createTemp(
      'reader-text-search-clear-',
    );
    final file = File('${tempDir!.path}/notes.txt')
      ..writeAsStringSync('alpha\nbeta alpha');
    final document = documents.seedFromFile(
      file,
      id: 10,
      fileType: DocumentType.txt,
    );

    await controller.openDocument(document);
    controller.searchTextDocument('alpha');
    controller.searchTextDocument(' ');

    expect(controller.state.activeReaderState.inFileQuery, isEmpty);
    expect(controller.state.activeReaderState.matchedLines, isEmpty);
    expect(controller.state.activeReaderState.currentMatchIndex, -1);
  });
}

class _FakeDocumentRepository implements DocumentRepository {
  final Map<int, DocumentItem> _byId = {};
  final Map<String, int> _pathToId = {};

  DocumentItem seedFromFile(
    File file, {
    required int id,
    DocumentType fileType = DocumentType.pdf,
  }) {
    final now = DateTime(2026, 1, 1);
    final item = DocumentItem(
      id: id,
      filePath: file.path,
      fileName: file.uri.pathSegments.last,
      fileType: fileType,
      fileSize: file.lengthSync(),
      modifiedAt: file.lastModifiedSync(),
      createdAt: now,
      updatedAt: now,
      detectedTitle: file.uri.pathSegments.last.split('.').first,
      searchAvailability: SearchAvailabilityStatus.unavailable,
    );
    _byId[id] = item;
    _pathToId[file.path] = id;
    return item;
  }

  @override
  Future<void> deleteByFolder(int folderId) async {}

  @override
  Future<void> deleteDocument(int documentId) async {
    final item = _byId.remove(documentId);
    if (item != null) {
      _pathToId.remove(item.filePath);
    }
  }

  @override
  Future<DocumentItem?> getById(int id) async => _byId[id];

  @override
  Future<DocumentItem?> getByPath(String filePath) async {
    final id = _pathToId[filePath];
    return id == null ? null : _byId[id];
  }

  @override
  Future<List<DocumentItem>> listDocuments({
    DocumentQuery query = const DocumentQuery(),
  }) async => _byId.values.toList(growable: false);

  @override
  Future<void> markMissingByPaths({
    required int folderId,
    required Set<String> missingPaths,
    DateTime? missingSince,
  }) async {}

  @override
  Future<void> markSeen({required int documentId, DateTime? seenAt}) async {}

  @override
  Future<bool> relocateByFingerprint({
    required String fingerprint,
    required String newPath,
    int? folderId,
  }) async => false;

  @override
  Future<void> updatePageCount(int documentId, int? pageCount) async {
    final item = _byId[documentId];
    if (item == null) {
      return;
    }
    _byId[documentId] = DocumentItem(
      id: item.id,
      libraryFolderId: item.libraryFolderId,
      filePath: item.filePath,
      fileName: item.fileName,
      fileType: item.fileType,
      fileSize: item.fileSize,
      modifiedAt: item.modifiedAt,
      createdAt: item.createdAt,
      updatedAt: item.updatedAt,
      titleOverride: item.titleOverride,
      detectedTitle: item.detectedTitle,
      lastOpenedAt: item.lastOpenedAt,
      pageCount: pageCount,
      pathHash: item.pathHash,
      fileFingerprint: item.fileFingerprint,
      contentFingerprint: item.contentFingerprint,
      firstIndexedAt: item.firstIndexedAt,
      lastSeenAt: item.lastSeenAt,
      missingSince: item.missingSince,
      openCount: item.openCount,
      isMissing: item.isMissing,
      isHidden: item.isHidden,
      isArchived: item.isArchived,
      isFavorite: item.isFavorite,
      searchAvailability: item.searchAvailability,
    );
  }

  @override
  Future<void> updateTitleOverride(
    int documentId,
    String? titleOverride,
  ) async {}

  @override
  Future<DocumentItem> upsertDocument(DocumentRecordInput input) async {
    final existingId = _pathToId[input.filePath];
    final id = existingId ?? (_byId.length + 1);
    final now = DateTime(2026, 1, 1);
    final item = DocumentItem(
      id: id,
      libraryFolderId: input.libraryFolderId,
      filePath: input.filePath,
      fileName: input.fileName,
      fileType: input.fileType,
      fileSize: input.fileSize,
      modifiedAt: input.modifiedAt,
      createdAt: now,
      updatedAt: now,
      titleOverride: input.titleOverride,
      detectedTitle: input.detectedTitle,
      pageCount: input.pageCount,
      pathHash: input.pathHash,
      fileFingerprint: input.fileFingerprint,
      contentFingerprint: input.contentFingerprint,
      isHidden: input.isHidden,
      isArchived: input.isArchived,
      isFavorite: input.isFavorite,
      searchAvailability: input.searchAvailability,
    );
    _byId[id] = item;
    _pathToId[input.filePath] = id;
    return item;
  }
}

class _FakeRecentsRepository implements RecentsRepository {
  @override
  Future<void> clearAll() async {}

  @override
  Future<List<DocumentItem>> listRecentDocuments({int limit = 50}) async =>
      const [];

  @override
  Future<void> noteOpened(int documentId, {DateTime? openedAt}) async {}
}

class _FakeFavoritesRepository implements FavoritesRepository {
  _FakeFavoritesRepository(this._documents);

  final _FakeDocumentRepository _documents;

  @override
  Future<List<DocumentItem>> listFavorites({int limit = 100}) async => const [];

  @override
  Future<void> setFavorite(int documentId, bool isFavorite) async {
    final item = await _documents.getById(documentId);
    if (item == null) {
      return;
    }
    _documents._byId[documentId] = DocumentItem(
      id: item.id,
      libraryFolderId: item.libraryFolderId,
      filePath: item.filePath,
      fileName: item.fileName,
      fileType: item.fileType,
      fileSize: item.fileSize,
      modifiedAt: item.modifiedAt,
      createdAt: item.createdAt,
      updatedAt: item.updatedAt,
      titleOverride: item.titleOverride,
      detectedTitle: item.detectedTitle,
      lastOpenedAt: item.lastOpenedAt,
      pageCount: item.pageCount,
      pathHash: item.pathHash,
      fileFingerprint: item.fileFingerprint,
      contentFingerprint: item.contentFingerprint,
      firstIndexedAt: item.firstIndexedAt,
      lastSeenAt: item.lastSeenAt,
      missingSince: item.missingSince,
      openCount: item.openCount,
      isMissing: item.isMissing,
      isHidden: item.isHidden,
      isArchived: item.isArchived,
      isFavorite: isFavorite,
      searchAvailability: item.searchAvailability,
    );
  }
}

class _FakeReadingProgressRepository implements ReadingProgressRepository {
  final Map<int, ReadingProgress> _entries = {};

  @override
  Future<void> clearProgress(int documentId) async {
    _entries.remove(documentId);
  }

  @override
  Future<ReadingProgress?> getProgress(int documentId) async =>
      _entries[documentId];

  @override
  Future<void> saveProgress(ReadingProgress progress) async {
    _entries[progress.itemId] = progress;
  }
}

class _FakeBookmarkRepository implements BookmarkRepository {
  final Map<int, List<Bookmark>> _entries = {};
  int _nextId = 1;

  @override
  Future<Bookmark> createBookmark({
    required int itemId,
    required String label,
    int? pageNumber,
    int? charOffset,
    String? snippet,
    Uint8List? thumbnailBytes,
  }) async {
    final now = DateTime(2026, 1, 1);
    final bookmark = Bookmark(
      id: _nextId++,
      itemId: itemId,
      label: label,
      pageNumber: pageNumber,
      charOffset: charOffset,
      snippet: snippet,
      thumbnailPath: null,
      createdAt: now,
      updatedAt: now,
    );
    final list = _entries.putIfAbsent(itemId, () => []);
    list.removeWhere(
      (item) => item.pageNumber == pageNumber && item.charOffset == charOffset,
    );
    list.insert(0, bookmark);
    return bookmark;
  }

  @override
  Future<void> deleteBookmark(int bookmarkId) async {
    for (final list in _entries.values) {
      list.removeWhere((item) => item.id == bookmarkId);
    }
  }

  @override
  Future<List<Bookmark>> listBookmarksForDocument(int itemId) async =>
      List<Bookmark>.from(_entries[itemId] ?? const []);
}

class _FakePdfAnnotationRepository implements PdfAnnotationRepository {
  final Map<String, List<PdfDocumentAnnotation>> _items =
      <String, List<PdfDocumentAnnotation>>{};

  @override
  Future<List<PdfDocumentAnnotation>> loadAnnotationsForDocument(
    String filePath,
  ) async {
    return _items[filePath] ?? const <PdfDocumentAnnotation>[];
  }

  @override
  Future<void> saveAnnotationsForDocument(
    String filePath,
    List<PdfDocumentAnnotation> annotations,
  ) async {
    _items[filePath] = annotations;
  }
}
