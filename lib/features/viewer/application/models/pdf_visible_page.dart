class PdfVisiblePage {
  const PdfVisiblePage({
    required this.pageNumber,
    required this.visibleFraction,
    required this.centerDistance,
    required this.extentBefore,
    required this.extentAfter,
  });

  final int pageNumber;
  final double visibleFraction;
  final double centerDistance;
  final double extentBefore;
  final double extentAfter;
}
