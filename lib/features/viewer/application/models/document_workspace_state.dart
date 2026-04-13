enum DocumentWorkspacePane {
  none,
  thumbnails,
  contents,
  bookmarks,
  annotations,
}

class DocumentWorkspaceSessionState {
  const DocumentWorkspaceSessionState({
    this.activePane = DocumentWorkspacePane.none,
  });

  final DocumentWorkspacePane activePane;

  DocumentWorkspaceSessionState copyWith({DocumentWorkspacePane? activePane}) {
    return DocumentWorkspaceSessionState(
      activePane: activePane ?? this.activePane,
    );
  }
}

class DocumentWorkspaceState {
  const DocumentWorkspaceState({
    this.libraryPaneVisible = true,
    this.libraryPaneWidth = 280,
    this.documentPaneWidth = 220,
    this.sessionChrome = const {},
  });

  final bool libraryPaneVisible;
  final double libraryPaneWidth;
  final double documentPaneWidth;
  final Map<String, DocumentWorkspaceSessionState> sessionChrome;

  DocumentWorkspaceSessionState chromeFor(String? sessionId) {
    if (sessionId == null) {
      return const DocumentWorkspaceSessionState();
    }
    return sessionChrome[sessionId] ?? const DocumentWorkspaceSessionState();
  }

  DocumentWorkspaceState copyWith({
    bool? libraryPaneVisible,
    double? libraryPaneWidth,
    double? documentPaneWidth,
    Map<String, DocumentWorkspaceSessionState>? sessionChrome,
  }) {
    return DocumentWorkspaceState(
      libraryPaneVisible: libraryPaneVisible ?? this.libraryPaneVisible,
      libraryPaneWidth: libraryPaneWidth ?? this.libraryPaneWidth,
      documentPaneWidth: documentPaneWidth ?? this.documentPaneWidth,
      sessionChrome: sessionChrome ?? this.sessionChrome,
    );
  }
}
