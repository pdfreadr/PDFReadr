import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../../core/providers/app_providers.dart';
import '../../../library/domain/models/document_item.dart';
import '../../../library/domain/models/document_type.dart';
import '../models/document_open_request_result.dart';
import '../models/document_workspace_state.dart';
import '../models/pdf_annotation_kind.dart';
import '../models/pdf_document_annotation.dart';
import '../models/pdf_interaction_mode.dart';
import 'pdf_viewer_engine.dart';
import '../../../settings/domain/models/saved_signature.dart';

enum ReaderCommandId {
  openFile,
  openRecent,
  closeTab,
  closeOtherTabs,
  closeAllTabs,
  reopenClosedTab,
  nextTab,
  previousTab,
  nextPage,
  previousPage,
  pageJump,
  zoomIn,
  zoomOut,
  fitWidth,
  fitPage,
  actualSize,
  toggleThumbnails,
  findInDocument,
  copySelection,
  openInExplorer,
  settings,
  restoreSession,
}

class ReaderCommandStatus {
  const ReaderCommandStatus({required this.enabled, this.disabledReason});

  final bool enabled;
  final String? disabledReason;
}

class ReaderOpenCommandResult {
  const ReaderOpenCommandResult({
    required this.result,
    required this.rejectedPaths,
  });

  final DocumentOpenRequestResult result;
  final List<String> rejectedPaths;
}

class ReaderCommands {
  const ReaderCommands(this.ref);

  final Ref ref;

  ReaderCommandStatus statusFor(ReaderCommandId commandId) {
    final workspace = ref.read(readerControllerProvider);
    final active = workspace.activeReaderState;
    final activeSession = _resolveActiveSession();
    final hasTab = workspace.activeSession != null;
    final tabCount = workspace.sessions.length;
    final hasRecent = workspace.recentlyClosed.isNotEmpty;

    switch (commandId) {
      case ReaderCommandId.openFile:
      case ReaderCommandId.openRecent:
      case ReaderCommandId.settings:
        return const ReaderCommandStatus(enabled: true);
      case ReaderCommandId.closeTab:
        return ReaderCommandStatus(
          enabled: hasTab,
          disabledReason: hasTab ? null : 'No active tab.',
        );
      case ReaderCommandId.closeOtherTabs:
        return ReaderCommandStatus(
          enabled: tabCount > 1 && hasTab,
          disabledReason: tabCount > 1 ? null : 'Only one tab is open.',
        );
      case ReaderCommandId.closeAllTabs:
        return ReaderCommandStatus(
          enabled: tabCount > 0,
          disabledReason: tabCount > 0 ? null : 'No open tabs.',
        );
      case ReaderCommandId.reopenClosedTab:
        return ReaderCommandStatus(
          enabled: hasRecent,
          disabledReason: hasRecent ? null : 'No recently closed tab.',
        );
      case ReaderCommandId.nextTab:
      case ReaderCommandId.previousTab:
        return ReaderCommandStatus(
          enabled: tabCount > 1,
          disabledReason: tabCount > 1 ? null : 'Need at least two tabs.',
        );
      case ReaderCommandId.nextPage:
      case ReaderCommandId.previousPage:
      case ReaderCommandId.pageJump:
      case ReaderCommandId.zoomIn:
      case ReaderCommandId.zoomOut:
      case ReaderCommandId.fitWidth:
      case ReaderCommandId.fitPage:
      case ReaderCommandId.actualSize:
      case ReaderCommandId.toggleThumbnails:
        return ReaderCommandStatus(
          enabled: activeSession != null,
          disabledReason: activeSession == null ? 'Open a PDF first.' : null,
        );
      case ReaderCommandId.findInDocument:
        final supported = activeSession?.supportsTextSearch ?? false;
        return ReaderCommandStatus(
          enabled: supported,
          disabledReason: supported
              ? null
              : 'Find in document is unavailable for the current PDF engine.',
        );
      case ReaderCommandId.copySelection:
        final canCopySelection =
            activeSession != null && active.pdfCanCopySelection;
        final hasSelectedText =
            activeSession != null && active.pdfHasSelectedText;
        return ReaderCommandStatus(
          enabled: canCopySelection && hasSelectedText,
          disabledReason: activeSession == null
              ? 'Open a PDF first.'
              : !canCopySelection
              ? 'Selectable text is unavailable on this page (possibly scanned/image-only PDF).'
              : 'Select text in the PDF first.',
        );
      case ReaderCommandId.openInExplorer:
        return ReaderCommandStatus(
          enabled: Platform.isWindows && hasTab,
          disabledReason: !Platform.isWindows
              ? 'Open in Explorer is supported on Windows only.'
              : 'No active tab.',
        );
      case ReaderCommandId.restoreSession:
        final hasSavedPaths = ref
            .read(settingsControllerProvider)
            .loadSavedSessionPaths()
            .isNotEmpty;
        return ReaderCommandStatus(
          enabled: hasSavedPaths,
          disabledReason: hasSavedPaths ? null : 'No saved session available.',
        );
    }
  }

  Future<ReaderOpenCommandResult> openFilesFromPicker() async {
    final paths = await ref
        .read(desktopFilePickerServiceProvider)
        .pickDocumentPaths();
    return openPaths(paths);
  }

  Future<ReaderOpenCommandResult> openPaths(
    List<String> paths, {
    String? preferredActivePath,
  }) async {
    final filteredPaths = <String>[];
    final rejectedPaths = <String>[];
    for (final path in paths) {
      final trimmed = path.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final lower = trimmed.toLowerCase();
      if (lower.endsWith('.pdf') || lower.endsWith('.txt')) {
        filteredPaths.add(trimmed);
      } else {
        rejectedPaths.add(trimmed);
      }
    }

    final result = await ref
        .read(documentOpeningServiceProvider)
        .resolveFiles(filteredPaths);
    for (final document in result.openedDocuments) {
      await ref.read(readerControllerProvider.notifier).openDocument(document);
    }

    if (preferredActivePath != null && preferredActivePath.isNotEmpty) {
      final workspace = ref.read(readerControllerProvider);
      for (final session in workspace.sessions) {
        if (session.filePath == preferredActivePath) {
          ref.read(readerControllerProvider.notifier).activateTab(session.id);
          break;
        }
      }
    }

    if (result.openedDocuments.isNotEmpty) {
      ref.invalidate(commandPaletteDocumentsProvider);
    }

    return ReaderOpenCommandResult(
      result: result,
      rejectedPaths: rejectedPaths,
    );
  }

  Future<void> openDocument(DocumentItem item) async {
    await ref.read(readerControllerProvider.notifier).openDocument(item);
    ref.invalidate(commandPaletteDocumentsProvider);
  }

  Future<ReaderOpenCommandResult> restoreSavedSession() async {
    _flushActivePdfViewport();
    final settings = ref.read(settingsControllerProvider);
    final savedPaths = settings
        .loadSavedSessionPaths()
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
    if (savedPaths.isEmpty) {
      return const ReaderOpenCommandResult(
        result: DocumentOpenRequestResult(openedDocuments: [], errors: []),
        rejectedPaths: [],
      );
    }

    final openPathSet = ref
        .read(readerControllerProvider)
        .sessions
        .map((item) => item.filePath?.toLowerCase())
        .whereType<String>()
        .toSet();
    final pendingPaths = savedPaths
        .where((path) => !openPathSet.contains(path.toLowerCase()))
        .toList(growable: false);
    if (pendingPaths.isEmpty) {
      return const ReaderOpenCommandResult(
        result: DocumentOpenRequestResult(openedDocuments: [], errors: []),
        rejectedPaths: [],
      );
    }

    final preferredActivePath = settings.loadSavedActiveSessionPath();
    final prioritizedPaths = <String>[
      if (preferredActivePath != null &&
          pendingPaths.any(
            (path) => path.toLowerCase() == preferredActivePath.toLowerCase(),
          ))
        preferredActivePath,
      ...pendingPaths.where(
        (path) =>
            preferredActivePath == null ||
            path.toLowerCase() != preferredActivePath.toLowerCase(),
      ),
    ];
    final result = await ref
        .read(documentOpeningServiceProvider)
        .resolveFiles(prioritizedPaths);
    var shouldActivateFirst = true;
    for (final document in result.openedDocuments) {
      if (shouldActivateFirst) {
        await ref.read(readerControllerProvider.notifier).openDocument(document);
        shouldActivateFirst = false;
      } else {
        await ref
            .read(readerControllerProvider.notifier)
            .restoreDocumentTab(document);
      }
    }
    if (result.openedDocuments.isNotEmpty) {
      ref.invalidate(commandPaletteDocumentsProvider);
    }
    return ReaderOpenCommandResult(result: result, rejectedPaths: []);
  }

  Future<List<DocumentItem>> loadQuickOpenDocuments() async {
    final documents = await ref.read(commandPaletteDocumentsProvider.future);
    return documents.where(_isSupportedDocument).toList(growable: false);
  }

  Future<List<DocumentItem>> loadRecentDocuments({int limit = 24}) async {
    final items = await ref
        .read(recentsRepositoryProvider)
        .listRecentDocuments(limit: limit * 3);
    return items
        .where(_isSupportedDocument)
        .take(limit)
        .toList(growable: false);
  }

  Future<bool> openCurrentInExplorer() async {
    if (!Platform.isWindows) {
      return false;
    }
    final document = ref.read(activeReaderStateProvider).document;
    if (document == null) {
      return false;
    }
    return ref.read(fileExplorerServiceProvider).revealPath(document.filePath);
  }

  bool get canOpenInExplorer => Platform.isWindows;

  void activateTab(String sessionId) {
    _flushActivePdfViewport();
    ref.read(readerControllerProvider.notifier).activateTab(sessionId);
  }

  void activateNextTab() {
    _flushActivePdfViewport();
    ref.read(readerControllerProvider.notifier).activateNextTab();
  }

  void activatePreviousTab() {
    _flushActivePdfViewport();
    ref.read(readerControllerProvider.notifier).activatePreviousTab();
  }

  Future<void> reorderTab(int oldIndex, int newIndex) async {
    _flushActivePdfViewport();
    await ref
        .read(readerControllerProvider.notifier)
        .reorderTab(oldIndex, newIndex);
  }

  Future<void> closeActiveTab() async {
    _flushActivePdfViewport();
    await ref.read(readerControllerProvider.notifier).closeActiveTab();
  }

  Future<void> closeTab(String sessionId) async {
    await ref.read(readerControllerProvider.notifier).closeTab(sessionId);
  }

  Future<void> closeOtherTabs(String sessionId) async {
    _flushActivePdfViewport();
    await ref.read(readerControllerProvider.notifier).closeOtherTabs(sessionId);
  }

  Future<void> closeAllTabs() async {
    _flushActivePdfViewport();
    await ref.read(readerControllerProvider.notifier).closeAllTabs();
  }

  Future<void> reopenLastClosedTab() async {
    _flushActivePdfViewport();
    await ref.read(readerControllerProvider.notifier).reopenLastClosedTab();
  }

  Future<void> toggleDistractionFree() async {
    await ref.read(readerControllerProvider.notifier).toggleDistractionFree();
  }

  Future<void> toggleReaderFullscreen() async {
    await ref.read(readerControllerProvider.notifier).toggleReaderFullscreen();
  }

  Future<void> setReaderFullscreen(bool enabled) async {
    await ref
        .read(readerControllerProvider.notifier)
        .setReaderFullscreen(enabled);
  }

  Future<void> toggleFavorite() async {
    await ref.read(readerControllerProvider.notifier).toggleFavorite();
  }

  Future<void> addBookmark() async {
    final readerState = ref.read(activeReaderStateProvider);
    final session = _resolveActiveSession();
    final pageNumber = readerState.pdfPageNumber;
    final outline = session == null
        ? const <PdfOutlineNode>[]
        : await session.loadOutline();
    final outlineTitle = _outlineTitleForPage(outline, pageNumber);
    final label = outlineTitle?.trim().isNotEmpty == true
        ? outlineTitle!.trim()
        : 'Page $pageNumber';
    final snippet = label == 'Page $pageNumber' ? null : 'Page $pageNumber';
    final thumbnailBytes = session == null
        ? null
        : await _captureBookmarkThumbnail(session, pageNumber);
    await ref
        .read(readerControllerProvider.notifier)
        .addBookmark(
          label: label,
          snippet: snippet,
          thumbnailBytes: thumbnailBytes,
        );
  }

  Future<void> deleteBookmark(int bookmarkId) async {
    await ref
        .read(readerControllerProvider.notifier)
        .deleteBookmark(bookmarkId);
  }

  void jumpToPdfPage(int pageNumber) {
    ref.read(readerControllerProvider.notifier).jumpToPdfPage(pageNumber);
    final session = ref.read(activePdfSessionProvider);
    if (session != null) {
      unawaited(session.goToPage(pageNumber));
    }
  }

  void toggleBookmarksPane() {
    _togglePane(DocumentWorkspacePane.bookmarks);
  }

  void toggleContentsPane() {
    _togglePane(DocumentWorkspacePane.contents);
  }

  void toggleThumbnailsPane() {
    _togglePane(DocumentWorkspacePane.thumbnails);
  }

  void toggleAnnotationsPane() {
    _togglePane(DocumentWorkspacePane.annotations);
  }

  Future<bool> addAnnotationFromSelection(
    PdfAnnotationKind kind, {
    required int colorValue,
    double strokeWidth = 2,
    String? note,
  }) async {
    final session = _resolveActiveSession();
    if (session == null) {
      return false;
    }
    final ranges = await session.selectedTextRanges();
    if (ranges.isEmpty) {
      return false;
    }
    final selectedText = (await session.selectedText()).trim();
    final createdAt = DateTime.now();
    final annotations = ranges
        .where((range) => range.bounds.width > 0 && range.bounds.height > 0)
        .map(
          (range) => PdfDocumentAnnotation(
            id: _annotationId(kind, range.pageNumber),
            kind: kind,
            pageNumber: range.pageNumber,
            createdAt: createdAt,
            updatedAt: createdAt,
            colorValue: colorValue,
            strokeWidth: strokeWidth,
            rects: [
              PdfAnnotationRectData(
                left: range.bounds.left,
                top: range.bounds.top,
                right: range.bounds.right,
                bottom: range.bounds.bottom,
              ),
            ],
            note: note,
            selectedText: selectedText.isEmpty ? null : selectedText,
          ),
        )
        .toList(growable: false);
    if (annotations.isEmpty) {
      return false;
    }
    await ref
        .read(readerControllerProvider.notifier)
        .addPdfAnnotations(annotations);
    session.setDocumentAnnotations(
      ref.read(activeReaderStateProvider).pdfAnnotations,
    );
    session.refreshOverlays();
    return true;
  }

  Future<void> deleteAnnotation(String annotationId) async {
    await ref
        .read(readerControllerProvider.notifier)
        .deletePdfAnnotation(annotationId);
    _refreshActiveSessionAnnotations();
  }

  Future<void> updateAnnotationColor(
    String annotationId,
    int colorValue,
  ) async {
    await ref
        .read(readerControllerProvider.notifier)
        .updatePdfAnnotation(annotationId, colorValue: colorValue);
    _refreshActiveSessionAnnotations();
  }

  Future<void> updateAnnotationNote(String annotationId, String? note) async {
    await ref
        .read(readerControllerProvider.notifier)
        .updatePdfAnnotation(
          annotationId,
          note: note?.trim(),
          clearNote: note == null || note.trim().isEmpty,
        );
    _refreshActiveSessionAnnotations();
  }

  Future<void> undoAnnotationChange() async {
    await ref.read(readerControllerProvider.notifier).undoPdfAnnotationChange();
    _refreshActiveSessionAnnotations();
  }

  Future<void> redoAnnotationChange() async {
    await ref.read(readerControllerProvider.notifier).redoPdfAnnotationChange();
    _refreshActiveSessionAnnotations();
  }

  Future<void> cancelCurrentSessionAnnotationChanges() async {
    await ref
        .read(readerControllerProvider.notifier)
        .clearCurrentSessionPdfAnnotations();
    _refreshActiveSessionAnnotations();
  }

  Future<void> addSignatureAnnotation({
    required int pageNumber,
    required PdfRect rect,
    required int colorValue,
    required List<List<PdfSignatureStrokePoint>> strokes,
    double strokeWidth = 2,
    String? note,
  }) async {
    final createdAt = DateTime.now();
    await ref.read(readerControllerProvider.notifier).addPdfAnnotations([
      PdfDocumentAnnotation(
        id: _annotationId(PdfAnnotationKind.signature, pageNumber),
        kind: PdfAnnotationKind.signature,
        pageNumber: pageNumber,
        createdAt: createdAt,
        updatedAt: createdAt,
        colorValue: colorValue,
        strokeWidth: strokeWidth,
        rects: [
          PdfAnnotationRectData(
            left: rect.left,
            top: rect.top,
            right: rect.right,
            bottom: rect.bottom,
          ),
        ],
        note: note,
        signatureStrokes: strokes,
      ),
    ]);
    _refreshActiveSessionAnnotations();
  }

  List<SavedSignature> loadSavedSignatures() {
    return ref.read(settingsControllerProvider).savedSignatures;
  }

  void saveSignaturePreset({
    required String label,
    required int colorValue,
    required List<List<PdfSignatureStrokePoint>> strokes,
  }) {
    ref.read(settingsControllerProvider).saveSignature(
      SavedSignature(
        id: 'sig-${DateTime.now().microsecondsSinceEpoch}',
        label: label.trim().isEmpty ? 'Signature' : label.trim(),
        createdAt: DateTime.now(),
        colorValue: colorValue,
        strokes: strokes,
      ),
    );
  }

  void deleteSavedSignaturePreset(String signatureId) {
    ref.read(settingsControllerProvider).deleteSavedSignature(signatureId);
  }

  Future<void> addInkAnnotation({
    required int pageNumber,
    required PdfRect rect,
    required int colorValue,
    required List<List<PdfSignatureStrokePoint>> strokes,
    double strokeWidth = 2.4,
  }) async {
    final createdAt = DateTime.now();
    await ref.read(readerControllerProvider.notifier).addPdfAnnotations([
      PdfDocumentAnnotation(
        id: _annotationId(PdfAnnotationKind.ink, pageNumber),
        kind: PdfAnnotationKind.ink,
        pageNumber: pageNumber,
        createdAt: createdAt,
        updatedAt: createdAt,
        colorValue: colorValue,
        strokeWidth: strokeWidth,
        rects: [
          PdfAnnotationRectData(
            left: rect.left,
            top: rect.top,
            right: rect.right,
            bottom: rect.bottom,
          ),
        ],
        signatureStrokes: strokes,
      ),
    ]);
    _refreshActiveSessionAnnotations();
  }

  Future<void> addShapeAnnotation({
    required PdfAnnotationKind kind,
    required int pageNumber,
    required PdfRect rect,
    required int colorValue,
    double strokeWidth = 2.2,
    String? note,
  }) async {
    assert(
      kind == PdfAnnotationKind.rectangle || kind == PdfAnnotationKind.ellipse,
    );
    final createdAt = DateTime.now();
    await ref.read(readerControllerProvider.notifier).addPdfAnnotations([
      PdfDocumentAnnotation(
        id: _annotationId(kind, pageNumber),
        kind: kind,
        pageNumber: pageNumber,
        createdAt: createdAt,
        updatedAt: createdAt,
        colorValue: colorValue,
        strokeWidth: strokeWidth,
        rects: [
          PdfAnnotationRectData(
            left: rect.left,
            top: rect.top,
            right: rect.right,
            bottom: rect.bottom,
          ),
        ],
        note: note,
      ),
    ]);
    _refreshActiveSessionAnnotations();
  }

  void showPane(DocumentWorkspacePane pane) {
    final sessionId = ref.read(readerControllerProvider).activeSessionId;
    ref
        .read(documentWorkspaceControllerProvider.notifier)
        .showPane(sessionId, pane);
  }

  void setDocumentPaneWidth(double width) {
    ref
        .read(documentWorkspaceControllerProvider.notifier)
        .setDocumentPaneWidth(width);
  }

  Future<void> previousPage() async {
    await _withActiveSession((session) => session.goToPreviousPage());
  }

  Future<void> nextPage() async {
    await _withActiveSession((session) => session.goToNextPage());
  }

  Future<void> zoomIn() async {
    await _withActiveSession((session) => session.zoomIn());
  }

  Future<void> zoomOut() async {
    await _withActiveSession((session) => session.zoomOut());
  }

  Future<void> fitWidth() async {
    await _withActiveSession((session) => session.fitWidth());
  }

  Future<void> fitPage() async {
    await _withActiveSession((session) => session.fitPage());
  }

  Future<void> actualSize() async {
    await _withActiveSession((session) => session.actualSize());
  }

  Future<void> goToPage(int pageNumber) async {
    await _withActiveSession((session) => session.goToPage(pageNumber));
  }

  Future<void> setInteractionMode(PdfInteractionMode mode) async {
    await ref
        .read(readerControllerProvider.notifier)
        .setPdfInteractionMode(mode);
    await _withActiveSession((session) => session.setInteractionMode(mode));
  }

  Future<void> toggleInteractionMode() async {
    await setInteractionMode(PdfInteractionMode.textSelection);
  }

  Future<bool> copySelection() async {
    final session = _resolveActiveSession();
    if (session == null) {
      return false;
    }
    return session.copySelection();
  }

  Future<void> clearSelection() async {
    await _withActiveSession((session) => session.clearSelection());
  }

  Future<void> startFind(String query) async {
    await _withActiveSession(
      (session) => session.startTextSearch(
        query,
        caseInsensitive: true,
        goToFirstMatch: true,
      ),
    );
  }

  Future<int?> findNext() async {
    final session = ref.read(activePdfSessionProvider);
    if (session == null || !session.supportsTextSearch) {
      return null;
    }
    return session.goToNextMatch();
  }

  Future<int?> findPrevious() async {
    final session = ref.read(activePdfSessionProvider);
    if (session == null || !session.supportsTextSearch) {
      return null;
    }
    return session.goToPreviousMatch();
  }

  void resetFind() {
    final session = _resolveActiveSession();
    if (session == null || !session.supportsTextSearch) {
      return;
    }
    session.resetTextSearch();
  }

  Future<void> _withActiveSession(
    Future<void> Function(PdfViewerSession session) action,
  ) async {
    final session = _resolveActiveSession();
    if (session == null) {
      return;
    }
    await action(session);
  }

  PdfViewerSession? _resolveActiveSession() {
    final providerSession = ref.read(activePdfSessionProvider);
    if (providerSession != null) {
      return providerSession;
    }
    final workspace = ref.read(readerControllerProvider);
    final manager = ref.read(pdfTabSessionManagerProvider);
    manager.syncWorkspace(workspace);
    return manager.activeSessionForWorkspace(workspace);
  }

  void _flushActivePdfViewport() {
    final viewport = _resolveActiveSession()?.viewport.value;
    if (viewport == null) {
      return;
    }
    ref
        .read(readerControllerProvider.notifier)
        .updatePdfViewport(
          pageNumber: viewport.pageNumber,
          pageCount: viewport.pageCount,
          zoomLevel: viewport.zoomLevel,
          fitMode: viewport.fitMode,
          canCopySelection: viewport.canCopySelection,
          hasSelectedText: viewport.hasSelectedText,
          persist: false,
        );
  }

  void _togglePane(DocumentWorkspacePane pane) {
    final sessionId = ref.read(readerControllerProvider).activeSessionId;
    ref
        .read(documentWorkspaceControllerProvider.notifier)
        .togglePane(sessionId, pane);
  }

  void _refreshActiveSessionAnnotations() {
    final session = ref.read(activePdfSessionProvider);
    if (session == null) {
      return;
    }
    session.setDocumentAnnotations(
      ref.read(activeReaderStateProvider).pdfAnnotations,
    );
    session.refreshOverlays();
  }

  String _annotationId(PdfAnnotationKind kind, int pageNumber) {
    return '${kind.storageValue}-$pageNumber-${DateTime.now().microsecondsSinceEpoch}';
  }

  bool _isSupportedDocument(DocumentItem item) {
    return item.fileType == DocumentType.pdf ||
        item.fileType == DocumentType.txt;
  }

  String? _outlineTitleForPage(List<PdfOutlineNode> outline, int pageNumber) {
    for (final node in outline) {
      final match = _outlineTitleForPageNode(node, pageNumber);
      if (match != null) {
        return match;
      }
    }
    return null;
  }

  String? _outlineTitleForPageNode(PdfOutlineNode node, int pageNumber) {
    if (node.dest?.pageNumber == pageNumber && node.title.trim().isNotEmpty) {
      return node.title;
    }
    for (final child in node.children) {
      final match = _outlineTitleForPageNode(child, pageNumber);
      if (match != null) {
        return match;
      }
    }
    return null;
  }

  Future<Uint8List?> _captureBookmarkThumbnail(
    PdfViewerSession session,
    int pageNumber,
  ) async {
    ui.Image? image = session.thumbnailStateFor(pageNumber).value.bestImage;
    image ??= session.renderedPageStateFor(pageNumber).value.bestImage;
    if (image == null) {
      session.primeThumbnailBand(
        anchorPageNumber: pageNumber,
        visiblePageCount: 1,
        thumbnailLogicalWidth: 180,
      );
      await Future<void>.delayed(const Duration(milliseconds: 180));
      image = session.thumbnailStateFor(pageNumber).value.bestImage;
      image ??= session.renderedPageStateFor(pageNumber).value.bestImage;
    }
    if (image == null) {
      return null;
    }
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }
}
