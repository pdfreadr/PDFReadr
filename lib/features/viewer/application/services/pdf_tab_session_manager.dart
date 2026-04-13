import '../models/document_tab_session.dart';
import '../models/reader_workspace_state.dart';
import 'pdf_viewer_engine.dart';

class PdfTabSessionManager {
  PdfTabSessionManager(this._engine);

  final PdfViewerEngine _engine;
  final Map<String, PdfViewerSession> _sessionsByTabId =
      <String, PdfViewerSession>{};

  PdfViewerSession? sessionFor(String tabId) => _sessionsByTabId[tabId];

  PdfViewerSession? activeSessionForWorkspace(ReaderWorkspaceState workspace) {
    final active = workspace.activeSession;
    if (active == null || !active.readerState.isPdf) {
      return null;
    }
    return _sessionsByTabId[active.id];
  }

  void syncWorkspace(ReaderWorkspaceState workspace) {
    final toRemove = _sessionsByTabId.keys
        .where(
          (tabId) => !workspace.sessions.any(
            (tab) =>
                tab.id == tabId &&
                tab.readerState.isPdf &&
                tab.readerState.document != null &&
                tab.readerState.hasHydratedContent,
          ),
        )
        .toList(growable: false);
    for (final tabId in toRemove) {
      _sessionsByTabId.remove(tabId)?.dispose();
    }

    for (final tab in workspace.sessions) {
      if (!tab.readerState.isPdf ||
          tab.readerState.document == null ||
          !tab.readerState.hasHydratedContent) {
        continue;
      }
      _ensureSession(tab);
    }
  }

  PdfViewerSession? ensureSessionForTab(DocumentTabSession tab) {
    if (!tab.readerState.isPdf ||
        tab.readerState.document == null ||
        !tab.readerState.hasHydratedContent) {
      return null;
    }
    return _ensureSession(tab);
  }

  PdfViewerSession _ensureSession(DocumentTabSession tab) {
    final existing = _sessionsByTabId[tab.id];
    if (existing != null) {
      return existing;
    }
    final document = tab.readerState.document!;
    final session = _engine.createSession(
      documentId: document.id,
      filePath: document.filePath,
      initialPageNumber: tab.readerState.pdfPageNumber,
      initialZoomLevel: tab.readerState.pdfZoomLevel,
      initialFitMode: tab.readerState.pdfFitMode,
    );
    _sessionsByTabId[tab.id] = session;
    return session;
  }

  void disposeAll() {
    for (final session in _sessionsByTabId.values) {
      session.dispose();
    }
    _sessionsByTabId.clear();
  }
}
