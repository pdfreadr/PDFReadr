import 'package:flutter/foundation.dart';

import 'pdf_annotation_kind.dart';

@immutable
class PdfAnnotationRectData {
  const PdfAnnotationRectData({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  Map<String, Object?> toJson() {
    return {'left': left, 'top': top, 'right': right, 'bottom': bottom};
  }

  factory PdfAnnotationRectData.fromJson(Map<String, Object?> json) {
    return PdfAnnotationRectData(
      left: (json['left'] as num?)?.toDouble() ?? 0,
      top: (json['top'] as num?)?.toDouble() ?? 0,
      right: (json['right'] as num?)?.toDouble() ?? 0,
      bottom: (json['bottom'] as num?)?.toDouble() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PdfAnnotationRectData &&
        other.left == left &&
        other.top == top &&
        other.right == right &&
        other.bottom == bottom;
  }

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

@immutable
class PdfSignatureStrokePoint {
  const PdfSignatureStrokePoint({required this.x, required this.y});

  final double x;
  final double y;

  Map<String, Object?> toJson() => {'x': x, 'y': y};

  factory PdfSignatureStrokePoint.fromJson(Map<String, Object?> json) {
    return PdfSignatureStrokePoint(
      x: (json['x'] as num?)?.toDouble() ?? 0,
      y: (json['y'] as num?)?.toDouble() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PdfSignatureStrokePoint && other.x == x && other.y == y;
  }

  @override
  int get hashCode => Object.hash(x, y);
}

@immutable
class PdfDocumentAnnotation {
  const PdfDocumentAnnotation({
    required this.id,
    required this.kind,
    required this.pageNumber,
    required this.createdAt,
    required this.updatedAt,
    required this.colorValue,
    this.strokeWidth = 2,
    this.rects = const [],
    this.note,
    this.authorLabel,
    this.selectedText,
    this.signatureStrokes = const [],
  });

  final String id;
  final PdfAnnotationKind kind;
  final int pageNumber;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int colorValue;
  final double strokeWidth;
  final List<PdfAnnotationRectData> rects;
  final String? note;
  final String? authorLabel;
  final String? selectedText;
  final List<List<PdfSignatureStrokePoint>> signatureStrokes;

  bool get hasNote => note != null && note!.trim().isNotEmpty;
  bool get isTextMarkup =>
      kind == PdfAnnotationKind.highlight ||
      kind == PdfAnnotationKind.underline ||
      kind == PdfAnnotationKind.strikeout ||
      kind == PdfAnnotationKind.squiggly;
  bool get isSignature => kind == PdfAnnotationKind.signature;
  bool get isInk => kind == PdfAnnotationKind.ink;
  bool get isShape =>
      kind == PdfAnnotationKind.rectangle || kind == PdfAnnotationKind.ellipse;

  PdfDocumentAnnotation copyWith({
    PdfAnnotationKind? kind,
    int? pageNumber,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? colorValue,
    double? strokeWidth,
    List<PdfAnnotationRectData>? rects,
    String? note,
    bool clearNote = false,
    String? authorLabel,
    bool clearAuthorLabel = false,
    String? selectedText,
    bool clearSelectedText = false,
    List<List<PdfSignatureStrokePoint>>? signatureStrokes,
  }) {
    return PdfDocumentAnnotation(
      id: id,
      kind: kind ?? this.kind,
      pageNumber: pageNumber ?? this.pageNumber,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      colorValue: colorValue ?? this.colorValue,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      rects: rects ?? this.rects,
      note: clearNote ? null : note ?? this.note,
      authorLabel: clearAuthorLabel ? null : authorLabel ?? this.authorLabel,
      selectedText: clearSelectedText
          ? null
          : selectedText ?? this.selectedText,
      signatureStrokes: signatureStrokes ?? this.signatureStrokes,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'kind': kind.storageValue,
      'pageNumber': pageNumber,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'colorValue': colorValue,
      'strokeWidth': strokeWidth,
      'rects': rects.map((item) => item.toJson()).toList(growable: false),
      'note': note,
      'authorLabel': authorLabel,
      'selectedText': selectedText,
      'signatureStrokes': signatureStrokes
          .map(
            (stroke) =>
                stroke.map((point) => point.toJson()).toList(growable: false),
          )
          .toList(growable: false),
    };
  }

  factory PdfDocumentAnnotation.fromJson(Map<String, Object?> json) {
    final rectsJson = json['rects'] as List<Object?>? ?? const <Object?>[];
    final strokesJson =
        json['signatureStrokes'] as List<Object?>? ?? const <Object?>[];
    return PdfDocumentAnnotation(
      id: json['id'] as String? ?? '',
      kind: PdfAnnotationKindX.fromStorageValue(
        json['kind'] as String? ?? 'note',
      ),
      pageNumber: (json['pageNumber'] as num?)?.toInt() ?? 1,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFFFFD54F,
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 2,
      rects: rectsJson
          .whereType<Map<String, Object?>>()
          .map(PdfAnnotationRectData.fromJson)
          .toList(growable: false),
      note: json['note'] as String?,
      authorLabel: json['authorLabel'] as String?,
      selectedText: json['selectedText'] as String?,
      signatureStrokes: strokesJson
          .whereType<List<Object?>>()
          .map(
            (stroke) => stroke
                .whereType<Map<String, Object?>>()
                .map(PdfSignatureStrokePoint.fromJson)
                .toList(growable: false),
          )
          .toList(growable: false),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PdfDocumentAnnotation &&
        other.id == id &&
        other.kind == kind &&
        other.pageNumber == pageNumber &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt &&
        other.colorValue == colorValue &&
        other.strokeWidth == strokeWidth &&
        listEquals(other.rects, rects) &&
        other.note == note &&
        other.authorLabel == authorLabel &&
        other.selectedText == selectedText &&
        _signatureStrokeListsEqual(other.signatureStrokes, signatureStrokes);
  }

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    pageNumber,
    createdAt,
    updatedAt,
    colorValue,
    strokeWidth,
    Object.hashAll(rects),
    note,
    authorLabel,
    selectedText,
    Object.hashAll(signatureStrokes.map(Object.hashAll)),
  );
}

bool _signatureStrokeListsEqual(
  List<List<PdfSignatureStrokePoint>> a,
  List<List<PdfSignatureStrokePoint>> b,
) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (!listEquals(a[i], b[i])) {
      return false;
    }
  }
  return true;
}
