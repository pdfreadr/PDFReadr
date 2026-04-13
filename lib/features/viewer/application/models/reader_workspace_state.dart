import 'document_tab_session.dart';
import 'reader_state.dart';

class ReaderWorkspaceState {
  const ReaderWorkspaceState({
    this.sessions = const [],
    this.activeSessionId,
    this.recentlyClosed = const [],
    this.readerFullscreen = false,
  });

  final List<DocumentTabSession> sessions;
  final String? activeSessionId;
  final List<DocumentTabSession> recentlyClosed;
  final bool readerFullscreen;

  DocumentTabSession? get activeSession {
    if (activeSessionId != null) {
      for (final session in sessions) {
        if (session.id == activeSessionId) {
          return session;
        }
      }
    }
    if (sessions.isEmpty) {
      return null;
    }
    return sessions.last;
  }

  ReaderState get activeReaderState =>
      activeSession?.readerState ?? const ReaderState();
  bool get hasActiveSession => sessions.isNotEmpty;

  ReaderWorkspaceState copyWith({
    List<DocumentTabSession>? sessions,
    String? activeSessionId,
    bool clearActiveSessionId = false,
    List<DocumentTabSession>? recentlyClosed,
    bool? readerFullscreen,
  }) {
    return ReaderWorkspaceState(
      sessions: sessions ?? this.sessions,
      activeSessionId: clearActiveSessionId
          ? null
          : activeSessionId ?? this.activeSessionId,
      recentlyClosed: recentlyClosed ?? this.recentlyClosed,
      readerFullscreen: readerFullscreen ?? this.readerFullscreen,
    );
  }
}
