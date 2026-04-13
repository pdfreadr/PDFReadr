import '../../../viewer/application/models/pdf_document_annotation.dart';

class SavedSignature {
  const SavedSignature({
    required this.id,
    required this.label,
    required this.createdAt,
    required this.colorValue,
    required this.strokes,
  });

  final String id;
  final String label;
  final DateTime createdAt;
  final int colorValue;
  final List<List<PdfSignatureStrokePoint>> strokes;

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'label': label,
      'createdAt': createdAt.toIso8601String(),
      'colorValue': colorValue,
      'strokes': strokes
          .map(
            (stroke) => stroke.map((point) => point.toJson()).toList(growable: false),
          )
          .toList(growable: false),
    };
  }

  factory SavedSignature.fromJson(Map<String, Object?> json) {
    final strokesJson = json['strokes'] as List<Object?>? ?? const <Object?>[];
    return SavedSignature(
      id: json['id'] as String? ?? '',
      label: json['label'] as String? ?? 'Signature',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFF1F4AA8,
      strokes: strokesJson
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
}
