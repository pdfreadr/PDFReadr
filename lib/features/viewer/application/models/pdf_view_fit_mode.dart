enum PdfViewFitMode {
  fitWidth,
  fitPage,
  actualSize,
  custom,
}

extension PdfViewFitModeX on PdfViewFitMode {
  String get storageValue => switch (this) {
        PdfViewFitMode.fitWidth => 'fit_width',
        PdfViewFitMode.fitPage => 'fit_page',
        PdfViewFitMode.actualSize => 'actual_size',
        PdfViewFitMode.custom => 'custom',
      };

  static PdfViewFitMode fromStorageValue(String? value) => switch (value) {
        'fit_width' => PdfViewFitMode.fitWidth,
        'fit_page' => PdfViewFitMode.fitPage,
        'actual_size' => PdfViewFitMode.actualSize,
        _ => PdfViewFitMode.custom,
      };
}
