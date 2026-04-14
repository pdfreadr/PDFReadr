import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../library/data/repositories/bookmark_repository.dart';
import '../../../library/data/repositories/document_repository.dart';
import '../../../library/data/repositories/favorites_repository.dart';
import '../../../library/data/repositories/reading_progress_repository.dart';
import '../../../library/data/repositories/recents_repository.dart';
import '../../../library/domain/models/bookmark.dart';
import '../../../library/domain/models/document_item.dart';
import '../../../library/domain/models/document_type.dart';
import '../../../library/domain/models/reading_progress.dart';
import '../../../settings/application/settings_controller.dart';
import '../../../settings/domain/models/app_settings.dart';
import '../../data/repositories/pdf_annotation_repository.dart';
import '../models/document_tab_session.dart';
import '../models/pdf_document_annotation.dart';
import '../models/pdf_interaction_mode.dart';
import '../models/pdf_view_fit_mode.dart';
import '../models/reader_state.dart';
import '../models/reader_workspace_state.dart';

class ReaderController extends StateNotifier<ReaderWorkspaceState> {
  ReaderController(
    this._documents,
    this._recents,
    this._favorites,
    this._progress,
    this._bookmarks,
    this._annotations,
    this._settings,
  ) : super(const ReaderWorkspaceState());

  final DocumentRepository _documents;
  final RecentsRepository _recents;
  final FavoritesRepository _favorites;
  final ReadingProgressRepository _progress;
  final BookmarkRepository _bookmarks;
  final PdfAnnotationRepository _annotations;
  final SettingsController _settings;

  final Map<String, Timer> _pdfProgressDebounce = {};
  final Set<String> _sessionLoadsInFlight = <String>{};
  final Map<String, _PdfAnnotationHistory> _annotationHistory = {};
  int _nextSessionId = 1;

  @override
  void dispose() {
    for (final timer in _pdfProgressDebounce.values) {
      timer.cancel();
    }
    for (final session in state.sessions) {
      unawaited(_persistPdfProgressNow(session.id));
      unawaited(_persistTextProgressNow(session.id));
    }
    _pdfProgressDebounce.clear();
    super.dispose();
  }

  Future<void> openDocument(
    DocumentItem document, {
    int? preferredPageNumber,
  }) async {
    await _openResolvedDocument(
      document,
      preferredPageNumber: preferredPageNumber,
      makeActive: true,
      hydrateImmediately: true,
    );
  }

  Future<void> restoreDocumentTab(
    DocumentItem document, {
    bool makeActive = false,
  }) async {
    await _openResolvedDocument(
      document,
      makeActive: makeActive,
      hydrateImmediately: makeActive,
      warmInBackground: false,
    );
  }

  Future<void> _openResolvedDocument(
    DocumentItem document, {
    int? preferredPageNumber,
    required bool makeActive,
    required bool hydrateImmediately,
    bool warmInBackground = false,
  }) async {
    final existing = _findSessionByPath(document.filePath);
    if (existing != null) {
      state = state.copyWith(
        activeSessionId: makeActive ? existing.id : state.activeSessionId,
      );
      if (preferredPageNumber != null &&
          document.fileType == DocumentType.pdf) {
        _updateSession(
          existing.id,
          existing.readerState.copyWith(
            pdfPageNumber: math.max(1, preferredPageNumber),
            pdfFitMode: PdfViewFitMode.fitWidth,
          ),
        );
      }
      if (makeActive || warmInBackground) {
        await _ensureSessionHydrated(existing.id);
      }
      return;
    }

    final sessionId = 'tab-${_nextSessionId++}';
    final initialState = _buildInitialReaderState(
      document,
      preferredPageNumber: preferredPageNumber,
      isLoading: hydrateImmediately,
    );

    state = state.copyWith(
      sessions: [
        ...state.sessions,
        DocumentTabSession(id: sessionId, readerState: initialState),
      ],
      activeSessionId: makeActive ? sessionId : state.activeSessionId,
    );

    if (!hydrateImmediately) {
      if (warmInBackground) {
        await _ensureSessionHydrated(sessionId);
      }
      return;
    }

    await _loadSession(
      sessionId,
      document,
      preferredPageNumber: preferredPageNumber,
    );
  }

  ReaderState _buildInitialReaderState(
    DocumentItem document, {
    int? preferredPageNumber,
    required bool isLoading,
  }) {
    return ReaderState(
      document: document,
      text: '',
      isLoading: isLoading,
      hasHydratedContent: false,
      inFileQuery: '',
      matchedLines: const [],
      currentMatchIndex: -1,
      scrollOffset: 0,
      bookmarks: const [],
      pdfPageNumber: preferredPageNumber != null
          ? math.max(1, preferredPageNumber)
          : 1,
      pdfPageCount: document.pageCount,
      pdfZoomLevel: _defaultPdfZoomLevel(),
      pdfFitMode: preferredPageNumber != null
          ? PdfViewFitMode.fitWidth
          : _defaultPdfFitMode(),
      pdfInteractionMode: PdfInteractionMode.textSelection,
    );
  }

  Future<void> closeDocument() => closeActiveTab();

  void updateTextView({
    double? fontSize,
    double? lineSpacing,
    double? textColumnWidth,
    String? textFontFamily,
    bool clearTextFontFamily = false,
    double? scrollOffset,
  }) {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null ||
        document == null ||
        document.fileType != DocumentType.txt) {
      return;
    }

    _updateSession(
      session.id,
      session.readerState.copyWith(
        fontSize: fontSize,
        lineSpacing: lineSpacing,
        textColumnWidth: textColumnWidth,
        textFontFamily: textFontFamily,
        clearTextFontFamily: clearTextFontFamily,
        scrollOffset: scrollOffset,
      ),
    );
  }

  void searchTextDocument(String query) {
    final session = state.activeSession;
    final readerState = session?.readerState;
    final text = readerState?.text;
    final document = readerState?.document;
    if (session == null ||
        readerState == null ||
        document == null ||
        document.fileType != DocumentType.txt) {
      return;
    }

    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _updateSession(
        session.id,
        readerState.copyWith(
          inFileQuery: '',
          matchedLines: const [],
          currentMatchIndex: -1,
        ),
      );
      return;
    }

    final normalizedQuery = trimmed.toLowerCase();
    final lines = text!.split('\n');
    final matches = <int>[];
    for (var index = 0; index < lines.length; index++) {
      if (lines[index].toLowerCase().contains(normalizedQuery)) {
        matches.add(index);
      }
    }

    _updateSession(
      session.id,
      readerState.copyWith(
        inFileQuery: trimmed,
        matchedLines: List.unmodifiable(matches),
        currentMatchIndex: matches.isEmpty ? -1 : 0,
      ),
    );
  }

  void advanceTextMatch(int delta) {
    final session = state.activeSession;
    final readerState = session?.readerState;
    final document = readerState?.document;
    if (session == null ||
        readerState == null ||
        document == null ||
        document.fileType != DocumentType.txt) {
      return;
    }

    final matches = readerState.matchedLines;
    if (matches.isEmpty) {
      return;
    }

    final currentIndex = readerState.currentMatchIndex < 0
        ? 0
        : readerState.currentMatchIndex;
    final nextIndex = (currentIndex + delta) % matches.length;
    _updateSession(
      session.id,
      readerState.copyWith(
        currentMatchIndex: nextIndex < 0 ? matches.length - 1 : nextIndex,
      ),
    );
  }

  Future<void> closeActiveTab() async {
    final active = state.activeSession;
    if (active == null) {
      return;
    }
    await _closeTabById(active.id);
  }

  Future<void> closeTab(String sessionId) async {
    await _closeTabById(sessionId);
  }

  Future<void> closeOtherTabs(String sessionId) async {
    final keep = state.sessions
        .where((item) => item.id == sessionId)
        .toList(growable: false);
    if (keep.isEmpty) {
      return;
    }

    final recentlyClosed = [
      ...state.sessions.where((item) => item.id != sessionId),
      ...state.recentlyClosed,
    ].take(12).toList(growable: false);

    for (final session in state.sessions.where(
      (item) => item.id != sessionId,
    )) {
      await _disposeTabResources(session.id);
    }

    state = state.copyWith(
      sessions: keep,
      activeSessionId: sessionId,
      recentlyClosed: recentlyClosed,
    );
  }

  Future<void> closeAllTabs() async {
    for (final session in state.sessions) {
      await _disposeTabResources(session.id);
    }

    state = state.copyWith(
      sessions: const [],
      clearActiveSessionId: true,
      recentlyClosed: [
        ...state.sessions,
        ...state.recentlyClosed,
      ].take(12).toList(growable: false),
      readerFullscreen: false,
    );
  }

  Future<void> reopenLastClosedTab() async {
    if (state.recentlyClosed.isEmpty) {
      return;
    }

    final reopened = state.recentlyClosed.first;
    final filePath = reopened.readerState.document?.filePath;
    if (filePath != null && _findSessionByPath(filePath) != null) {
      state = state.copyWith(
        activeSessionId: _findSessionByPath(filePath)!.id,
        recentlyClosed: state.recentlyClosed.skip(1).toList(growable: false),
      );
      return;
    }

    state = state.copyWith(
      sessions: [...state.sessions, reopened],
      activeSessionId: reopened.id,
      recentlyClosed: state.recentlyClosed.skip(1).toList(growable: false),
    );
    unawaited(_ensureSessionHydrated(reopened.id));

    final document = reopened.readerState.document;
    if (document != null && !await File(document.filePath).exists()) {
      _updateSession(
        reopened.id,
        reopened.readerState.copyWith(
          isLoading: false,
          error: 'The file is no longer available at:\n${document.filePath}',
        ),
      );
    }
  }

  void activateTab(String sessionId) {
    if (state.sessions.any((item) => item.id == sessionId)) {
      unawaited(_persistActivePdfProgressNow());
      state = state.copyWith(activeSessionId: sessionId);
      unawaited(_ensureSessionHydrated(sessionId));
    }
  }

  void activateNextTab() {
    if (state.sessions.length < 2 || state.activeSession == null) {
      return;
    }
    final index = state.sessions.indexWhere(
      (item) => item.id == state.activeSessionId,
    );
    final nextIndex = (index + 1) % state.sessions.length;
    unawaited(_persistActivePdfProgressNow());
    state = state.copyWith(activeSessionId: state.sessions[nextIndex].id);
    unawaited(_ensureSessionHydrated(state.sessions[nextIndex].id));
  }

  void activatePreviousTab() {
    if (state.sessions.length < 2 || state.activeSession == null) {
      return;
    }
    final index = state.sessions.indexWhere(
      (item) => item.id == state.activeSessionId,
    );
    final nextIndex = index <= 0 ? state.sessions.length - 1 : index - 1;
    unawaited(_persistActivePdfProgressNow());
    state = state.copyWith(activeSessionId: state.sessions[nextIndex].id);
    unawaited(_ensureSessionHydrated(state.sessions[nextIndex].id));
  }

  Future<void> reorderTab(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= state.sessions.length) {
      return;
    }
    var targetIndex = newIndex;
    if (targetIndex > oldIndex) {
      targetIndex -= 1;
    }
    targetIndex = targetIndex.clamp(0, state.sessions.length - 1);
    if (targetIndex == oldIndex) {
      return;
    }

    await _persistActivePdfProgressNow();
    final reordered = state.sessions.toList(growable: true);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(targetIndex, moved);
    state = state.copyWith(sessions: List.unmodifiable(reordered));
  }

  Future<void> registerPdfDocumentReady(int pageCount) async {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null ||
        document == null ||
        document.fileType != DocumentType.pdf) {
      return;
    }

    _updateSession(
      session.id,
      session.readerState.copyWith(
        pdfPageCount: pageCount,
        isLoading: false,
        clearError: true,
      ),
    );

    if (document.pageCount != pageCount) {
      await _documents.updatePageCount(document.id, pageCount);
    }
  }

  void jumpToPdfPage(int pageNumber) {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null ||
        document == null ||
        document.fileType != DocumentType.pdf) {
      return;
    }

    final maxPage = session.readerState.pdfPageCount ?? pageNumber;
    _updateSession(
      session.id,
      session.readerState.copyWith(
        pdfPageNumber: pageNumber.clamp(1, math.max(1, maxPage)),
      ),
    );
  }

  void updatePdfViewport({
    int? pageNumber,
    int? pageCount,
    double? zoomLevel,
    PdfViewFitMode? fitMode,
    bool? canCopySelection,
    bool? hasSelectedText,
    bool persist = true,
  }) {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null ||
        document == null ||
        document.fileType != DocumentType.pdf) {
      return;
    }

    final nextState = session.readerState.copyWith(
      pdfPageNumber: pageNumber ?? session.readerState.pdfPageNumber,
      pdfPageCount: pageCount ?? session.readerState.pdfPageCount,
      pdfZoomLevel: zoomLevel ?? session.readerState.pdfZoomLevel,
      pdfFitMode: fitMode ?? session.readerState.pdfFitMode,
      pdfCanCopySelection:
          canCopySelection ?? session.readerState.pdfCanCopySelection,
      pdfHasSelectedText:
          hasSelectedText ?? session.readerState.pdfHasSelectedText,
    );
    if (nextState.pdfPageNumber == session.readerState.pdfPageNumber &&
        nextState.pdfPageCount == session.readerState.pdfPageCount &&
        nextState.pdfZoomLevel == session.readerState.pdfZoomLevel &&
        nextState.pdfFitMode == session.readerState.pdfFitMode &&
        nextState.pdfCanCopySelection ==
            session.readerState.pdfCanCopySelection &&
        nextState.pdfHasSelectedText ==
            session.readerState.pdfHasSelectedText) {
      return;
    }
    _updateSession(session.id, nextState);

    if (!persist) {
      return;
    }
    if (!_settings.settings.rememberReadingPosition) {
      return;
    }

    _schedulePdfProgressSave(session.id);
  }

  Future<void> setPdfInteractionMode(PdfInteractionMode mode) async {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null ||
        document == null ||
        document.fileType != DocumentType.pdf) {
      return;
    }
    final nextMode = PdfInteractionMode.textSelection;
    _updateSession(
      session.id,
      session.readerState.copyWith(
        pdfInteractionMode: nextMode,
        pdfHasSelectedText: session.readerState.pdfHasSelectedText,
      ),
    );
  }

  Future<void> toggleDistractionFree() async {
    final session = state.activeSession;
    if (session == null) {
      return;
    }
    _updateSession(
      session.id,
      session.readerState.copyWith(
        distractionFree: !session.readerState.distractionFree,
      ),
    );
  }

  Future<void> toggleReaderFullscreen() async {
    if (state.activeSession == null) {
      return;
    }
    await setReaderFullscreen(!state.readerFullscreen);
  }

  Future<void> setReaderFullscreen(bool enabled) async {
    if (state.activeSession == null || state.readerFullscreen == enabled) {
      return;
    }
    state = state.copyWith(readerFullscreen: enabled);
  }

  Future<void> toggleFavorite() async {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null || document == null) {
      return;
    }
    final next = !session.readerState.isFavorite;
    await _favorites.setFavorite(document.id, next);
    final refreshed = await _documents.getById(document.id) ?? document;
    _updateSession(
      session.id,
      session.readerState.copyWith(document: refreshed),
    );
  }

  Future<void> addBookmark({
    String? label,
    String? snippet,
    Uint8List? thumbnailBytes,
  }) async {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null || document == null) {
      return;
    }

    final page = math.max(1, session.readerState.pdfPageNumber);
    await _bookmarks.createBookmark(
      itemId: document.id,
      label: label ?? 'Page $page',
      pageNumber: page,
      snippet: snippet,
      thumbnailBytes: thumbnailBytes,
    );
    final bookmarks = await _bookmarks.listBookmarksForDocument(document.id);
    _updateSession(
      session.id,
      session.readerState.copyWith(bookmarks: bookmarks),
    );
  }

  Future<void> deleteBookmark(int bookmarkId) async {
    final session = state.activeSession;
    if (session == null) {
      return;
    }
    await _bookmarks.deleteBookmark(bookmarkId);
    _updateSession(
      session.id,
      session.readerState.copyWith(
        bookmarks: session.readerState.bookmarks
            .where((item) => item.id != bookmarkId)
            .toList(growable: false),
      ),
    );
  }

  Future<void> replacePdfAnnotations(
    List<PdfDocumentAnnotation> annotations, {
    bool recordHistory = true,
  }) async {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null || document == null || !session.readerState.isPdf) {
      return;
    }

    final previous = session.readerState.pdfAnnotations;
    final next = annotations.toList(growable: false);
    if (listEquals(previous, next)) {
      return;
    }
    if (recordHistory) {
      _recordAnnotationHistory(session.id, previous);
    }
    await _annotations.saveAnnotationsForDocument(document.filePath, next);
    _updateSession(
      session.id,
      session.readerState.copyWith(pdfAnnotations: next),
    );
  }

  Future<void> addPdfAnnotations(
    List<PdfDocumentAnnotation> annotations,
  ) async {
    if (annotations.isEmpty) {
      return;
    }
    final session = state.activeSession;
    if (session == null) {
      return;
    }
    final combined = [...session.readerState.pdfAnnotations, ...annotations];
    await replacePdfAnnotations(combined);
  }

  Future<void> updatePdfAnnotation(
    String annotationId, {
    int? colorValue,
    String? note,
    bool clearNote = false,
  }) async {
    final session = state.activeSession;
    if (session == null) {
      return;
    }
    final updated = session.readerState.pdfAnnotations
        .map((annotation) {
          if (annotation.id != annotationId) {
            return annotation;
          }
          return annotation.copyWith(
            colorValue: colorValue,
            note: note,
            clearNote: clearNote,
            updatedAt: DateTime.now(),
          );
        })
        .toList(growable: false);
    await replacePdfAnnotations(updated);
  }

  Future<void> deletePdfAnnotation(String annotationId) async {
    final session = state.activeSession;
    if (session == null) {
      return;
    }
    final updated = session.readerState.pdfAnnotations
        .where((annotation) => annotation.id != annotationId)
        .toList(growable: false);
    await replacePdfAnnotations(updated);
  }

  Future<void> undoPdfAnnotationChange() async {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null || document == null) {
      return;
    }
    final history = _annotationHistory[session.id];
    if (history == null || history.undoStack.isEmpty) {
      return;
    }
    history.redoStack.add(session.readerState.pdfAnnotations);
    final next = history.undoStack.removeLast();
    await _annotations.saveAnnotationsForDocument(document.filePath, next);
    _updateSession(
      session.id,
      session.readerState.copyWith(pdfAnnotations: next),
    );
  }

  Future<void> redoPdfAnnotationChange() async {
    final session = state.activeSession;
    final document = session?.readerState.document;
    if (session == null || document == null) {
      return;
    }
    final history = _annotationHistory[session.id];
    if (history == null || history.redoStack.isEmpty) {
      return;
    }
    history.undoStack.add(session.readerState.pdfAnnotations);
    final next = history.redoStack.removeLast();
    await _annotations.saveAnnotationsForDocument(document.filePath, next);
    _updateSession(
      session.id,
      session.readerState.copyWith(pdfAnnotations: next),
    );
  }

  Future<void> clearCurrentSessionPdfAnnotations() async {
    await replacePdfAnnotations(const <PdfDocumentAnnotation>[]);
  }

  Future<void> copyCurrentText() async {
    final text = state.activeReaderState.text;
    if (text.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
  }

  DocumentTabSession? _findSessionById(String sessionId) {
    for (final session in state.sessions) {
      if (session.id == sessionId) {
        return session;
      }
    }
    return null;
  }

  DocumentTabSession? _findSessionByPath(String filePath) {
    final normalizedTarget = _normalizePath(filePath);
    for (final session in state.sessions) {
      final path = session.filePath;
      if (path != null && _normalizePath(path) == normalizedTarget) {
        return session;
      }
    }
    return null;
  }

  String _normalizePath(String path) {
    final normalized = path.replaceAll('\\', '/').trim();
    if (Platform.isWindows) {
      return normalized.toLowerCase();
    }
    return normalized;
  }

  void _updateSession(String sessionId, ReaderState readerState) {
    state = state.copyWith(
      sessions: state.sessions
          .map(
            (session) => session.id == sessionId
                ? session.copyWith(readerState: readerState)
                : session,
          )
          .toList(growable: false),
    );
  }

  Future<void> _closeTabById(String sessionId) async {
    final closing = _findSessionById(sessionId);
    if (closing == null) {
      return;
    }

    await _disposeTabResources(sessionId);
    final remaining = state.sessions
        .where((item) => item.id != sessionId)
        .toList(growable: false);
    final closedStack = [
      closing,
      ...state.recentlyClosed,
    ].take(12).toList(growable: false);

    String? nextActiveId = state.activeSessionId;
    if (state.activeSessionId == sessionId) {
      if (remaining.isEmpty) {
        nextActiveId = null;
      } else {
        final closingIndex = state.sessions.indexWhere(
          (item) => item.id == sessionId,
        );
        final nextIndex = closingIndex >= remaining.length
            ? remaining.length - 1
            : closingIndex;
        nextActiveId = remaining[nextIndex].id;
      }
    }

    state = state.copyWith(
      sessions: remaining,
      activeSessionId: nextActiveId,
      recentlyClosed: closedStack,
      clearActiveSessionId: nextActiveId == null,
      readerFullscreen: remaining.isEmpty ? false : state.readerFullscreen,
    );
  }

  Future<void> _disposeTabResources(String sessionId) async {
    await _persistPdfProgressNow(sessionId);
    await _persistTextProgressNow(sessionId);
    _pdfProgressDebounce.remove(sessionId)?.cancel();
    _sessionLoadsInFlight.remove(sessionId);
    _annotationHistory.remove(sessionId);
  }

  Future<void> _persistActivePdfProgressNow() async {
    final activeSessionId = state.activeSessionId;
    if (activeSessionId == null) {
      return;
    }
    await _persistPdfProgressNow(activeSessionId);
    await _persistTextProgressNow(activeSessionId);
  }

  void _schedulePdfProgressSave(String sessionId) {
    _pdfProgressDebounce[sessionId]?.cancel();
    _pdfProgressDebounce[sessionId] = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(_persistPdfProgressNow(sessionId)),
    );
  }

  Future<void> _persistPdfProgressNow(String sessionId) async {
    _pdfProgressDebounce.remove(sessionId)?.cancel();
    if (!_settings.settings.rememberReadingPosition) {
      return;
    }
    final session = _findSessionById(sessionId);
    final document = session?.readerState.document;
    if (session == null ||
        document == null ||
        document.fileType != DocumentType.pdf) {
      return;
    }
    await _progress.saveProgress(
      ReadingProgress(
        itemId: document.id,
        progressType: 'pdf_page',
        pageNumber: session.readerState.pdfPageNumber,
        zoomLevel: session.readerState.pdfZoomLevel,
        viewMode: session.readerState.pdfFitMode.storageValue,
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _persistTextProgressNow(String sessionId) async {
    if (!_settings.settings.rememberReadingPosition) {
      return;
    }
    final session = _findSessionById(sessionId);
    final document = session?.readerState.document;
    if (session == null ||
        document == null ||
        document.fileType != DocumentType.txt) {
      return;
    }
    await _progress.saveProgress(
      ReadingProgress(
        itemId: document.id,
        progressType: 'text_scroll',
        scrollOffset: session.readerState.scrollOffset,
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _ensureSessionHydrated(String sessionId) async {
    final session = _findSessionById(sessionId);
    final document = session?.readerState.document;
    if (session == null || document == null) {
      return;
    }
    if (session.readerState.hasHydratedContent ||
        _sessionLoadsInFlight.contains(sessionId)) {
      return;
    }

    _sessionLoadsInFlight.add(sessionId);
    _updateSession(
      sessionId,
      session.readerState.copyWith(isLoading: true, clearError: true),
    );
    try {
      await _loadSession(sessionId, document);
    } finally {
      _sessionLoadsInFlight.remove(sessionId);
    }
  }

  Future<void> _loadSession(
    String sessionId,
    DocumentItem document, {
    int? preferredPageNumber,
  }) async {
    final watch = Stopwatch()..start();
    try {
      final file = File(document.filePath);
      final exists = await file.exists();
      debugPrint(
        '[reader-load] session=$sessionId path=${document.filePath} exists=$exists',
      );
      if (!exists) {
        final bookmarks = await _bookmarks.listBookmarksForDocument(
          document.id,
        );
        final annotations = await _annotations.loadAnnotationsForDocument(
          document.filePath,
        );
        _updateSession(
          sessionId,
          ReaderState(
            document: document,
            isLoading: false,
            hasHydratedContent: true,
            error: 'The file is no longer available at:\n${document.filePath}',
            bookmarks: bookmarks,
            pdfAnnotations: annotations,
            pdfPageCount: document.pageCount,
          ),
        );
        return;
      }

      final shouldLoadProgress = _settings.settings.rememberReadingPosition;
      final refreshedFuture = _documents.getById(document.id);
      final bookmarksFuture = _bookmarks.listBookmarksForDocument(document.id);
      final annotationsFuture = _annotations.loadAnnotationsForDocument(
        document.filePath,
      );
      final progressFuture = shouldLoadProgress
          ? _progress.getProgress(document.id)
          : Future<ReadingProgress?>.value(null);
      final noteOpenedFuture = _recents.noteOpened(document.id);

      final refreshed = await refreshedFuture ?? document;
      final results = await Future.wait<Object?>([
        bookmarksFuture,
        annotationsFuture,
        progressFuture,
        noteOpenedFuture,
      ]);
      final bookmarks = results[0]! as List<Bookmark>;
      final annotations = results[1]! as List<PdfDocumentAnnotation>;
      final progress = results[2] as ReadingProgress?;
      if (refreshed.fileType == DocumentType.txt) {
        final loadedText = await _readTextFile(file);
        _updateSession(
          sessionId,
          ReaderState(
            document: refreshed,
            text: loadedText.text,
            encoding: loadedText.encoding,
            isLoading: false,
            hasHydratedContent: true,
            bookmarks: bookmarks,
            pdfAnnotations: annotations,
            scrollOffset: progress?.scrollOffset ?? 0,
            fontSize: 20,
            lineSpacing: 1.45,
            textColumnWidth: 880,
            textFontFamily: null,
          ),
        );
        return;
      }
      final restoredFitMode = PdfViewFitModeX.fromStorageValue(
        progress?.viewMode,
      );
      final restoredPage = preferredPageNumber ?? progress?.pageNumber ?? 1;

      _updateSession(
        sessionId,
        ReaderState(
          document: refreshed,
          isLoading: false,
          hasHydratedContent: true,
          bookmarks: bookmarks,
          pdfAnnotations: annotations,
          pdfPageNumber: math.max(1, restoredPage),
          pdfPageCount: refreshed.pageCount,
          pdfZoomLevel: progress?.zoomLevel ?? _defaultPdfZoomLevel(),
          pdfFitMode: preferredPageNumber != null
              ? PdfViewFitMode.fitWidth
              : progress == null
              ? _defaultPdfFitMode()
              : progress.zoomLevel == null &&
                    restoredFitMode != PdfViewFitMode.actualSize
              ? restoredFitMode
              : progress.zoomLevel == 1.0 &&
                    restoredFitMode == PdfViewFitMode.actualSize
              ? PdfViewFitMode.actualSize
              : PdfViewFitMode.custom,
          pdfInteractionMode: PdfInteractionMode.textSelection,
        ),
      );
      debugPrint(
        '[reader-load] ready session=$sessionId path=${document.filePath} '
        'elapsed=${watch.elapsedMilliseconds}ms',
      );
    } catch (error, stackTrace) {
      debugPrint(
        '[reader-load] failed session=$sessionId path=${document.filePath}: $error',
      );
      debugPrint(
        '[reader-load] failed after ${watch.elapsedMilliseconds}ms '
        'session=$sessionId path=${document.filePath}',
      );
      debugPrint('$stackTrace');
      _updateSession(
        sessionId,
        ReaderState(
          document: document,
          isLoading: false,
          hasHydratedContent: true,
          error: 'Failed to prepare the document session:\n$error',
          pdfPageCount: document.pageCount,
        ),
      );
    }
  }

  void _recordAnnotationHistory(
    String sessionId,
    List<PdfDocumentAnnotation> annotations,
  ) {
    final history = _annotationHistory.putIfAbsent(
      sessionId,
      _PdfAnnotationHistory.new,
    );
    history.undoStack.add(annotations.toList(growable: false));
    if (history.undoStack.length > 40) {
      history.undoStack.removeAt(0);
    }
    history.redoStack.clear();
  }

  PdfViewFitMode _defaultPdfFitMode() {
    return switch (_settings.settings.defaultPdfZoomMode) {
      DefaultPdfZoomMode.fitPage => PdfViewFitMode.fitPage,
      DefaultPdfZoomMode.actualSize => PdfViewFitMode.actualSize,
      DefaultPdfZoomMode.fitWidth => PdfViewFitMode.fitWidth,
      DefaultPdfZoomMode.rememberLast => PdfViewFitMode.fitWidth,
    };
  }

  double? _defaultPdfZoomLevel() {
    return _settings.settings.defaultPdfZoomMode ==
            DefaultPdfZoomMode.actualSize
        ? 1.0
        : null;
  }

  Future<_LoadedTextContent> _readTextFile(File file) async {
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      return const _LoadedTextContent(text: '', encoding: 'utf-8');
    }
    try {
      final utf8Text = utf8.decode(bytes, allowMalformed: false);
      return _LoadedTextContent(text: utf8Text, encoding: 'utf-8');
    } on FormatException {
      return _LoadedTextContent(
        text: latin1.decode(bytes, allowInvalid: true),
        encoding: 'latin1',
      );
    }
  }
}

class _PdfAnnotationHistory {
  final List<List<PdfDocumentAnnotation>> undoStack =
      <List<PdfDocumentAnnotation>>[];
  final List<List<PdfDocumentAnnotation>> redoStack =
      <List<PdfDocumentAnnotation>>[];
}

class _LoadedTextContent {
  const _LoadedTextContent({required this.text, required this.encoding});

  final String text;
  final String encoding;
}
