import 'pdf_render_stage.dart';

class PdfBitmapCacheKey {
  const PdfBitmapCacheKey({
    required this.documentId,
    required this.pageNumber,
    required this.zoomBucket,
    required this.themeKey,
    required this.stage,
  });

  final int documentId;
  final int pageNumber;
  final int zoomBucket;
  final String themeKey;
  final PdfRenderStage stage;

  String get id => '$documentId:$pageNumber:$zoomBucket:$themeKey:${stage.name}';

  @override
  bool operator ==(Object other) {
    return other is PdfBitmapCacheKey &&
        other.documentId == documentId &&
        other.pageNumber == pageNumber &&
        other.zoomBucket == zoomBucket &&
        other.themeKey == themeKey &&
        other.stage == stage;
  }

  @override
  int get hashCode => Object.hash(documentId, pageNumber, zoomBucket, themeKey, stage);
}
