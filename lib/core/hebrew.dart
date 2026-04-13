import 'dart:math' as math;

export 'hebrew/hebrew_text.dart';

class HebrewNormalizationRules {
  static final RegExp combiningMarks = RegExp(r'[\u0591-\u05C7]');
  static final RegExp whitespace = RegExp(r'\s+');
  static final RegExp punctuationToSpace = RegExp(r'[\u2010-\u2015\u05BE\-_/\\.,;:!?()\[\]{}<>]+');
  static final RegExp quoteVariants =
      RegExp("[\"'\\u05F3\\u05F4\\u2018\\u2019\\u201A\\u201B\\u201C\\u201D\\u201E\\u201F`´]+");
  static final Map<String, String> finalLetterFold = {
    '\u05DA': '\u05DB',
    '\u05DD': '\u05DE',
    '\u05DF': '\u05E0',
    '\u05E3': '\u05E4',
    '\u05E5': '\u05E6',
  };

  const HebrewNormalizationRules._();
}

class HebrewNormalizer {
  const HebrewNormalizer._();

  static NormalizedText normalize(String source, {bool foldFinalLetters = true}) {
    final original = source;
    var normalized = source;

    normalized = normalized
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u200F', '')
        .replaceAll('\u200E', '')
        .replaceAll('\u202A', '')
        .replaceAll('\u202B', '')
        .replaceAll('\u202C', '')
        .replaceAll('\u202D', '')
        .replaceAll('\u202E', '');

    normalized = normalized.toLowerCase();
    normalized = normalized.replaceAll(HebrewNormalizationRules.combiningMarks, '');
    normalized = normalized.replaceAll(HebrewNormalizationRules.quoteVariants, '"');
    normalized = normalized.replaceAll(HebrewNormalizationRules.punctuationToSpace, ' ');
    normalized = normalized.replaceAll(HebrewNormalizationRules.whitespace, ' ').trim();

    final folded = foldFinalLetters ? _foldFinalLetters(normalized) : normalized;

    return NormalizedText(
      original: original,
      normalized: normalized,
      folded: folded,
    );
  }

  static String _foldFinalLetters(String input) {
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      final char = String.fromCharCode(rune);
      buffer.write(HebrewNormalizationRules.finalLetterFold[char] ?? char);
    }
    return buffer.toString();
  }

  static String createSnippet({
    required String originalText,
    required String query,
    int radius = 50,
  }) {
    final trimmed = originalText.trim();
    if (trimmed.isEmpty) {
      return '';
    }

    final lower = trimmed.toLowerCase();
    final queryLower = query.toLowerCase().trim();
    var index = queryLower.isEmpty ? -1 : lower.indexOf(queryLower);
    if (index < 0) {
      final normalizedOriginal = normalize(trimmed);
      final normalizedQuery = normalize(query);
      index = normalizedQuery.folded.isEmpty
          ? -1
          : normalizedOriginal.folded.indexOf(normalizedQuery.folded);
    }
    if (index < 0) {
      return trimmed.length <= radius * 2
          ? trimmed
          : '${trimmed.substring(0, math.min(trimmed.length, radius * 2)).trim()}...';
    }

    final start = math.max(0, index - radius);
    final end = math.min(trimmed.length, index + queryLower.length + radius);
    final prefix = start > 0 ? '...' : '';
    final suffix = end < trimmed.length ? '...' : '';
    return '$prefix${trimmed.substring(start, end).trim()}$suffix';
  }
}

class NormalizedText {
  const NormalizedText({
    required this.original,
    required this.normalized,
    required this.folded,
  });

  final String original;
  final String normalized;
  final String folded;
}
