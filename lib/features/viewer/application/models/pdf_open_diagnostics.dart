class PdfOpenDiagnostics {
  const PdfOpenDiagnostics({
    required this.filePath,
    this.fileExists,
    this.fileSizeBytes,
    this.nativeRuntimePath,
    this.nativeRuntimeExists,
    this.viewerBuildCount = 0,
    this.lastConstraints,
    this.documentLoadStarted = false,
    this.documentLoadSucceeded = false,
    this.viewerReady = false,
    this.controllerReady = false,
    this.errorMessage,
    this.events = const <String>[],
  });

  final String filePath;
  final bool? fileExists;
  final int? fileSizeBytes;
  final String? nativeRuntimePath;
  final bool? nativeRuntimeExists;
  final int viewerBuildCount;
  final String? lastConstraints;
  final bool documentLoadStarted;
  final bool documentLoadSucceeded;
  final bool viewerReady;
  final bool controllerReady;
  final String? errorMessage;
  final List<String> events;

  PdfOpenDiagnostics copyWith({
    String? filePath,
    bool? fileExists,
    bool clearFileExists = false,
    int? fileSizeBytes,
    bool clearFileSizeBytes = false,
    String? nativeRuntimePath,
    bool clearNativeRuntimePath = false,
    bool? nativeRuntimeExists,
    bool clearNativeRuntimeExists = false,
    int? viewerBuildCount,
    String? lastConstraints,
    bool clearLastConstraints = false,
    bool? documentLoadStarted,
    bool? documentLoadSucceeded,
    bool? viewerReady,
    bool? controllerReady,
    String? errorMessage,
    bool clearErrorMessage = false,
    List<String>? events,
  }) {
    return PdfOpenDiagnostics(
      filePath: filePath ?? this.filePath,
      fileExists: clearFileExists ? null : fileExists ?? this.fileExists,
      fileSizeBytes: clearFileSizeBytes
          ? null
          : fileSizeBytes ?? this.fileSizeBytes,
      nativeRuntimePath: clearNativeRuntimePath
          ? null
          : nativeRuntimePath ?? this.nativeRuntimePath,
      nativeRuntimeExists: clearNativeRuntimeExists
          ? null
          : nativeRuntimeExists ?? this.nativeRuntimeExists,
      viewerBuildCount: viewerBuildCount ?? this.viewerBuildCount,
      lastConstraints: clearLastConstraints
          ? null
          : lastConstraints ?? this.lastConstraints,
      documentLoadStarted: documentLoadStarted ?? this.documentLoadStarted,
      documentLoadSucceeded:
          documentLoadSucceeded ?? this.documentLoadSucceeded,
      viewerReady: viewerReady ?? this.viewerReady,
      controllerReady: controllerReady ?? this.controllerReady,
      errorMessage: clearErrorMessage
          ? null
          : errorMessage ?? this.errorMessage,
      events: events ?? this.events,
    );
  }

  PdfOpenDiagnostics appendEvent(String event) {
    final nextEvents = <String>[...events, event];
    if (nextEvents.length > 16) {
      nextEvents.removeAt(0);
    }
    return copyWith(events: nextEvents);
  }
}
