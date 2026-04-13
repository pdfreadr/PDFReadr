import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/document_workspace_state.dart';

class DocumentWorkspaceController
    extends StateNotifier<DocumentWorkspaceState> {
  DocumentWorkspaceController() : super(const DocumentWorkspaceState());

  void syncSessions(
    List<String> sessionIds, {
    Set<String> pdfSessionIds = const <String>{},
  }) {
    final next = <String, DocumentWorkspaceSessionState>{};
    for (final sessionId in sessionIds) {
      next[sessionId] =
          state.sessionChrome[sessionId] ??
          DocumentWorkspaceSessionState(
            activePane: pdfSessionIds.contains(sessionId)
                ? DocumentWorkspacePane.thumbnails
                : DocumentWorkspacePane.none,
          );
    }
    if (mapEquals(next, state.sessionChrome)) {
      return;
    }
    state = state.copyWith(sessionChrome: next);
  }

  void showLibraryPane() {
    if (state.libraryPaneVisible) {
      return;
    }
    state = state.copyWith(libraryPaneVisible: true);
  }

  void hideLibraryPane() {
    if (!state.libraryPaneVisible) {
      return;
    }
    state = state.copyWith(libraryPaneVisible: false);
  }

  void toggleLibraryPane() {
    state = state.copyWith(libraryPaneVisible: !state.libraryPaneVisible);
  }

  void setLibraryPaneWidth(double width) {
    final clamped = width.clamp(240.0, 460.0);
    if (state.libraryPaneWidth == clamped) {
      return;
    }
    state = state.copyWith(libraryPaneWidth: clamped);
  }

  void setDocumentPaneWidth(double width) {
    final clamped = width.clamp(220.0, 620.0);
    if (state.documentPaneWidth == clamped) {
      return;
    }
    state = state.copyWith(documentPaneWidth: clamped);
  }

  void togglePane(String? sessionId, DocumentWorkspacePane pane) {
    if (sessionId == null) {
      return;
    }
    final current = state.chromeFor(sessionId);
    final next = current.activePane == pane ? DocumentWorkspacePane.none : pane;
    _setSessionPane(sessionId, next);
  }

  void showPane(String? sessionId, DocumentWorkspacePane pane) {
    if (sessionId == null) {
      return;
    }
    if (state.chromeFor(sessionId).activePane == pane) {
      return;
    }
    _setSessionPane(sessionId, pane);
  }

  void closePane(String? sessionId) {
    if (sessionId == null) {
      return;
    }
    if (state.chromeFor(sessionId).activePane == DocumentWorkspacePane.none) {
      return;
    }
    _setSessionPane(sessionId, DocumentWorkspacePane.none);
  }

  void _setSessionPane(String sessionId, DocumentWorkspacePane pane) {
    final nextChrome = Map<String, DocumentWorkspaceSessionState>.from(
      state.sessionChrome,
    );
    nextChrome[sessionId] = state
        .chromeFor(sessionId)
        .copyWith(activePane: pane);
    state = state.copyWith(sessionChrome: nextChrome);
  }
}
