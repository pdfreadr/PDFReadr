import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:syncfusion_flutter_pdf/pdf.dart' as sfpdf;

import '../models/pdf_annotation_kind.dart';
import '../models/pdf_document_annotation.dart';

class PdfAnnotationPdfWriter {
  Future<void> saveAnnotatedPdf({
    required String inputPath,
    required String outputPath,
    required List<PdfDocumentAnnotation> annotations,
    String? authorLabel,
  }) async {
    final inputBytes = await File(inputPath).readAsBytes();
    final document = sfpdf.PdfDocument(inputBytes: inputBytes);
    try {
      final pageCount = document.pages.count;
      for (final annotation in annotations) {
        if (annotation.pageNumber < 1 || annotation.pageNumber > pageCount) {
          continue;
        }
        final page = document.pages[annotation.pageNumber - 1];
        switch (annotation.kind) {
          case PdfAnnotationKind.highlight:
          case PdfAnnotationKind.underline:
          case PdfAnnotationKind.strikeout:
          case PdfAnnotationKind.squiggly:
            _addTextMarkup(page, annotation, authorLabel);
            break;
          case PdfAnnotationKind.note:
            _addPopup(page, annotation, authorLabel);
            break;
          case PdfAnnotationKind.rectangle:
            _addRectangle(page, annotation, authorLabel);
            break;
          case PdfAnnotationKind.ellipse:
            _addEllipse(page, annotation, authorLabel);
            break;
          case PdfAnnotationKind.ink:
            _drawInk(page.graphics, annotation);
            break;
          case PdfAnnotationKind.signature:
            _drawSignature(page.graphics, annotation);
            break;
        }
      }
      final outputBytes = await document.save();
      await File(outputPath).writeAsBytes(outputBytes, flush: true);
    } finally {
      document.dispose();
    }
  }

  void _addTextMarkup(
    sfpdf.PdfPage page,
    PdfDocumentAnnotation annotation,
    String? authorLabel,
  ) {
    if (annotation.rects.isEmpty) {
      return;
    }
    final boundsCollection = annotation.rects.map(_toRect).toList(growable: false);
    final markup = sfpdf.PdfTextMarkupAnnotation(
      boundsCollection.first,
      _annotationText(annotation, fallback: annotation.kind.label),
      _toPdfColor(annotation.colorValue),
      boundsCollection: boundsCollection,
      textMarkupAnnotationType: _toTextMarkupType(annotation.kind),
      author: annotation.authorLabel ?? authorLabel,
      subject: annotation.kind.label,
      modifiedDate: annotation.updatedAt,
    );
    page.annotations.add(markup);
  }

  void _addPopup(
    sfpdf.PdfPage page,
    PdfDocumentAnnotation annotation,
    String? authorLabel,
  ) {
    final bounds = annotation.rects.isNotEmpty
        ? _toRect(annotation.rects.first)
        : const Rect.fromLTWH(24, 24, 24, 24);
    final popup = sfpdf.PdfPopupAnnotation(
      bounds,
      _annotationText(annotation, fallback: 'Note'),
      author: annotation.authorLabel ?? authorLabel,
      color: _toPdfColor(annotation.colorValue),
      subject: annotation.kind.label,
      modifiedDate: annotation.updatedAt,
    );
    page.annotations.add(popup);
  }

  void _addRectangle(
    sfpdf.PdfPage page,
    PdfDocumentAnnotation annotation,
    String? authorLabel,
  ) {
    if (annotation.rects.isEmpty) {
      return;
    }
    final shape = sfpdf.PdfRectangleAnnotation(
      _toRect(annotation.rects.first),
      _annotationText(annotation, fallback: annotation.kind.label),
      color: _toPdfColor(annotation.colorValue),
      border: sfpdf.PdfAnnotationBorder(annotation.strokeWidth),
      author: annotation.authorLabel ?? authorLabel,
      subject: annotation.kind.label,
      modifiedDate: annotation.updatedAt,
      setAppearance: true,
    );
    page.annotations.add(shape);
  }

  void _addEllipse(
    sfpdf.PdfPage page,
    PdfDocumentAnnotation annotation,
    String? authorLabel,
  ) {
    if (annotation.rects.isEmpty) {
      return;
    }
    final shape = sfpdf.PdfEllipseAnnotation(
      _toRect(annotation.rects.first),
      _annotationText(annotation, fallback: annotation.kind.label),
      color: _toPdfColor(annotation.colorValue),
      border: sfpdf.PdfAnnotationBorder(annotation.strokeWidth),
      author: annotation.authorLabel ?? authorLabel,
      subject: annotation.kind.label,
      modifiedDate: annotation.updatedAt,
      setAppearance: true,
    );
    page.annotations.add(shape);
  }

  void _drawInk(sfpdf.PdfGraphics graphics, PdfDocumentAnnotation annotation) {
    if (annotation.rects.isEmpty || annotation.signatureStrokes.isEmpty) {
      return;
    }
    final rect = _toRect(annotation.rects.first);
    final pen = sfpdf.PdfPen(
      _toPdfColor(annotation.colorValue),
      width: math.max(1, annotation.strokeWidth),
    );
    for (final stroke in annotation.signatureStrokes) {
      _drawStroke(graphics, rect, stroke, pen);
    }
  }

  void _drawSignature(
    sfpdf.PdfGraphics graphics,
    PdfDocumentAnnotation annotation,
  ) {
    if (annotation.rects.isEmpty || annotation.signatureStrokes.isEmpty) {
      return;
    }
    final rect = _toRect(annotation.rects.first);
    final framePen = sfpdf.PdfPen(_toPdfColor(annotation.colorValue), width: 1);
    graphics.drawRectangle(pen: framePen, bounds: rect);
    final strokePen = sfpdf.PdfPen(
      _toPdfColor(annotation.colorValue),
      width: math.max(1.4, rect.height * 0.03),
    );
    for (final stroke in annotation.signatureStrokes) {
      _drawStroke(graphics, rect, stroke, strokePen);
    }
  }

  void _drawStroke(
    sfpdf.PdfGraphics graphics,
    Rect rect,
    List<PdfSignatureStrokePoint> stroke,
    sfpdf.PdfPen pen,
  ) {
    if (stroke.isEmpty) {
      return;
    }
    if (stroke.length == 1) {
      final point = _strokePoint(rect, stroke.first);
      graphics.drawEllipse(
        Rect.fromCircle(center: point, radius: math.max(0.7, pen.width * 0.5)),
        pen: pen,
      );
      return;
    }
    final path = sfpdf.PdfPath();
    for (var index = 1; index < stroke.length; index++) {
      path.addLine(_strokePoint(rect, stroke[index - 1]), _strokePoint(rect, stroke[index]));
    }
    graphics.drawPath(path, pen: pen);
  }

  Offset _strokePoint(Rect rect, PdfSignatureStrokePoint point) {
    return Offset(
      rect.left + (point.x * rect.width),
      rect.top + (point.y * rect.height),
    );
  }

  Rect _toRect(PdfAnnotationRectData rect) {
    return Rect.fromLTRB(rect.left, rect.top, rect.right, rect.bottom);
  }

  sfpdf.PdfColor _toPdfColor(int argb) {
    return sfpdf.PdfColor(
      (argb >> 16) & 0xFF,
      (argb >> 8) & 0xFF,
      argb & 0xFF,
    );
  }

  sfpdf.PdfTextMarkupAnnotationType _toTextMarkupType(PdfAnnotationKind kind) {
    return switch (kind) {
      PdfAnnotationKind.highlight => sfpdf.PdfTextMarkupAnnotationType.highlight,
      PdfAnnotationKind.underline => sfpdf.PdfTextMarkupAnnotationType.underline,
      PdfAnnotationKind.strikeout => sfpdf.PdfTextMarkupAnnotationType.strikethrough,
      PdfAnnotationKind.squiggly => sfpdf.PdfTextMarkupAnnotationType.squiggly,
      _ => sfpdf.PdfTextMarkupAnnotationType.highlight,
    };
  }

  String _annotationText(
    PdfDocumentAnnotation annotation, {
    required String fallback,
  }) {
    final note = annotation.note?.trim();
    if (note != null && note.isNotEmpty) {
      return note;
    }
    final selectedText = annotation.selectedText?.trim();
    if (selectedText != null && selectedText.isNotEmpty) {
      return selectedText;
    }
    return fallback;
  }
}
