import 'reader_state.dart';

class DocumentTabSession {
  const DocumentTabSession({
    required this.id,
    required this.readerState,
  });

  final String id;
  final ReaderState readerState;

  String? get filePath => readerState.document?.filePath;

  DocumentTabSession copyWith({
    String? id,
    ReaderState? readerState,
  }) {
    return DocumentTabSession(
      id: id ?? this.id,
      readerState: readerState ?? this.readerState,
    );
  }
}
