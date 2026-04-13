enum PdfAnnotationKind {
  highlight,
  underline,
  strikeout,
  squiggly,
  note,
  ink,
  rectangle,
  ellipse,
  signature,
}

extension PdfAnnotationKindX on PdfAnnotationKind {
  String get storageValue => switch (this) {
    PdfAnnotationKind.highlight => 'highlight',
    PdfAnnotationKind.underline => 'underline',
    PdfAnnotationKind.strikeout => 'strikeout',
    PdfAnnotationKind.squiggly => 'squiggly',
    PdfAnnotationKind.note => 'note',
    PdfAnnotationKind.ink => 'ink',
    PdfAnnotationKind.rectangle => 'rectangle',
    PdfAnnotationKind.ellipse => 'ellipse',
    PdfAnnotationKind.signature => 'signature',
  };

  String get label => switch (this) {
    PdfAnnotationKind.highlight => 'Highlight',
    PdfAnnotationKind.underline => 'Underline',
    PdfAnnotationKind.strikeout => 'Strikeout',
    PdfAnnotationKind.squiggly => 'Squiggly',
    PdfAnnotationKind.note => 'Note',
    PdfAnnotationKind.ink => 'Ink',
    PdfAnnotationKind.rectangle => 'Rectangle',
    PdfAnnotationKind.ellipse => 'Ellipse',
    PdfAnnotationKind.signature => 'Signature',
  };

  static PdfAnnotationKind fromStorageValue(String value) {
    return PdfAnnotationKind.values.firstWhere(
      (item) => item.storageValue == value,
      orElse: () => PdfAnnotationKind.note,
    );
  }
}
