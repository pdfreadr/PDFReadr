import 'package:pdfrx/pdfrx.dart';

class PdfSelectionTextFormatter {
  const PdfSelectionTextFormatter._();

  static const String _lri = '\u2066';
  static const String _rli = '\u2067';
  static const String _pdi = '\u2069';

  static final RegExp _directionalControls = RegExp(
    r'[\u200E\u200F\u202A-\u202E\u2066-\u2069]',
    unicode: true,
  );
  static final RegExp _rtlPattern = RegExp(
    r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]',
    unicode: true,
  );
  static final RegExp _ltrPattern = RegExp(r'[A-Za-z]', unicode: true);
  static final RegExp _trimSpaceBeforeBreak = RegExp(
    r'[ \t]+\n',
    unicode: true,
  );
  static final RegExp _trimSpaceAfterBreak = RegExp(r'\n[ \t]+', unicode: true);
  static final RegExp _threePlusBreaks = RegExp(r'\n{3,}', unicode: true);

  static String formatRanges(List<PdfPageTextRange> ranges) {
    final pages = <String>[];
    for (final range in ranges) {
      final pageText = _formatRange(range);
      if (pageText.isNotEmpty) {
        pages.add(pageText);
      }
    }
    return pages.join('\n').trim();
  }

  static String _formatRange(PdfPageTextRange range) {
    final segments = range
        .enumerateFragmentBoundingRects()
        .map(
          (fragment) => _SelectionSegment(
            text: _sanitize(
              fragment.fragment.pageText.fullText.substring(
                fragment.start,
                fragment.end,
              ),
            ),
            bounds: fragment.bounds,
            direction: fragment.direction,
            start: fragment.start,
          ),
        )
        .where((segment) => segment.text.isNotEmpty)
        .toList(growable: false);

    if (segments.isEmpty) {
      return _sanitize(range.text).trim();
    }

    final lines = _groupLines(segments);
    final buffer = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) {
        buffer.writeln();
      }
      buffer.write(_composeLine(lines[i]));
    }
    return _cleanup(buffer.toString());
  }

  static List<List<_SelectionSegment>> _groupLines(
    List<_SelectionSegment> segments,
  ) {
    final ordered = [...segments]
      ..sort((a, b) {
        final vertical = b.bounds.center.y.compareTo(a.bounds.center.y);
        if (vertical != 0) {
          return vertical;
        }
        return a.start.compareTo(b.start);
      });

    final lines = <List<_SelectionSegment>>[];
    for (final segment in ordered) {
      if (lines.isEmpty || !_belongsToLine(lines.last, segment)) {
        lines.add(<_SelectionSegment>[segment]);
      } else {
        lines.last.add(segment);
      }
    }
    return lines;
  }

  static bool _belongsToLine(
    List<_SelectionSegment> line,
    _SelectionSegment candidate,
  ) {
    final top = line
        .map((segment) => segment.bounds.top)
        .reduce((a, b) => a > b ? a : b);
    final bottom = line
        .map((segment) => segment.bounds.bottom)
        .reduce((a, b) => a < b ? a : b);
    final overlap =
        (top < candidate.bounds.top ? top : candidate.bounds.top) -
        (bottom > candidate.bounds.bottom ? bottom : candidate.bounds.bottom);
    final minHeight = _min(_averageHeight(line), candidate.bounds.height);
    if (overlap > minHeight * 0.35) {
      return true;
    }
    final centerGap = (candidate.bounds.center.y - _averageCenterY(line)).abs();
    return centerGap <= minHeight * 0.65;
  }

  static double _averageCenterY(List<_SelectionSegment> line) {
    var total = 0.0;
    for (final segment in line) {
      total += segment.bounds.center.y;
    }
    return total / line.length;
  }

  static double _averageHeight(List<_SelectionSegment> line) {
    var total = 0.0;
    for (final segment in line) {
      total += segment.bounds.height;
    }
    return total / line.length;
  }

  static String _composeLine(List<_SelectionSegment> line) {
    final sourceOrdered = [...line]..sort((a, b) => a.start.compareTo(b.start));
    final direction = _lineHorizontalTrend(sourceOrdered);
    final ordered = _shouldUseVisualOrdering(sourceOrdered, direction)
        ? _sortVisually(line, direction)
        : sourceOrdered;
    final useDirectionalIsolates = _hasMixedStrongDirections(ordered);
    return _cleanup(
      ordered
          .map(
            (segment) => _formatSegmentText(
              segment,
              useDirectionalIsolates: useDirectionalIsolates,
            ),
          )
          .join(),
    );
  }

  static List<_SelectionSegment> _sortVisually(
    List<_SelectionSegment> line,
    PdfTextDirection direction,
  ) {
    return switch (direction) {
      PdfTextDirection.rtl =>
        [...line]..sort((a, b) {
          final horizontal = b.bounds.right.compareTo(a.bounds.right);
          if (horizontal != 0) {
            return horizontal;
          }
          return a.start.compareTo(b.start);
        }),
      PdfTextDirection.ltr =>
        [...line]..sort((a, b) {
          final horizontal = a.bounds.left.compareTo(b.bounds.left);
          if (horizontal != 0) {
            return horizontal;
          }
          return a.start.compareTo(b.start);
        }),
      _ => [...line]..sort((a, b) => a.start.compareTo(b.start)),
    };
  }

  static PdfTextDirection _lineHorizontalTrend(List<_SelectionSegment> line) {
    var rtlVotes = 0;
    var ltrVotes = 0;
    for (var i = 0; i + 1 < line.length; i++) {
      final current = line[i];
      final next = line[i + 1];
      final delta = next.bounds.center.x - current.bounds.center.x;
      final threshold = _min(current.bounds.width, next.bounds.width) * 0.15;
      if (delta > threshold) {
        ltrVotes++;
      } else if (delta < -threshold) {
        rtlVotes++;
      }
    }
    if (rtlVotes > ltrVotes && rtlVotes > 0) {
      return PdfTextDirection.rtl;
    }
    if (ltrVotes > rtlVotes && ltrVotes > 0) {
      return PdfTextDirection.ltr;
    }
    for (final segment in line) {
      final direction = _segmentDirection(segment);
      if (direction == PdfTextDirection.rtl ||
          direction == PdfTextDirection.ltr) {
        return direction;
      }
    }
    return PdfTextDirection.unknown;
  }

  static bool _shouldUseVisualOrdering(
    List<_SelectionSegment> sourceOrdered,
    PdfTextDirection direction,
  ) {
    if (sourceOrdered.length < 2) {
      return false;
    }
    if (direction != PdfTextDirection.rtl &&
        direction != PdfTextDirection.ltr) {
      return false;
    }
    if (_hasMixedStrongDirections(sourceOrdered)) {
      return false;
    }
    final sourceTrend = _sourceHorizontalTrend(sourceOrdered);
    return sourceTrend != PdfTextDirection.unknown && sourceTrend != direction;
  }

  static PdfTextDirection _sourceHorizontalTrend(List<_SelectionSegment> line) {
    var rtlVotes = 0;
    var ltrVotes = 0;
    for (var i = 0; i + 1 < line.length; i++) {
      final current = line[i];
      final next = line[i + 1];
      final delta = next.bounds.center.x - current.bounds.center.x;
      final threshold = _min(current.bounds.width, next.bounds.width) * 0.15;
      if (delta > threshold) {
        ltrVotes++;
      } else if (delta < -threshold) {
        rtlVotes++;
      }
    }
    if (rtlVotes > ltrVotes && rtlVotes > 0) {
      return PdfTextDirection.rtl;
    }
    if (ltrVotes > rtlVotes && ltrVotes > 0) {
      return PdfTextDirection.ltr;
    }
    return PdfTextDirection.unknown;
  }

  static bool _hasMixedStrongDirections(List<_SelectionSegment> line) {
    var hasRtl = false;
    var hasLtr = false;
    for (final segment in line) {
      final direction = _segmentDirection(segment);
      if (direction == PdfTextDirection.rtl) {
        hasRtl = true;
      } else if (direction == PdfTextDirection.ltr) {
        hasLtr = true;
      }
      if (hasRtl && hasLtr) {
        return true;
      }
    }
    return false;
  }

  static PdfTextDirection _segmentDirection(_SelectionSegment segment) {
    if (_rtlPattern.hasMatch(segment.text)) {
      return PdfTextDirection.rtl;
    }
    if (_ltrPattern.hasMatch(segment.text)) {
      return PdfTextDirection.ltr;
    }
    return segment.direction;
  }

  static String _formatSegmentText(
    _SelectionSegment segment, {
    required bool useDirectionalIsolates,
  }) {
    final text = segment.text;
    if (!useDirectionalIsolates) {
      return text;
    }
    final direction = _segmentDirection(segment);
    if (direction != PdfTextDirection.rtl &&
        direction != PdfTextDirection.ltr) {
      return text;
    }
    final leadingLength = text.length - text.trimLeft().length;
    final trailingLength = text.length - text.trimRight().length;
    final leading = text.substring(0, leadingLength);
    final trailing = text.substring(text.length - trailingLength);
    final core = text.substring(leadingLength, text.length - trailingLength);
    if (core.isEmpty) {
      return text;
    }
    final isolate = direction == PdfTextDirection.rtl ? _rli : _lri;
    return '$leading$isolate$core$_pdi$trailing';
  }

  static String _sanitize(String value) {
    return value.replaceAll(_directionalControls, '');
  }

  static String _cleanup(String value) {
    return value
        .replaceAll(_trimSpaceBeforeBreak, '\n')
        .replaceAll(_trimSpaceAfterBreak, '\n')
        .replaceAll(_threePlusBreaks, '\n\n')
        .trim();
  }

  static double _min(double a, double b) => a < b ? a : b;
}

class _SelectionSegment {
  const _SelectionSegment({
    required this.text,
    required this.bounds,
    required this.direction,
    required this.start,
  });

  final String text;
  final PdfRect bounds;
  final PdfTextDirection direction;
  final int start;
}
