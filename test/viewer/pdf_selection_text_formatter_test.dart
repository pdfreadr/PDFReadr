import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:pdfreadr/features/viewer/application/services/pdf_selection_text_formatter.dart';

void main() {
  const hebrewShalom = '\u05E9\u05DC\u05D5\u05DD';

  test(
    'keeps mixed-language line in source order when geometry already matches',
    () {
      final pageText = _pageText(
        fullText: '$hebrewShalom world',
        fragments: [
          _fragmentSpec(
            start: 0,
            text: '$hebrewShalom ',
            left: 200,
            right: 260,
            top: 120,
            bottom: 108,
            direction: PdfTextDirection.rtl,
          ),
          _fragmentSpec(
            start: hebrewShalom.length + 1,
            text: 'world',
            left: 120,
            right: 180,
            top: 120,
            bottom: 108,
            direction: PdfTextDirection.ltr,
          ),
        ],
      );

      final result = PdfSelectionTextFormatter.formatRanges([
        PdfPageTextRange(
          pageText: pageText,
          start: 0,
          end: pageText.fullText.length,
        ),
      ]);

      expect(result, '\u2067$hebrewShalom\u2069 \u2066world\u2069');
    },
  );

  test(
    'keeps mixed-direction lines in source order even when geometry is visual',
    () {
      final pageText = _pageText(
        fullText: '$hebrewShalom world',
        fragments: [
          _fragmentSpec(
            start: 0,
            text: '$hebrewShalom ',
            left: 220,
            right: 280,
            top: 120,
            bottom: 108,
            direction: PdfTextDirection.rtl,
          ),
          _fragmentSpec(
            start: hebrewShalom.length + 1,
            text: 'world',
            left: 120,
            right: 180,
            top: 120,
            bottom: 108,
            direction: PdfTextDirection.ltr,
          ),
        ],
      );

      final result = PdfSelectionTextFormatter.formatRanges([
        PdfPageTextRange(
          pageText: pageText,
          start: 0,
          end: pageText.fullText.length,
        ),
      ]);

      expect(result, '\u2067$hebrewShalom\u2069 \u2066world\u2069');
    },
  );

  test('orders selected lines from top to bottom', () {
    final pageText = _pageText(
      fullText: 'Bottom\nTop',
      fragments: [
        _fragmentSpec(
          start: 0,
          text: 'Bottom',
          left: 80,
          right: 150,
          top: 80,
          bottom: 68,
          direction: PdfTextDirection.ltr,
        ),
        _fragmentSpec(
          start: 7,
          text: 'Top',
          left: 80,
          right: 120,
          top: 120,
          bottom: 108,
          direction: PdfTextDirection.ltr,
        ),
      ],
    );

    final result = PdfSelectionTextFormatter.formatRanges([
      PdfPageTextRange(
        pageText: pageText,
        start: 0,
        end: pageText.fullText.length,
      ),
    ]);

    expect(result, 'Top\nBottom');
  });
}

PdfPageText _pageText({
  required String fullText,
  required List<_FragmentSpec> fragments,
}) {
  final charRects = List<PdfRect>.filled(
    fullText.length,
    const PdfRect(0, 0, 0, 0),
    growable: false,
  );
  final builtFragments = <PdfPageTextFragment>[];
  final pageText = PdfPageText(
    pageNumber: 1,
    fullText: fullText,
    charRects: charRects,
    fragments: builtFragments,
  );
  for (final fragment in fragments) {
    final rects = List<PdfRect>.filled(
      fragment.text.length,
      PdfRect(fragment.left, fragment.top, fragment.right, fragment.bottom),
      growable: false,
    );
    for (var i = 0; i < fragment.text.length; i++) {
      charRects[fragment.start + i] = rects[i];
    }
    builtFragments.add(
      PdfPageTextFragment(
        pageText: pageText,
        index: fragment.start,
        length: fragment.text.length,
        bounds: PdfRect(
          fragment.left,
          fragment.top,
          fragment.right,
          fragment.bottom,
        ),
        charRects: rects,
        direction: fragment.direction,
      ),
    );
  }
  return pageText;
}

_FragmentSpec _fragmentSpec({
  required int start,
  required String text,
  required double left,
  required double right,
  required double top,
  required double bottom,
  required PdfTextDirection direction,
}) {
  return _FragmentSpec(
    start: start,
    text: text,
    left: left,
    right: right,
    top: top,
    bottom: bottom,
    direction: direction,
  );
}

class _FragmentSpec {
  const _FragmentSpec({
    required this.start,
    required this.text,
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
    required this.direction,
  });

  final int start;
  final String text;
  final double left;
  final double right;
  final double top;
  final double bottom;
  final PdfTextDirection direction;
}
