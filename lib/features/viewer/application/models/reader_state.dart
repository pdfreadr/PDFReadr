import '../../../library/domain/models/bookmark.dart';
import '../../../library/domain/models/document_item.dart';
import '../../../library/domain/models/document_type.dart';
import 'pdf_document_annotation.dart';
import 'pdf_interaction_mode.dart';
import 'pdf_view_fit_mode.dart';

class ReaderState {
  const ReaderState({
    this.document,
    this.text = '',
    this.encoding,
    this.isLoading = false,
    this.hasHydratedContent = false,
    this.error,
    this.inFileQuery = '',
    this.matchedLines = const [],
    this.currentMatchIndex = -1,
    this.fontSize = 20,
    this.lineSpacing = 1.45,
    this.textColumnWidth = 880,
    this.textFontFamily,
    this.distractionFree = false,
    this.readerFullscreen = false,
    this.scrollOffset = 0,
    this.bookmarks = const [],
    this.pdfAnnotations = const [],
    this.pdfPageNumber = 1,
    this.pdfPageCount,
    this.pdfZoomLevel,
    this.pdfFitMode = PdfViewFitMode.fitWidth,
    this.pdfInteractionMode = PdfInteractionMode.navigate,
    this.pdfCanCopySelection = false,
    this.pdfHasSelectedText = false,
  });

  final DocumentItem? document;
  final String text;
  final String? encoding;
  final bool isLoading;
  final bool hasHydratedContent;
  final String? error;
  final String inFileQuery;
  final List<int> matchedLines;
  final int currentMatchIndex;
  final double fontSize;
  final double lineSpacing;
  final double textColumnWidth;
  final String? textFontFamily;
  final bool distractionFree;
  final bool readerFullscreen;
  final double scrollOffset;
  final List<Bookmark> bookmarks;
  final List<PdfDocumentAnnotation> pdfAnnotations;
  final int pdfPageNumber;
  final int? pdfPageCount;
  final double? pdfZoomLevel;
  final PdfViewFitMode pdfFitMode;
  final PdfInteractionMode pdfInteractionMode;
  final bool pdfCanCopySelection;
  final bool pdfHasSelectedText;

  bool get hasDocument => document != null;
  bool get isPdf => document?.fileType == DocumentType.pdf;
  bool get isFavorite => document?.isFavorite ?? false;

  ReaderState copyWith({
    DocumentItem? document,
    bool clearDocument = false,
    String? text,
    String? encoding,
    bool clearEncoding = false,
    bool? isLoading,
    bool? hasHydratedContent,
    String? error,
    bool clearError = false,
    String? inFileQuery,
    List<int>? matchedLines,
    int? currentMatchIndex,
    double? fontSize,
    double? lineSpacing,
    double? textColumnWidth,
    String? textFontFamily,
    bool clearTextFontFamily = false,
    bool? distractionFree,
    bool? readerFullscreen,
    double? scrollOffset,
    List<Bookmark>? bookmarks,
    List<PdfDocumentAnnotation>? pdfAnnotations,
    int? pdfPageNumber,
    int? pdfPageCount,
    double? pdfZoomLevel,
    bool clearPdfZoomLevel = false,
    PdfViewFitMode? pdfFitMode,
    PdfInteractionMode? pdfInteractionMode,
    bool? pdfCanCopySelection,
    bool? pdfHasSelectedText,
  }) {
    return ReaderState(
      document: clearDocument ? null : document ?? this.document,
      text: text ?? this.text,
      encoding: clearEncoding ? null : encoding ?? this.encoding,
      isLoading: isLoading ?? this.isLoading,
      hasHydratedContent: hasHydratedContent ?? this.hasHydratedContent,
      error: clearError ? null : error ?? this.error,
      inFileQuery: inFileQuery ?? this.inFileQuery,
      matchedLines: matchedLines ?? this.matchedLines,
      currentMatchIndex: currentMatchIndex ?? this.currentMatchIndex,
      fontSize: fontSize ?? this.fontSize,
      lineSpacing: lineSpacing ?? this.lineSpacing,
      textColumnWidth: textColumnWidth ?? this.textColumnWidth,
      textFontFamily: clearTextFontFamily
          ? null
          : textFontFamily ?? this.textFontFamily,
      distractionFree: distractionFree ?? this.distractionFree,
      readerFullscreen: readerFullscreen ?? this.readerFullscreen,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      bookmarks: bookmarks ?? this.bookmarks,
      pdfAnnotations: pdfAnnotations ?? this.pdfAnnotations,
      pdfPageNumber: pdfPageNumber ?? this.pdfPageNumber,
      pdfPageCount: pdfPageCount ?? this.pdfPageCount,
      pdfZoomLevel: clearPdfZoomLevel
          ? null
          : pdfZoomLevel ?? this.pdfZoomLevel,
      pdfFitMode: pdfFitMode ?? this.pdfFitMode,
      pdfInteractionMode: pdfInteractionMode ?? this.pdfInteractionMode,
      pdfCanCopySelection: pdfCanCopySelection ?? this.pdfCanCopySelection,
      pdfHasSelectedText: pdfHasSelectedText ?? this.pdfHasSelectedText,
    );
  }
}
