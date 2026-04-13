class PdfTextSearchState {
  const PdfTextSearchState({
    this.query = '',
    this.isSearching = false,
    this.totalMatches = 0,
    this.currentMatchIndex,
    this.isSupported = false,
    this.error,
  });

  final String query;
  final bool isSearching;
  final int totalMatches;
  final int? currentMatchIndex;
  final bool isSupported;
  final String? error;

  bool get hasQuery => query.trim().isNotEmpty;
  bool get hasMatches => totalMatches > 0;

  PdfTextSearchState copyWith({
    String? query,
    bool? isSearching,
    int? totalMatches,
    int? currentMatchIndex,
    bool clearCurrentMatchIndex = false,
    bool? isSupported,
    String? error,
    bool clearError = false,
  }) {
    return PdfTextSearchState(
      query: query ?? this.query,
      isSearching: isSearching ?? this.isSearching,
      totalMatches: totalMatches ?? this.totalMatches,
      currentMatchIndex: clearCurrentMatchIndex
          ? null
          : currentMatchIndex ?? this.currentMatchIndex,
      isSupported: isSupported ?? this.isSupported,
      error: clearError ? null : error ?? this.error,
    );
  }
}
